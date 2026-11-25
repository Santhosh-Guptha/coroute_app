# CoRoute 3.57.3: field fixes from the 21 Nov group ride + daily issue collection

Paste everything inside the block below into the release agent.

```markdown
Release 3.57.3 (app build 10040, gateway 3.57.3). Cloud work synced as round r39 (md5-verified; zip in _incoming/).
Bump versions (pubspec 3.57.3+10040, gateway/package.json 3.57.3) if not already. Same rules: no secrets/IPs/e-mails/
phone numbers in chat or commits; production read-only; release only via gateway/deploy/release.sh vm2 -> vm1 -> vm3;
never weaken SOS/crash/emergency/ride lock.

IMPORTANT: the cloud had NO Dart SDK this round. Every Dart change is unanalyzed. Run `flutter analyze` first and fix
compile errors before anything else; then the tests listed below. Do not ship if analyze or safety tests fail.

## What changed (details: docs/field_issues_2026-11-21.md, docs/server_reliability_v3573.md, docs/field_fixes_app_v364.md)
Server (tested in the cloud: gateway full suite 1816 / 1816):
- SODA: 429 retried with backoff + Retry-After; priority lanes (SAFETY never waits: alerts, sos_sms, safety_audit,
  emergency_outbox; HIGH sessions/leases/users; BACKGROUND timeline/snapshots/intel); adaptive budget; shared identical
  reads; per-minute 429 summary + /metrics coroute_db_rate_limited_total. Ride-lock mark retry backoff 20 s; timeline
  event writes serialized/coalesced; leases TTL 120 s / heartbeat 20 s; sos_sms purge every 10 min.
- Caddy health on /api/health/live (health_timeout 5s, fails 3): fixes the "no upstreams available" outages riders saw as
  "app not working on 4G". Deploy: copy Caddyfile.vm1, `caddy validate` + `systemctl reload caddy`.
- Push: cross-node dedup (push_dedup, 10 min, unique rider+eventId); tokens removed on logout/session revoke;
  no pushes to accounts without a live session (SOS exempt); ride pushes stop after the ride ends; push_log (14 days,
  hashed rider key, PUSH_LOG=0 disables).
- Group stop rule (gateway/src/group_stop.js, same as app): >=70 % of riders (min 2) slow within 300 m for 60 s ->
  no stopped/separated/no-update alerts for them; riders who rode on get "Your group has stopped". Paused -> none;
  after Resume 3 min grace. ride_end diag log reason.
- Read-only daily report tool: gateway/tool/support/daily_report.js.
App (UNANALYZED, see above):
- Group stop + pause/resume rules (group_stop_rule.dart), missing-rider check no longer treats a silent phone last seen
  moving as stopped, "you stopped" hidden while moving >=15 km/h, AlertRepeatGate (same alert within 10 min silent; SOS
  always rings), speed display smoothing (~N km/h on weak GPS, no flicker, "unavailable" only after 60 s).
- Background: foreground service start failures logged and retried on next foreground; mic-type restart fallback;
  Samsung guide adds Never sleeping apps / Keep open / don't swipe away.
- Network: one jittered retry for failed GETs (writes never), dead-socket probe after network trouble (Wi-Fi<->4G).
- Intercom: adaptive jitter buffer (120 -> 240/400 ms on lossy links), windy hands-free hint to use push-to-talk.
- Split expenses screen redesigned (summary, everyone's balance with avatars, Shares split, Mark settled).
- RIDE_SUMMARY diag lines + automatic ride_end log upload (Settings > Diagnostics switch, default on).

## Tests to run
- flutter analyze; flutter test (all). Pure: tool/pure_dart_test/run.sh for test/alert_logic_speed_364_test.dart,
  test/rider_field_fixes_364_test.dart, test/ride_diag_summary_364_test.dart (+ all *_364).
- Must pass: group_safety_355, rider_map_speed, missing_rider_sos_355, alert service/tier/screen tests, voice_jitter_r8,
  intercom, api client/failover/realtime, trip_planning_lite_363, crash_alarm_screen, diag_log_355, play policy scan.
- cd gateway && npm test (background) ; node deploy/gen_caddy_routes.js --check.

## Owner decisions in this round
1. Native "keep the ride alive when swiped away" patch (docs/field_fixes_app_v364.md section 5): the root cause of
   tracking stopping on Samsung/after swipe is that all ride work runs in the activity's Flutter engine. Apply it on a
   branch, build, and device-test before merging (it changes app start-up).
2. Server "possible incident" after a hard stop + silent phone (convoys _maybeOpenIncident) is kept as crash protection
   but can produce false alerts when a phone goes quiet; ask the owner before changing.

## Device QA (3-5 phones; send the owner a short report with screenshots)
Group stop 25 min at one spot: no "X stopped" for anyone; a rider 2 km ahead gets "Your group has stopped" once.
Pause: cards clear, nothing new; Resume: nothing for 3 min. Samsung in battery saver, screen off, moving: no "Are you OK?"
and no "no reply". Weak GPS: "~N km/h", no flicker. Same alert repeating: rings once. Push after logout: none.
Push after ride end: none (except ride ended). Wi-Fi<->4G switch mid-ride: reconnect ~10 s. Intercom at 40-60 km/h on 4G.
Expenses: Fuel 1,000 split 2:1:1 -> 500/250/250. Ride >=12 min -> Settings > Diagnostics shows ride_summary lines and an
ride_end upload. SOS during pause/group stop: alarms everyone as before.

## Daily collection (start now)
Follow docs/NEXT_AGENT_PROMPT_daily_collection.md: every day run `python3 scripts/daily_collect/collect.py`
(yesterday IST) and send the owner audit_logs/<date>/SUMMARY.md (+ report/REPORT.md). Riders appear as R1..Rn only.
```
