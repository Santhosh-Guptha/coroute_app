#!/usr/bin/env bash
# Raspberry Pi secrets (docs/PI_SERVERS_PLAN.md "Secrets"): the Pi keeps NO secret on its disk. At every boot
# coroute-secrets.service runs this: it asks vm1, over WireGuard, for the web-node secrets with a dedicated SSH key
# whose authorized_keys line on vm1 is locked to one command and to this Pi's tunnel address:
#   restrict,from="10.77.0.18",command="cat /etc/coroute/pi-secrets.env" ssh-ed25519 AAAA... pi8-pull
# (user coroute-pull on vm1; /etc/coroute/pi-secrets.env 0640 root:coroute-pull, only the keys a web node needs).
# Output: /run/coroute/secrets.env (tmpfs, 0600 coroute). A stolen Pi = remove its WireGuard peer and this key line.
# Never prints a value.
set -euo pipefail
umask 077
HUB="${PI_SECRETS_HUB:-10.77.0.1}"
KEY="${PI_SECRETS_KEY:-/etc/coroute/pi_pull_key}"
OUT=/run/coroute
mkdir -p "$OUT"; chown root:coroute "$OUT"; chmod 0750 "$OUT"
case "$(stat -f -c %T "$OUT")" in tmpfs|ramfs) ;; *) echo "[pi_secrets] $OUT is not tmpfs" >&2; exit 1;; esac
tmp="$(mktemp "$OUT/.s.XXXXXX")"
for i in 1 2 3 4 5 6; do
  if ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/etc/coroute/pi_known_hosts \
       "coroute-pull@$HUB" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then break; fi
  echo "[pi_secrets] vm1 not reachable yet (try $i), waiting for the tunnel" >&2; sleep $((i * 5))
done
grep -qE '^JWT_SECRET=' "$tmp" && grep -qE '^ORACLE_PASSWORD=' "$tmp" || { rm -f "$tmp"; echo "[pi_secrets] no secrets received" >&2; exit 1; }
grep -E '^[A-Z][A-Z0-9_]*=' "$tmp" > "$tmp.f"; rm -f "$tmp"
chown coroute:coroute "$tmp.f"; chmod 0600 "$tmp.f"; mv -f "$tmp.f" "$OUT/secrets.env"
echo "[pi_secrets] wrote $(grep -c . "$OUT/secrets.env") secret(s) (values not shown)"
