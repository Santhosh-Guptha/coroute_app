# CoRoute 3.57.2+10039: planned trips must never open the cockpit (owner report)

Paste everything inside the block below into the release agent.

```markdown
Owner tested on a phone: "a planned trip still starts / shows the cockpit, and the design screens (Trip planned,
Your trips, My trips, trip page) are not in the app". Same rules as always (no secrets/IPs/e-mails in chat or commits,
production read-only, release only via gateway/deploy/release.sh vm2 -> vm1 -> vm3, never weaken SOS/crash/ride lock).

Why this happens: planned trips need BOTH the 3.57 gateway (POST /api/convoys with startMode 'later' answers
{plan:true, tripId}; GET /api/trips?scope=...) AND app build >= 10037. If vm1/vm2 still run gateway 3.56 (no 3.57 entry
exists in VM_OPERATIONS_LOG.md), the server makes the old PLANNING ride room, the app activates it (cockpit) and the
"Your trips" screens stay empty. The app now (3.57.2) never opens the cockpit for a not-started ride even then, but the
designed screens only work with the 3.57 gateway.

1. Check and report (VM names only):
   - /api/health "version" on vm1 and vm2 (expected 3.57.2 after step 3; report what it is now).
   - GET https://<site>/api/trips?scope=upcoming without auth -> 401 (route exists). With a test rider token -> 200 {trips:[]}.
   - Which app build is on the owner's phone (Settings > About) and which build the internal testing track has.
2. Working tree: round r37 is synced (md5 in _incoming/). Changes: convoy_service.dart (create/join never activate a
   PLANNING room: it becomes an "Older plan"), home_trips_section.dart (Older plan card on Home), version 3.57.2+10039 /
   gateway 3.57.2. Run `flutter test` (all), `dart analyze`, `cd gateway && npm test` (background), gen_caddy_routes --check.
3. Deploy gateway 3.57.2 to vm2 -> health -> vm1 -> health -> vm3, then smoke:
   - POST /api/convoys {startMode:'later', ...} with X-CoRoute-Build: 10039 and a test rider -> {plan:true, tripId:'TRP-...'}
   - GET /api/trips?scope=upcoming -> the plan; DELETE/cancel it after (POST /api/trips/:id/cancel).
   Record the deploy in VM_OPERATIONS_LOG.md.
4. Build 3.57.2+10039 (AAB + APKs), publish to internal testing, install on 2 phones and run, with screenshots:
   a. Ride tab / + -> Start or plan a ride -> When = Plan for later -> Save plan -> "Trip planned" screen (invite
      buttons, code). Done -> Home shows "Your trips" with the trip. NO cockpit, NO ride notification, NO tracking.
   b. + -> My trips: Upcoming shows it. Open -> trip page (host): Invite, Edit, Trip chat, Start ride.
   c. Invite phone B -> B gets the push -> I'm going -> B's Home shows the trip; B's My trips shows it.
   d. A taps Start ride -> A's cockpit opens. B gets "Ride started" -> Join ride -> B's cockpit opens.
   e. Plan for later on a phone still on 10036/10037 (if available) -> on 10039 it shows "Older plan" in Home and
      My trips, never the cockpit until Start.
   Send the owner the screenshots of a-d.

## Also in 3.57.2 (round r38, app only; no gateway change)
- Cockpit: unchanged map layers (tiles, route, ridden track, stops) are reused instead of rebuilt; a new tile provider
  was created on every rebuild (fixed). Rider/SOS/incident markers still rebuild every update on purpose.
- Battery saver on during a live ride: one notice per ride with Open settings (never spoken, hidden during an emergency).
  NATIVE: SafetyChannel.kt gets "openBatterySaverSettings" (one line, ACTION_BATTERY_SAVER_SETTINGS) - build and test.
- Hot phone (thermal SEVERE, or MODERATE with battery <15 % not charging): gentler non-safety GPS cadence, tile
  prefetch paused; off at once when an emergency opens; back after 60 s cool. Uses the existing RideWindowChannel thermal status.
- Download map around me: ~25 km around the last known position, zoom 9-15, max 3,500 tiles, Wi-Fi (or mobile if
  allowed), battery >30 % or charging, never during ride/SOS; Settings > Ride > Offline map.
- Solo ride without destination: check-in timer offer (30/60/90 min, Settings > Road safety); reminder 5 min before,
  prompt, loud last call, then one SMS to emergency contacts "missed check-in, not an SOS" (kind C, never closes an SOS);
  late I'm OK sends "checked in, OK"; riding at speed counts as a check-in.
- Play: emergency-texts disclosure / SMS declaration must also cover the missed check-in and "checked in, OK" texts
  (plus the battery text from 3.57.1).
- Checks: dart analyze clean; pure tests cockpit_heat_powersave_364 9, map_around_me_checkin_364 10, safety_realworld_364 12,
  emergency_texts_357 22, route_live_364 19, location_cadence 6, perf_v364 5, fuel_v364 16, legacy_plan_364 3: pass; Play scan 0.
- Device QA: DevTools performance overlay on a 3-phone ride (frames < 16 ms, map layers not rebuilt on position updates);
  battery saver mid-ride -> notice once; `adb shell cmd thermalservice override-status 3` -> gentler GPS + prefetch paused,
  SOS -> full rate at once, `cmd thermalservice reset` after; fresh install on Wi-Fi -> map around me downloaded, works in
  airplane mode; solo no-destination ride with 30 min check-in standing still -> text to test contact at ~40 min, I'm OK
  -> "checked in, OK"; riding at speed -> no prompt.
```
