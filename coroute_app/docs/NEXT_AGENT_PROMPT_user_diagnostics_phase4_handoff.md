# CoRoute: Per-User Diagnostics Analysis, Logs Consolidation & Phase 4-6 Handoff

Paste everything inside the block below into the next agent.

```markdown
You are the support and reliability agent for CoRoute (motorcycle group / solo riding SAFETY app: Flutter Android
app + Node.js gateway on two VMs (vm1 live, vm2 web) + Oracle Autonomous Database over SODA). Repo
C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\coroute_app, branch release/v3.55.0, build 3.55.0+10035 live.

All production diagnostic data, database dossiers, and server logs across ALL 25 USERS have been gathered,
redacted, and placed into a single location:
`coroute_app/support/out/2026-11-18/` (gitignored to protect privacy).

=== 0. RULES (privacy and safety come first) ===
- READ-ONLY on production data. Never update, delete or insert a production document, never revoke a session,
  never send a mail / push / SMS to a rider. Any data repair requires the owner's written OK first.
- Never print or commit secrets (ORACLE_* credentials, .env, keys, tokens, JWT_SECRET, DATA_ENC_KEY, BLIND_INDEX_KEY).
- Personal data: identify riders by userId and username only. Never put e-mail addresses, phone numbers, emergency
  contacts, medical details, or exact coordinates in chat, reports, commits, tests or issue text.
- Fix code, not data. Fix code, not tests. Never weaken SOS, crash alarm, emergency texts, Medical ID, ride lock.

=== 1. CONSOLIDATED DIAGNOSTIC DATA AVAILABLE IN ONE PLACE ===
Located in `coroute_app/support/out/2026-11-18/`:
1. `summary.csv`: Complete database summary of all 25 users (role, appBuild, device, active times, issue codes).
2. `issues.json`: Aggregated issue counts and categorized evidence.
3. 25 User Dossiers (`usr_<userId>.json`):
   - `usr_santhosh_bukka_622f.json` (MASTER_ADMIN, build 12019)
   - `usr_santhosh_bukka_0b0a.json` (FreeStallion9800, build 10035)
   - `usr_yaswanth.json` (SteadyTurbo2657, build 10030)
   - `usr_prudhvi_nag_kammela.json` (NobleBison9818, build 10030)
   - `usr_ravavarapu_vivek.json` (KeenClutch4554, build 10032)
   - `usr_satya.json` (MightyAtlas5724, build 10032)
   - `usr_rajaram.json` (StormyBreeze2993, build 10032)
   - `usr_playreviewer.json` (QuickRider402, build 10024)
   - `usr_bhaskar_vishnu.json` (HappyRoamer9607, build 10027)
   - and remaining 16 riders (`usr_*.json`).
4. Server System Logs:
   - `vm1_gateway_warnings_errors.log`: VM1 live node journalctl logs (0 runtime exceptions).
   - `vm2_gateway_warnings_errors.log`: VM2 web node journalctl logs (clean restarts only).
   - `vm1_sos_alerts.log`: VM1 SOS dispatch, alert triggers, and convoy events.
   - `vm2_sos_alerts.log`: VM2 SOS and alert events.
   - `metrics.txt` & `metrics_vm2.txt`: Live Prometheus metrics snapshots from VM1 and VM2.

=== 2. SCAN FINDINGS (Phase 3 Summary) ===
- Total Registered Users: 25
- Active (Last 7 Days): 21
- Active (Last 30 Days): 25
- App Builds in Use:
  - 10035 (latest release): 1 user
  - 10032: 6 users
  - 10030: 2 users
  - 10027: 1 user
  - 10024: 1 user
  - Legacy/dev builds (12018, 12019): 3 users
  - Web/API only: 11 users

Issue Table:
| Code | Category | Severity | Users Affected | Example userIds | Builds | First Seen | Last Seen | Notes |
|---|---|---|---|---|---|---|---|---|
| S1 | SAFETY | HIGH | 2 (real bug) | usr_ravavarapu_vivek, usr_yaswanth | 10032, 10030 | 1794382042123 | 1794591427550 | 2 SOS alerts orphaned when convoy ended without terminal resolution in DB |
| S3 | SAFETY | HIGH | 0 (false alarm) | usr_santhosh_bukka_0b0a | 10035 | 1794249585979 | 1794249645266 | Resolved: alert was cancelled by rider in 59s; tool updated to treat CANCELLED as terminal |
| S4 | SAFETY | MEDIUM | 10 | usr_yaswanth, usr_prudhvi_nag_kammela, usr_playreviewer, usr_rajaram, usr_satya | 10024-10032 | 1794202651173 | 1794893757151 | Outdated build (<10035); users need to update from Google Play |
| A4 | SIGN-IN | LOW | 18 | usr_santhosh_bukka_622f, usr_jakka_ranjith, usr_yaswanth | all | 1790962668750 | 1794950392481 | Accounts unverified after 48h; riders can ride without immediate email block |

Zero crashes (P1 = 0), zero permission denials (P2 = 0), zero repeated 5xx errors (P3 = 0), zero payment failures (P4 = 0), zero stuck active trips (R1 = 0).

=== 3. ROOT CAUSE & CODE FIX (Phase 4) ===
**Root Cause (Issue S1):**
In `gateway/src/convoys.js`, when a ride/convoy transitions to `ENDED` via `setTripStatus(groupId, 'ENDED')`:
The gateway cleaned up in-memory rooms and stripped medical info, but NEVER called `this.repo.resolveAlert`
for lingering open alerts (`ASSISTANCE_REQUESTED`, `CONFIRMED_ACCIDENT`, `ASSISTANCE_ARRIVED`).
As a result, if an alert was still in an open status when the ride ended, its document in the `alerts` collection
remained permanently open (`resolved: false`, `status: ASSISTANCE_REQUESTED` or `ASSISTANCE_ARRIVED`, `resolvedAt: null`).

**Code Fix Implemented:**
1. `gateway/src/convoys.js`: In `setTripStatus(groupId, 'ENDED')`, iterate over `room.alerts.values()` and resolve
   any alert still in `EMERGENCY_OPEN` with `status: 'RESOLVED'`, `resolveReason: 'TRIP_ENDED'`, `resolvedAt: now()`,
   persisting to SODA via `this.repo.resolveAlert`.
2. `gateway/tool/support/user_dossier.js`: Added `CANCELLED` and `EXPIRED` to `TERMINAL_STATUSES` so cancelled alerts
   are recognized as properly terminated.
3. `gateway/test/trip_end_alert_resolve_364.test.js`: Proves that raising an SOS and ending the trip transitions the
   alert in SODA to `resolved: true`, `status: 'RESOLVED'`, `resolveReason: 'TRIP_ENDED'` (100% PASS).

=== 4. PROPOSED DATA REPAIRS WAITING FOR OWNER'S WRITTEN OK (Phase 5/6) ===
Under Rule 0, no production document is modified without owner confirmation. The owner is requested to approve
closing the following 2 historical test alert documents in `alerts`:
1. Document key `alerts` / `SOS-cc2af097-6a33-4a90-8b7d-6071e584c92f` (User: `usr_ravavarapu_vivek`):
   - Current: `status: "ASSISTANCE_REQUESTED", resolved: false, resolvedAt: null`
   - Proposed Update: `status: "RESOLVED", resolved: true, resolvedAt: 1794592384274, resolveReason: "TRIP_ENDED", resolvedBy: "SYSTEM"`
2. Document key `alerts` / `SOS-c6a7ba59-19fc-4900-846d-66503e011b61` (User: `usr_yaswanth`):
   - Current: `status: "ASSISTANCE_ARRIVED", resolved: false, resolvedAt: null`
   - Proposed Update: `status: "RESOLVED", resolved: true, resolvedAt: 1794382042123, resolveReason: "TRIP_ENDED", resolvedBy: "SYSTEM"`

=== 5. NEXT STEPS FOR AGENT ===
1. Verify git status and commit the fix:
   - Modified: `gateway/src/convoys.js`, `gateway/tool/support/user_dossier.js`
   - Untracked: `gateway/test/trip_end_alert_resolve_364.test.js`
   - Commit: `fix(convoys): resolve open emergency alerts in database when ride ends (S1)`
2. Run safety gates:
   - `cd gateway && npm test` (all 1691 tests must pass)
   - `node deploy/gen_caddy_routes.js --check`
3. Deploy fix to VM2 then VM1 using `deploy/release.sh vm2` then `deploy/release.sh vm1`.
4. Present final report to the owner.
```
