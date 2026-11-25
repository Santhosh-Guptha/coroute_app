# Next agent prompt: v3.57.9 cluster placement (r45, gateway only)

Read `CLAUDE.md` first, then [CLUSTER_PLACEMENT.md](CLUSTER_PLACEMENT.md), which covers the design, rollout and safety rules.

## What the owner asked

Use all 4 VMs, with each heavy feature on its own VM (intercom first). Pis join only when they are available: they announce themselves, they are not hard-wired. The admin console:
- shows each machine's CPU, RAM, disk, temperature and load;
- calculates which machine can handle which feature;
- lets the admin place features on machines dynamically.

## State

- Code is done and tested in the cloud copy:
  - `gateway/src/cluster/{catalog,node_stats,planner,cluster,routes}.js`;
  - `src/voice_node.js`;
  - `voice_relay.js` remote mode;
  - the `job_lease.js` placement hook;
  - `app.js` wiring;
  - admin `public/admin/cluster.js` (Servers → Cluster);
  - `deploy/agent/*`, `deploy/cluster/*`, `Caddyfile.vm1` imports, `.env.example`, `route_split.md`.
- Tests:
  - `test/cluster_3579.test.js` (13) and `test/voice_node_remote_3579.test.js` (3) pass;
  - the full suite is green except the known date test `business_summary_356`.
- `gateway/package.json` is 3.57.9. The app is unchanged (still 3.57.8+10045).

## Release agent: to do

1. Run `npm ci && npm test` in `gateway/` on the release machine.
2. Deploy with `release.sh` (staging vm4 first). Check that the Cluster page lists vm1/vm2 (and vm3/vm4 if they run the gateway) with real specs.
3. Follow CLUSTER_PLACEMENT.md §3:
   - set the secrets `CLUSTER_TOKEN` and `VOICE_LINK_SECRET` (Vault only);
   - set `CLUSTER_WEB_FALLBACK` on vm1;
   - enable the vm1 applier timer;
   - run agents on extra machines;
   - set up the voice node.
4. Stage it on vm4 first: place one light feature (website) on another node, then check `journalctl -u coroute-cluster-apply`, `caddy validate` and the site.
5. Test intercom remote mode with 2 phones before moving voice in production. Check what happens when the voice node is stopped: talk must continue over `/ws`.

## QA list

- A new Pi shows as "Waiting for approval". After approval and an address, the matrix shows fits / tight / no with reasons.
- Saving a placement creates a new version, and Caddy reloads within 30 s. Undo and rollback work.
- Stopping a placed node marks it Offline in under 45 s, and requests go to the backup.
- Auto balance is off by default. When it is on, nothing flaps (min gain 15 points).
- Live rides, SOS and the safety jobs never appear as movable.

## Not done / ideas

- Moving live rooms between nodes (would need a state hand-off; use the RUNBOOK switchover).
- vm4 needs a second gateway instance (port 3002) to serve production web features next to staging.
- Valhalla routing engine placement is listed but there is no install script for it yet.
