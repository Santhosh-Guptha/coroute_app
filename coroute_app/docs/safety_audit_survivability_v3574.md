# Ride survivability audit (v3.57.4, fork S3)

Scope: the ride must keep working, and keep protecting the rider, through a 6-12 hour ride: the app being closed,
location lost, long dead zones, server trouble, the host's phone dying, and restarts. Method: adversarial reading of
the real code paths, fixes, tests. Status words: **verified** (existing code + test), **fixed** (changed here + test),
**review** (read, judged correct, no automated test possible here), **device** (needs a phone), **gap** (open).

Checks run in the cloud: `dart analyze lib test` clean; `tool/pure_dart_test/run.sh test/ride_survivability_3574_test.dart`
17/17; `node --test test/ride_survivability_3574.test.js` 5/5 plus 20 related gateway files (presence, roster, room
snapshot, ride lifecycle, ride lock, timeline, incident, two-node, scenarios): all pass. Kotlin is not compiled here.

## Defects found and fixed

| # | Severity | Defect | Fix |
|---|---|---|---|
| D1 | High | **A stopped app was invisible.** Swiping CoRoute away (or the phone closing its screen engine) stops GPS, the group link and crash detection, while the ride notification keeps saying "Position sharing is active". Nothing told the rider. | **Tracking watchdog** in the ride service's own isolate (it survives the app's engine): the app sends a beat every 15 s; 60 s without one -> the ride notification changes to "CoRoute stopped tracking this ride" and a "Ride safety" notification rings (again after 10 and 20 min). `tracking_watchdog.dart`, `background_service.dart`. |
| D2 | High | **Location lost mid-ride was only a banner in the cockpit** (invisible with the phone in a pocket): location switched off, permission lost ("Only this time" ran out), or GPS silent while moving. A ride whose GPS could not start at all (restored in the background) failed silently. | Same watchdog: the beat carries why and for how long; off / permission lost rings after 30 s, a silent stream while moving after 3 min (a tunnel is not a fault; a parked rider is never judged). `ConvoyService.trackingBeat`, `onLocationRevoked(reason:)`, `startRealGpsTracking`. |
| D3 | High | **A restart with no signal left the rider unprotected.** After a reboot / the phone closing the app in a dead zone, the ride could only be restored from the server: "Reconnecting to your ride..." with no GPS, no track, **no crash detection** until the network came back. | The live ride's snapshot is kept on the phone (refreshed at most every 5 min and on state changes; no chat or alerts in it). With no answer from the server the ride **resumes locally at once** and is confirmed when the link is back (ended meanwhile -> closed with the "ride ended" notice; account on another ride -> that one wins). `offline_ride_restore.dart`, `ConvoyService._resumeRideOffline`. |
| D4 | Medium | **Owner's phone unreachable = nobody can manage the ride.** Only the Trip owner could end the ride; pause / resume / letting riders in needed the owner or a Lead the owner picked. A dead battery or a crash on the owner's side froze that for everyone. | **Owner cover** on the gateway: owner silent 15 min (`OWNER_AWAY_MIN`) while another app rider is online -> Trip head, else the Lead, else the earliest joiner looks after the ride (`TRIP_OWNER_CHANGED`, reason `OWNER_UNREACHABLE`; the app tells them by voice). The owner gets the ride back the moment their phone is heard (`OWNER_BACK`). The absent owner cannot be removed. Nothing happens when the whole group is in a dead zone. `convoys.js _ownerWatch`. |
| D5 | Medium | **A full offline outbox dropped the oldest message whatever it was**: after a long dead zone that could be a rider-down report, an "I'm OK" check-in or an answer to a call for help. | Least important kind first (wave, chat, hazard, status, roles); a safety message goes only when nothing else is left, and it is logged. `outbox_eviction.dart`. |
| D6 | Medium | **Stale-ride clean-up closed open emergencies.** A ride with no update for 36 h is ended by the system, which closes its open SOS as "ride ended": an unanswered emergency vanished from the admin screens. | A stale ride with an open emergency is kept (and logged) for up to 7 days after its last update. `convoys.js autoEndStaleConvoys`. |
| D7 | Medium | **"App closed" stuck to a socket that kept riding.** A BYE marks the next close as on purpose (never escalated). With the keep-alive patch (or any BYE followed by more positions) a later real loss of signal would be shown as "App closed". | The gateway withdraws a BYE when positions keep arriving 5 s+ after it; the app sends no BYE when the engine is kept. `ws.js _byeWithdrawn`, `ConvoyService._onDetach`. |
| D8 | Low | **Zombie ride notification.** A ride that ended while the app's screen engine was closed left the foreground service and its notification running after the next start. | On start with no live ride the orphan service is stopped (unless an offline solo ride owns it) and the phone's ride copy is cleared. `BackgroundService.stopOrphan`. |
| D9 | Low | Pre-ride phone check did not look at the **emergency contact** (missing, too short, or the rider's own number), and Samsung was not in the list of brands that get the brand battery steps. | New "Emergency contact" item (critical when unusable, "Set contact" opens the profile); Samsung, Tecno, Infinix, itel added. `emergency_contact_check.dart`, `device_diagnostic_service.dart`. |

## Keep the ride alive when swiped away (native patch, NOT applied)

`docs/patches/keep_ride_alive/` holds the complete patch: `RideKeepAlive.kt` (new), `MainActivity.kt` (replacement),
`RideNotification.kt.diff`, and a README with the reasoning and a 10-step device plan. Review of the earlier sketch
(docs/field_fixes_app_v364.md section 5) found these problems, all handled in the patch:

- The engine must be kept **only while a ride is live** (otherwise every swipe keeps a Dart isolate in a cached
  process). Dart tells the native side over `coroute/ride_keepalive`; with no ride the engine dies with the screen as today.
- Re-registering an EventChannel handler on every attach orphans the active Dart listener (the accelerometer could
  never be stopped). Process-wide channels are registered once per engine.
- A launch intent (ride notification button, tapped push, shared text) arriving at a **running** engine must be
  delivered at once: "kept until Dart asks" would lose it.
- `RideNotification` needed the Activity only for the lock-screen window: made process-wide so its buttons and
  updates work without a screen.
- Two activity instances must not release the engine under each other.
- Dart: `detached` now also means "screen closed, ride running": no BYE then (D7).

The Dart side is in the app and inert without the patch. Until the patch ships, D1 is the protection: the rider is
told within about a minute, and the group lead sees "CoRoute was closed on X's phone".

## Scenario matrix

| Area | Scenario | Expected | Code path | Status |
|---|---|---|---|---|
| Engine | App swiped away mid-ride (no patch) | Rider's phone rings within ~75 s; notification says tracking stopped; lead sees "App closed" | task isolate `_check`; BYE on detach | fixed + test (policy); device for the ring |
| Engine | Same with the patch | Ride keeps running without a screen | `RideKeepAlive.kt` | device (patch) |
| Engine | Phone force-kills the whole process (Samsung deep sleep) | Group sees "No signal" (escalates for a fast rider); next open shows "Your phone closed CoRoute" + brand steps | `RideKillDetector`, timeline OFFLINE | verified (existing tests); no in-process watchdog can survive this: gap by nature |
| Engine | Foreground service start refused from background | Retried on next foreground, logged | `BackgroundService._retryOnResume` | verified (earlier round) |
| Engine | Ride ended while the app was closed | No leftover notification on next start | `stopOrphan` | fixed; device |
| Location | Location switched off mid-ride | Ring after 30 s + cockpit banner; GPS resumes when back | `PermissionRevocationSafetyService` -> `onLocationRevoked('off')` -> beat | fixed + test (policy) |
| Location | "Only this time" permission expires | Ring "lost the location permission" after 30 s | same, reason `perm` | fixed + test (policy) |
| Location | GPS stream silent, screen off | Stream reopened after 20 s; if still silent while moving 3 min: ring | `GpsWatchdog` + beat | verified + fixed |
| Location | Tunnel / ghat cutting (1-2 min no fix) | Dead reckoning; no alarm | `DeadReckoningEngine`; 180 s threshold | verified + test |
| Location | Parked (idle GPS profile, no fixes by design) | Never a fault | `gpsSilentSeconds` = -1 | fixed + test |
| Location | Mock location provider | Logged once (`gps_mock_provider`); ride continues | `convoy_service` G-05 | review |
| Location | Clock set back / time zone change / midnight | Epoch-based; server stamps `lastSeen` itself; watchdog and resume tolerate a backwards step | `assess`, `usable`, `dueToSave` | fixed + test (watchdog); review (rest) |
| Location | 12 h ride memory | Live trail capped at 1,500 points, track uploaded in chunks, outbox 100 items / 6 h, tile cache capped | `live_trail`, `TrackRecorder`, `NetConstants` | review |
| Network | Whole group offline for an hour | Crash detection, SOS by text, track recording, offline link keep working; outbox keeps safety messages; resync at 4 msgs/s; gateway limiter protects the database | outbox, `SodaClient` lanes | fixed (D5) + test; review |
| Network | App restarted inside the dead zone | Ride resumes locally at once | D3 | fixed + test (policy); device |
| Network | vm1 restart / deploy mid-ride | Room restored from snapshot, riders re-JOIN automatically, alerts from the database | `room_snapshot.test.js` | verified |
| Network | vm1 down | App shows reconnecting; local safety (crash alarm, SOS by text) continues; DR promotion is manual | watchdog on vm3 | review; ops decision (auto-promote is off) |
| Network | 429 / 503 from the gateway | One jittered retry for reads; writes never repeated; SOS has its own queue + SMS | `HttpRetryPolicy`, SOS pipeline (S1) | verified (earlier round) |
| Network | Token refresh / session replaced mid-ride | Refresh first, ride lock carried over | `session_replace_signout_report_364` | verified |
| Ride state | Owner's phone dies | Another online rider looks after the ride after 15 min; handed back on return | D4 | fixed + test |
| Ride state | Owner leaves | Ownership handed over (existing v3.63) | `_handOverOwner` | verified |
| Ride state | Everyone leaves | System end; open SOS closed with RIDE_ENDED and audited | `leave`, `setTripStatus(system)` | verified |
| Ride state | Host ends with an open SOS | 409 OPEN_EMERGENCY | `trip_end_alert_resolve_364` | verified |
| Ride state | Overnight stop on a multi-day ride | Not ended: the ride only goes stale after 36 h with NO update from any phone | `flushRoom` meta touch + `autoEndStaleConvoys` | review + test (stale rule) |
| Ride state | Stale ride with an open SOS | Kept | D6 | fixed + test |
| Ride state | Two phones, one account | Ride lock (423) | `ride_lock_357` | verified |
| Ride state | Planned trip, host offline at start time | Co-host can start; riders are told the trip was not started after 24 h | `trip_plans.js` | verified |
| Cleanup | Ride end / leave / sign-out | Service, GPS, recorder, status timer, alerts' notifications, outbox, roster, phone copy of the ride all stopped / cleared | `_onTripEnded`, `leaveActiveConvoy`, `endSession`, `AlertService._clearAll` | review + fixed (snapshot, orphan) |
| Pre-ride | Device health | Location service / in use / precise / always, GPS fix, sensors, crash setting, internet, server, emergency texts + SIM, **emergency contact**, calls, volumes, Do Not Disturb, notifications + channels + full screen, background restriction, battery optimisation, battery saver, battery level, storage | `DeviceDiagnosticService` | verified + fixed (D9) |

## Open gaps (need a decision or native work)

1. **Process killed by the phone** (not just the screen closed): nothing in-process can warn. Mitigations in place:
   brand steps before the ride, "closed during ride" card, group "No signal" escalation. A system-level alarm
   (AlarmManager) could re-check every few minutes; it needs native code and a device test.
2. **Background data restricted / Data Saver for CoRoute** is not read by the phone check (needs a small native
   call to `ConnectivityManager.getRestrictBackgroundStatus`).
3. **Automatic date and time off** is not checked (the code tolerates clock steps; a wrong clock mainly skews
   times shown to the rider).
4. `_dropActiveConvoyLocally` clears a waiting SOS when the server says the ride is gone. The text-message path is
   independent, but the SOS fork (S1) should confirm a waiting SOS is never lost that way.
5. DR promotion of vm3 stays manual: with vm1 down, group features wait; local safety does not.
6. iOS is out of scope (no iOS build is shipped): the watchdog would need a different design there.

## Device test protocol (2-3 phones; one Samsung)

| # | Step | Expected |
|---|---|---|
| 1 | Live ride on A, swipe CoRoute away | Within ~75 s A's ride notification reads "CoRoute stopped tracking this ride" and the phone rings once; B's lead sees "CoRoute was closed on A's phone". Open CoRoute: same ride resumes, notification back to normal, the ring notification gone |
| 2 | Live ride, moving, turn Location off in quick settings | After ~30 s A rings "Location is turned off"; turn it on: GPS resumes, notification clears |
| 3 | Allow location "Only this time", start a ride, send the app to the background until Android withdraws it | A rings "lost the location permission" |
| 4 | Ride into a known tunnel (1-2 min) | No ring |
| 5 | Park 20 min with the screen off | No ring |
| 6 | Airplane mode on, force-stop CoRoute, open it again (still airplane mode) | Cockpit opens on the same ride (not "Reconnecting..."); the developer test alarm works; airplane mode off: group sees A again |
| 7 | As 6, but the host ends the ride while A is offline; then A goes online | A shows "ride ended"; no notification left |
| 8 | Owner's phone into airplane mode for 16 min while B rides | B hears "... You are looking after the ride"; B can pause / resume / end; owner back online: the ride is the owner's again |
| 9 | Dead zone (airplane mode) 10 min: send 5 chats, press "I'm OK" on a check, then back online | Everything arrives; nothing lost |
| 10 | End the ride while A's app is swiped away, then open A | No ride notification remains; Home shows the ride ended |
| 11 | Pre-ride phone check with the emergency contact set to your own number | Red "Emergency contact" item with "Set contact" |
| 12 | Keep-alive patch branch: README table in docs/patches/keep_ride_alive | As listed there |
