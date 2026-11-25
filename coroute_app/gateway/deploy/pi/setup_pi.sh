#!/usr/bin/env bash
# Idempotent setup of a CoRoute Raspberry Pi server (docs/PI_SERVERS_PLAN.md). Contains no secrets.
#
#   sudo PI_NAME=pi8 PI_ROLE=web   WG_ADDR=10.77.0.18 bash deploy/pi/setup_pi.sh   # gateway web node + workers
#   sudo PI_NAME=pi4 PI_ROLE=tools WG_ADDR=10.77.0.14 bash deploy/pi/setup_pi.sh   # watchdog probe, monitoring, backups
#
# Before: 64-bit Ubuntu Server 24.04 or Raspberry Pi OS Lite (bookworm) on a USB SSD, Ethernet, a UPS HAT,
# /etc/wireguard/wg0.conf from wg-pi.conf.example (tunnel up: `ping 10.77.0.1`).
# Installs: Node 22, WireGuard (enabled), chrony, unattended upgrades, hardware watchdog, a 2 GB swap file, journald
# limits (SSD/SD wear), the coroute user, firewall (NOTHING open to the home LAN or the internet except SSH from the
# LAN; the gateway port only from vm1's tunnel address), and for PI_ROLE=web the coroute-gateway unit with secrets
# pulled from vm1 at boot (pi_secrets_pull.sh). Safe to re-run.
set -euo pipefail
PI_NAME="${PI_NAME:?set PI_NAME (pi8 / pi4)}"
PI_ROLE="${PI_ROLE:?set PI_ROLE (web / tools)}"
WG_ADDR="${WG_ADDR:?set WG_ADDR (the tunnel address of this Pi)}"
HUB_ADDR="${HUB_ADDR:-10.77.0.1}"
LAN_CIDR="${LAN_CIDR:-192.168.0.0/16}"
PUBLIC_ORIGIN="${PUBLIC_ORIGIN:-https://coroute.devmonks.space}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # .../gateway/deploy
APP_DIR=/opt/coroute/gateway
case "$PI_ROLE" in web|tools) ;; *) echo "PI_ROLE must be web or tools" >&2; exit 1;; esac
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
[ "$(dpkg --print-architecture)" = arm64 ] || { echo "64-bit OS (arm64) required" >&2; exit 1; }
log() { echo "==> $*"; }
export DEBIAN_FRONTEND=noninteractive

log "packages"
apt-get update -qq
apt-get install -y -qq curl ca-certificates gnupg jq unattended-upgrades chrony wireguard iptables-persistent netfilter-persistent >/dev/null
systemctl enable --now chrony >/dev/null 2>&1 || true
if ! command -v node >/dev/null || ! node -v | grep -q '^v22\.'; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null
  apt-get install -y -qq nodejs >/dev/null
fi

log "WireGuard (wg0 must already be configured)"
[ -f /etc/wireguard/wg0.conf ] || { echo "/etc/wireguard/wg0.conf missing (deploy/pi/wg-pi.conf.example)" >&2; exit 1; }
chmod 600 /etc/wireguard/wg0.conf
systemctl enable --now wg-quick@wg0 >/dev/null
ping -c1 -W3 "$HUB_ADDR" >/dev/null || echo "WARNING: vm1 ($HUB_ADDR) does not answer over the tunnel yet"

log "watchdog, swap, journald"
mkdir -p /etc/systemd/system.conf.d
printf '[Manager]\nRuntimeWatchdogSec=15\nRebootWatchdogSec=2min\n' > /etc/systemd/system.conf.d/watchdog.conf
if ! swapon --show=NAME --noheadings | grep -qx /swapfile; then
  [ -f /swapfile ] || fallocate -l 2G /swapfile
  chmod 600 /swapfile; mkswap /swapfile >/dev/null; swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=200M\nMaxRetentionSec=14day\n' > /etc/systemd/journald.conf.d/coroute.conf
systemctl restart systemd-journald
dpkg-reconfigure -f noninteractive unattended-upgrades >/dev/null 2>&1 || true

log "coroute user and directories"
id coroute >/dev/null 2>&1 || useradd --system --create-home --home-dir /opt/coroute --shell /usr/sbin/nologin coroute
install -d -o coroute -g coroute /opt/coroute /opt/coroute/releases /var/log/coroute
install -d -o root -g coroute -m 0750 /etc/coroute

log "firewall: default deny; SSH from the LAN and the tunnel; gateway port from vm1's tunnel address only"
iptables -P INPUT DROP
allow() { iptables -C INPUT "$@" -j ACCEPT 2>/dev/null || iptables -A INPUT "$@" -j ACCEPT; }
allow -i lo
allow -m conntrack --ctstate RELATED,ESTABLISHED
allow -p icmp
allow -i wg0 -p tcp --dport 22
allow -s "$LAN_CIDR" -p tcp --dport 22
[ "$PI_ROLE" = web ] && allow -i wg0 -s "$HUB_ADDR" -p tcp --dport 3000
netfilter-persistent save >/dev/null

if [ "$PI_ROLE" = web ]; then
  log "gateway (web role) settings: /etc/coroute/gateway.env (no secrets)"
  ENV=/etc/coroute/gateway.env
  [ -f "$ENV" ] || echo "NODE_ENV=production" > "$ENV"
  set_kv() { if grep -qE "^$1=" "$ENV"; then sed -i -E "s|^$1=.*|$1=$2|" "$ENV"; else echo "$1=$2" >> "$ENV"; fi; }
  set_kv NODE_ENV production
  set_kv HOST "$WG_ADDR"            # listens on the tunnel only
  set_kv PORT 3000
  set_kv NODE_NAME "$PI_NAME"
  set_kv GATEWAY_ROLE web
  set_kv PUBLIC_ORIGIN "$PUBLIC_ORIGIN"
  set_kv TRUST_PROXY "loopback,$HUB_ADDR"
  chown root:coroute "$ENV"; chmod 0640 "$ENV"
  echo "    copy the remaining non-secret settings from vm2's /etc/coroute/gateway.env (ORACLE_SODA_URL, ORACLE_USER, ...)"

  log "systemd: coroute-gateway (+ Pi limits) and coroute-secrets (pulled from vm1)"
  install -m 0644 "$SRC_DIR/coroute-gateway.service" /etc/systemd/system/coroute-gateway.service
  install -d /etc/systemd/system/coroute-gateway.service.d
  cat > /etc/systemd/system/coroute-gateway.service.d/pi.conf <<'DROP'
[Service]
# 8 GB Pi: more heap than the 1 GB VMs (deploy/coroute-gateway.service keeps 384 MB there).
Environment=NODE_OPTIONS=--max-old-space-size=1024
MemoryHigh=1400M
MemoryMax=1600M
DROP
  install -d -m 0755 "$APP_DIR/deploy/pi"
  install -m 0755 "$SRC_DIR/pi/pi_secrets_pull.sh" "$APP_DIR/deploy/pi/pi_secrets_pull.sh"
  cat > /etc/systemd/system/coroute-secrets.service <<'UNIT'
[Unit]
Description=CoRoute secrets from vm1 over WireGuard (tmpfs only)
Wants=network-online.target wg-quick@wg0.service
After=network-online.target wg-quick@wg0.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/opt/coroute/gateway/deploy/pi/pi_secrets_pull.sh
[Install]
WantedBy=multi-user.target
UNIT
  [ -f /etc/coroute/pi_pull_key ] || { ssh-keygen -q -t ed25519 -N '' -C "$PI_NAME-pull" -f /etc/coroute/pi_pull_key; echo "    add to vm1 ~coroute-pull/.ssh/authorized_keys:"; echo "    restrict,from=\"$WG_ADDR\",command=\"cat /etc/coroute/pi-secrets.env\" $(cat /etc/coroute/pi_pull_key.pub)"; }
  chmod 600 /etc/coroute/pi_pull_key
  [ -f /etc/coroute/pi_known_hosts ] || ssh-keyscan -t ed25519 "$HUB_ADDR" > /etc/coroute/pi_known_hosts 2>/dev/null || true
  systemctl daemon-reload
  systemctl enable coroute-secrets coroute-gateway >/dev/null
  echo "    then deploy the code: gateway/deploy/release.sh --only $PI_NAME (with PI_WEB_SSH=\"$PI_NAME\" in the inventory)"
else
  log "tools role: outside watchdog / SOS probe from the home network"
  if [ -f "$SRC_DIR/watchdog/coroute-watchdog.service" ]; then
    install -m 0644 "$SRC_DIR/watchdog/coroute-watchdog.service" /etc/systemd/system/coroute-watchdog.service
    systemctl daemon-reload
    echo "    fill /etc/coroute/watchdog.env from deploy/watchdog/watchdog.example.env, then: systemctl enable --now coroute-watchdog"
  fi
fi
echo "Pi $PI_NAME ($PI_ROLE) set up."
