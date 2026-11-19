# CoRoute 3.57.1+10038 release: handoff for the release agent

Paste everything inside the block below into the release agent.

```markdown
Release CoRoute 3.57.1+10038 (app) / gateway 3.57.1 on top of 3.57.0+10037. The cloud work is synced into the working
tree (round r35, md5-verified; zip in _incoming/). Versions already bumped (pubspec 3.57.1+10038, gateway/package.json 3.57.1).
TRIP_PLANS_MIN_BUILD stays 10037. Same rules as before (no secrets/IPs/e-mails in commits or chat; production read-only;
never weaken SOS/crash/emergency/Medical ID/ride lock; release only via gateway/deploy/release.sh vm2 -> vm1 -> vm3).

## What is new
1. Trip chat: one chat thread per planned trip (chat type `trip`, existing chat routes). Write: host, co-hosts, going,
   maybe while planned/live; invited read-only; declined/left/strangers 404; read-only after cancel/end. Filter (no
   links/e-mails/handles/bad words), block-aware both ways, host delete, report (admin GET /api/admin/chat-reports).
   "Message riders" also lands in the chat as Announcement. Push TRIP_CHAT (Messages, 10 min digest, not during a ride,
   muted trips skipped, silent in quiet hours). Unread badges on trip cards and the trip page.
2. Route editing for plans: host menu "Edit route" opens the planner prefilled; PATCH /api/trips/:id with start,
   destination, stops, round trip, polyline, durationS; validation (BAD_START, BAD_DESTINATION, BAD_MEETING_POINT,
   DESTINATION_REQUIRED); riders get TRIP_CHANGED (route).
3. + sheet: "My trips" (badge for pending invitations/older plan) replaces "Plan a trip".
4. Foreground pushes: in-app banner with the notification's buttons (max 2 + View/Dismiss, 15 s); invitations also stay
   silently in the shade; nothing during an open SOS/alert; during a live ride only ride items (Ride started without Join).
5. Plans made by 10036 (PLANNING rooms): kept as is; on 10037+ they no longer open the cockpit or start tracking; shown
   in My trips as "Older plan" (host: Start ride / Cancel plan; rider: Open ride / Leave).
6. POST /convoys/join with a plan's code before start: 409 PLAN_NOT_STARTED now includes tripId.

## Checks run in the cloud copy
- Gateway full suite: 1790 / 1790 pass. dart analyze lib test: no issues. Play scan: 0.
- Pure tests: trip_chat_route_edit_364, foreground_notice_364, legacy_plan_364, trip_plan_364, push_routing_355: pass.
- NOT run: flutter test (ui10_shell_nav_test updated for the My trips row; chat_thread_screen, trip page changes).
  Run `flutter test` and fix red before building.

## Deploy
Commit on a branch; npm test (background); `node deploy/gen_caddy_routes.js --check` (Caddyfile.vm1 regenerated,
698 routes); deploy vm2 -> health -> vm1 -> vm3; build AAB/APKs; internal testing.

## Device QA (two phones A host, B going rider, C invited)
Trip chat: B writes -> A push (app closed), tap opens trip page with chat; 3 more within 10 min = one summary push;
link/bad word refused; C sees read-only; A mutes trip -> no chat push; block between A and B -> they don't see each
other's messages; A deletes B's message; report; A Message riders -> push + Announcement in chat; unread badge clears;
B leaves -> chat gone; A cancels -> chat read-only; after Start the same chat continues during the ride.
Route edit: A Edit route -> change destination, add stop, round trip -> Save route -> B/C push "route changed",
trip page shows new route + weather.
+ sheet My trips with badge. Banner: app open on Home, trip invite -> I'm going from banner; friend request Accept;
live ride: friend request shows nothing in-app; SOS open: no banner.
Older plan: make a plan on 10036, update to 10038 -> no cockpit, My trips "Older plan", Start/Cancel work.
Plan code typed in join sheet -> invitation opens directly.
SOS regression on a live ride: SOS, crash, rider down, emergency texts as before.
```

## Addendum (round r36, same build 3.57.1+10038): fuel, speed, real-world safety
Approved list: docs/scenarios_fuel_perf_safety_v364.md. Details: docs/fuel_v364.md, docs/performance_v364.md,
docs/safety_realworld_v364.md (each has its own device QA steps).
- Fuel: the 405 km bug fixed (km now carry across rides per rider+bike; never assumes a full tank; gauge sheet at
  ride start when unknown/stale, with On reserve; range shown as a band; need-based low warning (<50 km or <1.5x next
  reliable pump ahead); "Filled up?" with Some (amount in Rs or litres); group fuel stop asks too; night prefers 24 h
  pumps; heading cone without a route; "Turn back" when the chosen pump is passed; speech only from urgent; nothing in SOS.
- Speed: tile cache indexing moved off start-up (seconds on full caches); tile clean-up 340 ms -> 7 ms (no mid-ride freeze);
  tz database not loaded before first frame; slow-link mode (positions at data-saver rate on a slow link, never SOS);
  optimistic Pause/Resume; "Your phone closed CoRoute" card with per-brand steps after a mid-ride kill; diagnostics
  uploads batched (not during ride/SOS/low battery on mobile data); perf timers p50/p95 in diagnostics.
- Safety: phone placement (pocket x0.85, backpack x0.8 thresholds; guards unchanged); crash alarm spoken; emergency text
  retries 8 tries over ~2 h; silent-rider watch for lead/sweep (3-6 min then "Stop and call"); one battery-5 % text per
  ride to emergency contacts (kind B, never closes an SOS); SOS with no ride now texts emergency contacts (was nobody);
  safety drill (never texts/calls/notifies). No native changes; no new permissions.
  Play: update the emergency-texts disclosure / SMS declaration to mention the once-per-ride battery note.
- Not feasible (documented): power-button SOS (Android does not allow; recommend Android Emergency SOS), theft/tow alert
  (needs a device left on the bike); fully native crash detector when an OEM kills the app (OEM guide + kill card instead).
- Checks: analyze clean; pure tests fuel_v364 16, fuel_reroute_363 37, map_places_logic 24, perf_v364 5, route_live 19,
  safety_realworld_364 12, crash_detector 32, emergency_texts_357 22: all pass; Play scan 0.
  NOT run: flutter widget tests (advanced_crash_detection, missing_rider_sos_355, pillion_group_safety_355,
  emergency_texts_safety_357, tile_cache_test, SafetyService/cockpit fuel tests): run `flutter test` first.
