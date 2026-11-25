# CoRoute 3.57.4: safety audit fixes (SOS, detection, survivability) on top of 3.57.3 field fixes

Paste everything inside the block below into the release agent.

```markdown
Release 3.57.4 (app build 10041, gateway 3.57.4). It INCLUDES everything in docs/NEXT_AGENT_PROMPT_v3.57.3_field_fixes.md
(not released yet) plus the safety audit below. Cloud work is synced as rounds r39 + r40 (md5-verified; zips in _incoming/).
Same rules: no secrets/IPs/e-mails/phone numbers in chat or commits; production read-only; release only via
gateway/deploy/release.sh vm2 -> vm1 -> vm3; never weaken SOS/crash/emergency/ride lock.

Good news vs the 3.57.3 note: the Dart toolchain was restored in the cloud, so ALL Dart in r39 + r40 is analyzed
(`dart analyze lib test`: no issues) and the pure/logic tests pass. Still NOT run: Flutter widget tests and any Kotlin build.

## Safety audit: what was found and fixed (details + scenario matrices + device protocols in
## docs/safety_audit_sos_v3574.md, docs/safety_audit_detection_v3574.md, docs/safety_audit_survivability_v3574.md)
SOS pipeline and safety notifications
- Group SOS could reach nobody: push skipped riders whose socket only looked open. Now delivery receipts (SOS_SEEN,
  feature `seen1`): riders who did not confirm in 8 s get the push too; nobody confirmed in 45 s -> ring again.
- The rider in trouble now sees "Alarm reached 2 of 4 riders" or "No rider has confirmed yet. Call 112 ...".
- "I am safe" pressed while the SOS was still sending left the group with an open alarm: the cancel is remembered and
  closes the alert when the server shows it.
- Emergency texts label an old position ("Position from 14:02.").
- NATIVE (3 lines, CoRouteMessagingService.kt): SOS notification repeats until looked at when the app is not running.
- Pre-ride check: "SOS alert sound" row (critical when the channel is muted) and "Emergency contact" row.
Detection
- Real crash missed when GPS dropped at impact (estimated fixes counted as "still riding"): fixed.
- Rear-end hit while stopped was never detected: new path (severe impact + bike down or shoved + stillness).
- 2 min blind time after "I'm OK": ends when the rider rides off (> 25 km/h).
- Accelerometer stream stall with screen off: detected, restarted, logged (crash/accel_stalled).
- Server "Possible incident" false alerts: staged rule (rider asked first; Lead paged after 90 s without answer;
  silent phone near others = at once; silent in a likely dead zone = after 10 min). INCIDENT_ASK_S=0 restores the old rule.
- Lead no longer told "Stop the group and call" for a rider in a known no-network stretch (double wait, honest wording).
Survivability
- Swiping the app away stopped GPS/crash detection silently: a watchdog in the ride service's isolate now rings
  "CoRoute stopped tracking this ride" (also for location off / permission lost / GPS silent while moving).
- Restart with no signal: the ride resumes locally at once (GPS, track, crash detection), confirmed with the server later.
- Owner phone dead > 15 min (OWNER_AWAY_MIN): Trip head / Lead / earliest joiner can pause, resume, end.
- Offline outbox never drops safety messages first; stale-ride clean-up keeps rides with an open emergency (7 days);
  BYE withdrawn when positions keep arriving; orphan foreground service stopped; Samsung/Tecno/Infinix/itel battery steps.

## Kotlin work for you (cannot be built in the cloud)
1. Build + test the 3-line change in CoRouteMessagingService.kt and the one-line SafetyChannel.kt change from 3.57.2.
2. docs/patches/keep_ride_alive/ (RideKeepAlive.kt, MainActivity.kt replacement, RideNotification.kt.diff, README with a
   10-step device plan): this is the real fix for "tracking stops when swiped away / Samsung". Apply on a BRANCH, build,
   run its device plan on Samsung + one more brand, and report to the owner before merging. The Dart side
   (ride_keep_alive.dart) is already in and does nothing without the patch.
3. Device check: does the tracking watchdog ring from the service isolate (flutter_local_notifications registered there)?
   If only the notification text changes, report it.

## Tests to run
- flutter analyze; flutter test (all). Especially widget tests not run in the cloud: sos_queue_test, convoy_network_test,
  incident_ui_test, sos_sms_text_356_test, alert service tests, permission_revocation_safety_test, settings_minimal_355,
  pre-ride phone check tests, missing_rider_sos_355, pillion_group_safety_355, emergency_texts_safety_357.
- cd gateway && npm test (cloud: 1831 / 1831 pass); node deploy/gen_caddy_routes.js --check.
- New env vars are optional (documented in .env.example): SOS_SEEN_FALLBACK_MS, SOS_UNSEEN_REALERT_MS, INCIDENT_ASK_S and
  the other incident thresholds, OWNER_AWAY_MIN, ORACLE_* lanes, PUSH_LOG.

## Device protocols (never ask anyone to crash; use the rigs described in the docs)
Run and tick the three protocols: SOS (9 steps, 3 phones), detection (10 steps: sandbag/pole rig drops, metal box for
GPS loss, pushed-over parked bicycle, speed breakers/gravel, screen-off 30 min per brand), survivability (12 steps:
swipe away -> rings within ~75 s, location off -> rings ~30 s, airplane-mode restart resumes the ride, owner away 16 min,
dead-zone outbox, ride ended while closed). Send the owner a pass/fail table with phone models.
```
