# Cluster placement: every VM and Pi shares the load, decided in the web admin (v3.57.9)

**Owner's ask:** use all 4 VMs, with each feature on its own VM (intercom is heavy: give it its own), so no single VM is overloaded. Don't depend on the Raspberry Pis directly: when a Pi is available it registers itself. In the admin console the admin decides which VM or Pi handles which feature, sees each machine's storage, RAM and CPU, and the system calculates which machine can handle what.

## 1. What was built

| Part | Where | What it does |
|---|---|---|
| **Service catalog** | `gateway/src/cluster/catalog.js` | The 15 features that can be placed: live rides + SOS, intercom (voice), trips, chats, social, explore/routing, accounts, admin, payments, website, 4 job groups (reports, road intelligence, notifications, housekeeping), routing engine. Each has its routes / jobs, a load profile, and rules (cloud only, pinned) |
| **Node reports** | `gateway/src/cluster/node_stats.js`, `cluster.js` | Every gateway node reports itself every 15 s: cores, CPU busy %, load, RAM total/free, swap, disk total/free, temperature, uptime, Pi model, private / WireGuard addresses, gateway process memory, and its **measured load per feature** (requests/s and handler time, riders connected, people talking) |
| **Node agent** | `gateway/deploy/agent/coroute_node_agent.js` + `coroute-node-agent.service` | For any machine without the gateway (a Pi, a spare VM, the voice node). It POSTs the same report to `/api/cluster/heartbeat` with `CLUSTER_TOKEN`. A new machine appears in the admin as **Waiting for approval**. When it is switched off the reports stop: it shows **Offline** within 45 s and its traffic moves to the backup |
| **Planner** (the calculation) | `gateway/src/cluster/planner.js` (pure, tested) | Capacity per node (CPU units, memory after the OS). A **fits / tight / no matrix** for every feature on every node, with the reason. A **balanced suggestion**: biggest feature first, each to the node that ends up least loaded, plus a backup (cloud preferred). Rules: live stays on the live node, which is kept light; intercom moves *off* the live node; payments and live are cloud only; intercom on a Pi only if the admin allows it; the routing engine needs 3 GB RAM; too hot / disk full / offline / unapproved nodes are skipped |
| **Admin page** | web admin → Servers → **Cluster** (`public/admin/cluster.js`) | Machine cards (specs, bars, temperature, availability, address, what runs, estimated load). Approve / set address / cloud-or-home / CPU units / retire / remove. The **"Which node handles which feature"** table: main + backup dropdowns per feature, showing why a node does not fit. Use the suggestion, save, undo, roll back (last 20 versions). Fit matrix. Auto balance switch. Allow intercom on home machines. Every change is audited |
| **Applying web features** | `deploy/cluster/apply_placement.sh` + timer (vm1, every 30 s) | Fetches the generated Caddy snippets (`GET /api/cluster/caddy`), validates the whole Caddyfile, then reloads. A bad snippet is thrown away and the previous routing kept. `Caddyfile.vm1` imports `/etc/caddy/cluster/*.caddy` (globs: no file = exactly as before). Each feature goes to its main node, then its backup, then the default upstreams (`CLUSTER_WEB_FALLBACK`), so nothing is ever unrouted. Caddy health checks move traffic within 30 s when a node dies |
| **Applying jobs** | `gateway/src/job_lease.js` (`placement` hook) | A job's placed nodes are its preferred nodes. Others take the job over only after the grace time when the placed ones are gone (fail safe). Safety jobs (`sos-sms`, `guardian-push`, `convoy-auto-end`, `route-weather-live`) are never moved |
| **Intercom on its own VM** | `gateway/src/voice_node.js`, `voice_relay.js` (`VOICE_RELAY_MODE=remote`), `deploy/cluster/coroute-voice.service` | The voice audio edge runs on another machine and links to the live node over an authenticated WebSocket (`VOICE_LINK_SECRET`, private / WireGuard address). The live node still decides who may talk (floor, membership). Audio fan-out happens on the voice node. If the link drops, the voice node answers 503, Caddy stops sending `/voice` there, and the apps talk over `/ws` until it is back. Tested end to end |
| **Auto balance** (off by default) | leased job `cluster-auto` every 5 min | Uses the suggestion only when a placed node is gone, or the busiest node would drop by ≥ 15 points (no flapping) |

**Live rides and SOS are shown and measured but not moved by a click.** Rooms, positions and SOS fan-out live in the live node's memory. Moving them is the planned switchover in `deploy/RUNBOOK.md` (drain → promote → twin), never a dropdown.

## 2. How the 4 VMs can be used (the planner's suggestion today, 1 GB micro VMs)

| VM | Gets | Why |
|---|---|---|
| **vm1** (entrance + live) | live rides, sockets, SOS; Caddy; maybe one light web feature | Kept light: safety first |
| **vm2** | **Intercom (voice node)**, plus a light feature | Voice is the heaviest network load; never on the live node |
| **vm3** | trips, chats, housekeeping jobs | DB-only features |
| **vm4** | explore / routing, reports, notifications, website | CPU and network heavy |

The admin can change any of this in the table. The memory bar per VM shows the cost: each extra VM that runs web features runs one gateway process (about 220 MB).

**Notes before using vm3 and vm4:**
- vm3 is the DR standby. To serve web features it runs `GATEWAY_ROLE=web`. It can still be promoted (`promote_vm3.sh` sets `all`).
- vm4 is staging. Its staging gateway stays separate. A production web gateway needs its own unit and port: a second systemd instance on port 3002, with the address and port set in the admin. Alternatively give vm4 only the voice node, which needs no database.
- Tenancy-2 VMs (vm3, vm4) reach vm1 over WireGuard: the same hub as the Pi plan, `deploy/pi/wg-vm1-hub.conf.example`; add them as peers.

When a Pi registers (8 GB), the planner moves the heavy work there (routing engine, intelligence jobs, explore). Payments, live and (by default) intercom stay on cloud VMs.

## 3. Turning it on (release agent)

1. **Deploy gateway 3.57.9** with `release.sh`. Every gateway node now reports itself; the Cluster page lists them. Nothing changes in routing until a placement is saved.
2. **Secrets** (Vault / `/etc/coroute/...`, never git):
   - `CLUSTER_TOKEN` (32+ random characters) on every gateway node, the vm1 applier (`/etc/coroute/cluster-applier.env`) and each agent (`/etc/coroute/agent.env`);
   - `VOICE_LINK_SECRET` on the live nodes (vm1, vm2) and on the voice node.
3. **vm1:**
   - set `CLUSTER_WEB_FALLBACK="<vm2-private-ip>:3000 127.0.0.1:3000"`;
   - install `jq`;
   - copy `apply_placement.sh` units: `install -m 644 deploy/cluster/coroute-cluster-apply.{service,timer} /etc/systemd/system/` then `systemctl enable --now coroute-cluster-apply.timer`;
   - deploy the updated `Caddyfile.vm1` (with the `import /etc/caddy/cluster/*` lines).
4. **Each extra machine (VM or Pi):**
   - install the gateway code (or only `deploy/agent` + `src/cluster/node_stats.js`);
   - fill `/etc/coroute/agent.env`;
   - `systemctl enable --now coroute-node-agent`;
   - approve it in the admin and set its address.
5. **Intercom node:**
   - on the chosen VM, fill `/etc/coroute/voice.env` and `systemctl enable --now coroute-voice`;
   - on the live node(s) set `VOICE_RELAY_MODE=remote`, `VOICE_LINK_HOST=<private/WG address>`, and open port 3011 to the voice node only;
   - in the admin, place "Intercom (voice)" on that VM.
6. **In the admin:** place features (or use the suggestion), save, and watch the Caddy reload in `journalctl -u coroute-cluster-apply`.

## 4. Safety rules kept

- Nothing in this feature can change SOS, crash or emergency-text paths. Safety jobs are pinned, live is pinned, and `/ws` stays on the live node.
- An empty or broken placement falls back to today's routing (vm2 then vm1). A snippet that does not validate is never loaded.
- A machine cannot steal another's name: the machine fingerprint is checked, and only an admin can reset it.
- Agents report only private / tunnel addresses; public addresses are dropped. The token is compared in constant time and rate limited.

## 5. Tests

- `test/cluster_3579.test.js` (13):
  - planner capacity, balance over 4 VMs, Pi rules, measured load;
  - fit matrix reasons, validation, hysteresis, catalog mapping;
  - the voice link credential;
  - agent token / approval / name takeover;
  - admin only, placement versioning and rollback;
  - Caddy snippets (order, fallback, offline drop);
  - job preference through the lease;
  - auto mode.
- `test/voice_node_remote_3579.test.js` (3): a voice node links in (wrong secret refused); real talk flow over `/voice` with an old build on `/ws`; link loss → 503 → relink.
- Generated snippets were validated with Caddy 2.8 `adapt` against the real `Caddyfile.vm1`. Route order was checked: `/voice` before the live handle, placed features before the default upstream.
