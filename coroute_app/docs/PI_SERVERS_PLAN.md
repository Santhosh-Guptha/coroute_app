# Two Raspberry Pis as CoRoute servers, cloud VMs as thin proxies (plan, 23 Nov 2026)


> **Update v3.57.9:** Pis no longer get fixed jobs by hand. Each Pi runs the node agent (`gateway/deploy/agent/`), registers itself with `CLUSTER_TOKEN`, waits for approval in web admin → Servers → Cluster, and the admin (or the suggestion / auto balance) places features on it. When the Pi is off, its features fall back to the backup node. See [CLUSTER_PLACEMENT.md](CLUSTER_PLACEMENT.md). The WireGuard and secrets parts below still apply.

**Owner's ask:** use the two Raspberry Pis (4 GB and 8 GB RAM) as servers whenever they are available. Expose them through a lightweight cloud VM acting as the proxy, so the compute is free.

**Short answer:** yes. The Pis take the heavy, restartable work. vm1 stays the public entrance and keeps the live-ride path.
- **Pi 8 GB:** website / API web node, background workers, our own routing engine.
- **Pi 4 GB:** monitoring, an outside SOS probe, a second backup copy, staging.
- **vm1:** the public entrance (Caddy + WireGuard hub). It keeps the live ride (sockets, rooms, SOS).
- **Pi down?** Requests fall back to vm2 / vm1 within seconds, automatically.
- **Extra cost:** about 10 kWh of electricity a month.

Templates and scripts are in `gateway/deploy/pi/`. `release.sh` already deploys Pi web nodes listed in `PI_WEB_SSH`.

## 1. The shape

```
 riders / browsers
        │ HTTPS 443 (coroute.devmonks.space, OCI NLB)
        ▼
 ┌──────────────── vm1 (OCI, free) ────────────────┐
 │ Caddy  ── LIVE routes (/ws, rides, SOS) ──► gateway (live, local)
 │        └─ WEB routes ─► pi8 ─► vm2 ─► vm1 (first healthy wins, 10 s checks)
 │ WireGuard hub 10.77.0.1  + NAT (fixed egress IP for the Pis)
 └───────────▲─────────────────────────────▲───────┘
             │ WireGuard (Pi dials OUT, keepalive 25 s; works behind home NAT / CGNAT)
   ┌─────────┴─────────┐             ┌─────┴───────────────┐
   │ pi8 (8 GB)        │             │ pi4 (4 GB)          │
   │ gateway WEB role  │             │ watchdog + SOS probe│
   │ job + intel worker│             │ monitoring          │
   │ Valhalla routing  │             │ backup copy, staging│
   └───────────────────┘             └─────────────────────┘
             │ (all their internet traffic leaves via vm1's NAT)
             ▼
   Oracle Autonomous DB (access list = VM IPs only), FCM, SMTP, SMS
```

### Why this split

- **The live ride stays in the cloud.** Rooms, positions and SOS fan-out live in one process's memory. A home power cut or ISP outage on the node holding them would drop every ride for the failover time. The two VMs already have a mirror and DR promotion for exactly this. Home hardware gets work that is either stateless (web) or restartable (jobs, routing, monitoring).
- **The Pis never open a port at home.** Each Pi dials out to vm1 over WireGuard and keeps the tunnel open. This works on any home connection, including CGNAT, with no router changes, so the home IP is never exposed.
- **Fixed egress address.** The Pis send all their internet traffic through vm1 (full tunnel). The database access list, FCM, SMTP and the SMS provider then see vm1's public IP, so nothing changes on their side when the home IP changes.
- **Secrets never touch the Pi's disk.** At boot the Pi pulls them from vm1 into RAM (`pi_secrets_pull.sh`) using an SSH key that can only run `cat` on one file, and only from that Pi's tunnel address. If a Pi is stolen, remove its WireGuard peer and its key line on vm1, and it can do nothing.

## 2. What runs where

| Machine | Runs | Why there | If it is down |
|---|---|---|---|
| **vm1** (OCI micro) | Caddy entrance, WireGuard hub + NAT, gateway **LIVE** (sockets, rooms, SOS, ride lock) | Must be up for riders; cloud uptime | NLB → vm2 (existing mirror / DR) |
| **vm2** (OCI micro) | gateway WEB (2nd choice), mirror copy of live state | Existing hot standby | Web goes to pi8 / vm1 |
| **vm3** (OCI, tenancy 2) | DR standby, watchdog, offsite backups | Existing | — |
| **pi8** (8 GB) | gateway **WEB** (1st choice: website, admin, trips, chats, expenses, reports); **job worker** + **intel worker** (moves the CPU-heavy reports and road intelligence off the 1 GB VMs); **Valhalla** routing for India (self-hosted routes, rider ETAs, no public OSRM limits); Node heap 1 GB | Most RAM, best for web + routing | Caddy skips it in ≤ 30 s; workers' jobs wait in the queue (leases) and run on vm4 / the VMs |
| **pi4** (4 GB) | **outside watchdog + SOS probe** (`deploy/watchdog`), a second vantage point that sees what riders see; **monitoring** (Uptime Kuma or a small Prometheus + Grafana); **encrypted second copy of the nightly backups** on its SSD; **staging** gateway (release canary before vm2) | Light, always-on jobs | Alerts come from vm3's watchdog; staging uses vm4 |

**Expected relief:**
- The 1 GB VMs stop doing web pages, reports and intelligence jobs.
- vm1 keeps only sockets and SOS, which leaves room for more live riders before the `LIVE_RIDER_CAP`.
- With Valhalla on pi8 we stop depending on the public OSRM servers.

## 3. Hardware checklist (both Pis)

- **Model:** Raspberry Pi 5 (or 4).
- **Storage:** USB 3 **SSD**, not a microSD card. Writes and the database copy would wear an SD card out.
- **Power:** official power supply, plus a **UPS HAT** (or a small UPS for the router + Pis), so a power blip is not an outage.
- **Cooling:** active cooler or a fan case. Valhalla and the workers keep the CPU busy.
- **Network:** Ethernet to the router (not Wi-Fi), with a static DHCP lease. Upload speed of 20 Mbit/s or more is plenty for web traffic.
- **OS:** 64-bit Ubuntu Server 24.04 or Raspberry Pi OS Lite (bookworm), arm64. The gateway is pure JavaScript (no native modules), so the same release bundle runs as is.

## 4. Rollout in phases (each one reversible)

### Phase 0: prepare (1 evening)

1. Flash the OS to the SSDs and boot.
2. Create SSH keys.
3. Add `pi8` / `pi4` aliases to `~/.ssh/config` pointing at their **tunnel** addresses.
4. On the owner's machine, copy the inventory additions into `inventory.local.env`: `PI8_SSH`, `PI4_SSH`, `PI_WEB_SSH=""`.

### Phase 1: tunnel (1 evening)

1. **vm1:**
   - install `wireguard`;
   - create `/etc/wireguard/wg0.conf` from `deploy/pi/wg-vm1-hub.conf.example`;
   - open UDP 51820 in the OCI security list and in iptables;
   - run `systemctl enable --now wg-quick@wg0`.
2. **Each Pi:** create `/etc/wireguard/wg0.conf` from `deploy/pi/wg-pi.conf.example`.
3. **Check:**
   - `ping 10.77.0.1` from the Pi works;
   - `curl ifconfig.me` on the Pi shows **vm1's** public IP.
4. **Add vm1's public IP to the Autonomous DB access list** if it is not there already (it is, because vm1 is a gateway node).

### Phase 2: pi8 as a web node (1 evening + 7-day soak)

1. On pi8, run `sudo PI_NAME=pi8 PI_ROLE=web WG_ADDR=10.77.0.18 bash gateway/deploy/pi/setup_pi.sh`.
2. On vm1:
   - create the user `coroute-pull`;
   - put the web-node secrets in `/etc/coroute/pi-secrets.env` (0640, the same keys vm2 has);
   - paste the `restrict,from=...,command=...` key line the script printed into `~coroute-pull/.ssh/authorized_keys`.
3. Copy the non-secret settings from vm2's `/etc/coroute/gateway.env` (database URL, user, origins) to pi8. The script already set the role, address and trusted proxy.
4. Set `PI_WEB_SSH="pi8"` in the inventory, then run `gateway/deploy/release.sh --only pi8`.
   - This installs the code and runs the health gate.
   - If the gate fails, that Pi rolls itself back.
5. On vm1, replace the WEB `handle` in `/etc/caddy/Caddyfile` with `deploy/pi/Caddyfile.vm1.web-upstreams.snippet` (pi8 → vm2 → vm1), then `caddy reload`.
6. **Soak for 7 days.** Watch:
   - pi8 temperature and memory;
   - `/api/health/live` from vm3's watchdog;
   - the Caddy log for failovers.
   Pull pi8's power cable once: the web must keep working (it moves to vm2 within 30 s), and when pi8 comes back it must rejoin by itself.
7. From now on, `release.sh` deploys pi8 after vm2 and before vm1. A failed Pi does not stop the release.

### Phase 3: workers and routing on pi8 (after the soak)

1. **Workers:** install `deploy/worker/coroute-worker.service` and `deploy/intel_worker/*` on pi8, with the same settings as vm4. The job queue's leases make sure only one node runs each job, so vm4 can stay as the fallback.
2. **Valhalla:** build the India tiles once (on pi8 with 8 GB swap overnight, or on any bigger machine) and copy them to pi8's SSD. Run Valhalla bound to `10.77.0.18`. Set `ROUTER_KIND=valhalla` and point `GEO_ROUTE_URL` at it (already supported, `deploy/valhalla`). The gateway falls back to the public router when it does not answer.

### Phase 4: pi4 tools (any time after phase 1)

`sudo PI_NAME=pi4 PI_ROLE=tools WG_ADDR=10.77.0.14 bash gateway/deploy/pi/setup_pi.sh`, then:
- `watchdog.env` from `deploy/watchdog/watchdog.example.env`;
- the monitoring stack, reachable only over the tunnel;
- a nightly pull of the encrypted backup files from Object Storage to the SSD;
- optionally a staging gateway (`GATEWAY_ROLE=all`, staging database).

### Phase 5 (optional, only after 30 quiet days): pi8 as the live standby

pi8 can replace vm3 as the DR standby (`GATEWAY_ROLE=standby`, `deploy/dr/promote_vm3.sh` adapted).

**pi8 never becomes the live primary.** That needs proven power and uplink. SOS must not depend on a home connection.

## 5. Failure handling

| What happens | Effect | Recovery |
|---|---|---|
| Home power cut / ISP down | Caddy marks pi8 unhealthy after 3 failed checks (≤ 30 s; failed dials are skipped at once); web → vm2 / vm1; workers' jobs wait or run on vm4 | Automatic when the Pi is back (2 good checks) |
| Pi crashes or hangs | systemd restarts the gateway; the hardware watchdog reboots a hung Pi within 15 s | Automatic |
| vm1 down | NLB sends riders to vm2 (existing). The Pis lose their tunnel hub, so web runs on vm2 | Optional: a second hub on vm2 (`wg1`, same layout) |
| Home IP changes | Nothing: the Pis dial out, and egress goes via vm1 | — |
| Pi stolen | No secrets on disk; the tunnel and the secrets key are tied to it | Remove its peer from `wg0.conf` and its key line on vm1 |
| SD/SSD wear | journald capped at 200 MB; swap on the SSD; no database on the Pi | Replace the SSD and re-run `setup_pi.sh` |

## 6. Security rules

- No port forwarding at home. The Pi firewall drops everything except SSH from the LAN or the tunnel. Port 3000 is open only to `10.77.0.1`. The gateway listens on the tunnel address only.
- The same rules as the VMs:
  - no secrets in git (the `.example` files have placeholders);
  - releases only through `release.sh`;
  - unattended security upgrades on.
- Production data stays in the Autonomous DB. The Pis keep no rider data on disk, except pi4's **encrypted** backup copy.

## 7. Cost and effort

- **Money:** ₹0 for servers. Electricity: two Pis at about 7 W ≈ 10 kWh/month (about ₹80).
- **Effort:** phases 0-2 take about 3 evenings, then a week of soak. Phases 3-4 take 1-2 evenings each.

## 8. Related decision

**The permanent server fix (A/B/C) is still open.**
- **Option A** (a direct database pool instead of the database's REST interface) and **Option B** (in-memory live state with batched writes) can run on pi8 first, as a canary web node, before they touch vm1.
- That makes pi8 the safe place to prove the permanent fix.
