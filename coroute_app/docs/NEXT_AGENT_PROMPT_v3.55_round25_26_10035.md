# CoRoute build 3.55.0+10035: release prompt (rounds 25-28 + every check the cloud could not do)

Paste everything inside the block into the release agent.

```
You are the release agent for CoRoute (motorcycle group / solo riding SAFETY app: Flutter Android app + Node.js gateway
+ website + web admin + operator console). Repo C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\coroute_app,
branch release/v3.55.0. HEAD is 18e7db8 (round 25 already committed as commit 29, version still 3.55.0+10034).
In the working tree, uncommitted: round 26 (admin signs in once, new-rider logout guards, fuel ask-before-reroute,
routing fallback, host hand-over), the in-app update control, round 27 (every phone / text size, real-world fixes,
NHAI helpline 1033) and round 28 (sweep of the remaining features, load test, widget tests, intercom fix).
Ship them as 3.55.0+10035. Report after each section. STOP at any failed safety gate.

The previous agent worked in a cloud sandbox WITHOUT the Flutter SDK, WITHOUT phones, WITHOUT the real servers or
Oracle. Everything it could test passed (gateway 1676/1676, ~250 pure Dart scenarios, analyzer clean, Play scan 0).
Section 5 lists EVERY scenario it could NOT run. You must run each one and fill in the results table (section 8).
A scenario you cannot run (no device, no access) is reported as NOT RUN with the reason, never as passed.

=== 0. RULES ===
- Never commit or print secrets, real IPs, OCIDs, e-mails or key paths. Never commit _incoming/.
- Never weaken SOS, crash alarm, emergency texts, Medical ID, ride lock, lock-screen cockpit, admin 2-step.
- The fuel reroute must NEVER change the route without the rider tapping "Go there".
- A forced update must NEVER cover the app during a ride, SOS, crash countdown, convoy or emergency texts.
- Privacy zones must NEVER hide the position during an SOS / crash alarm / rider-down.
- Fix code, not tests (list every test you change and why). dart tool/play_policy_scan.dart -> 0 hits.
- A failure in a SAFETY scenario (marked [SAFETY] below) blocks the Play release until fixed and re-tested.
- Read: docs/features_355/communities_chat_v360.md sections 20 to 24.

=== 1. CHECK ===
git status --short: only files of rounds 26-28 (plus _incoming/). Report anything unexpected and stop.
Do not take pubspec.yaml from any sync zip; the version is bumped only in commit 33.

=== 2. COMMITS (use git status so no changed file is left out) ===
29. DONE (18e7db8).
30. fix(auth): admins sign in once (website + app 2-step prompt), account cache refreshed on both nodes, no sign-in
    screen mid-ride, storage read retries
    gateway/public/assets/signin.js gateway/public/admin/admin.js gateway/src/auth.js gateway/src/sessions.js
    gateway/src/app.js lib/domain/auth/session_policy.dart lib/data/services/api_client.dart
    lib/data/services/auth_service.dart lib/main.dart gateway/test/admin_single_signin_363.test.js
    gateway/test/two_node_session_cache_363.test.js test/session_watch_363_test.dart
31. feat(fuel): ask before rerouting to a fuel station; fix(fuel, routing): fill-up check, closed station, GPS wander,
    detour timeouts, routing fallback
    lib/domain/fuel/* lib/presentation/rider/widgets/fuel_approval_card.dart lib/data/services/safety_service.dart
    lib/domain/route/route_guide.dart lib/domain/safety/fuel_range.dart lib/core/constants/safety_constants.dart
    lib/presentation/rider/live_cockpit_map_screen.dart gateway/src/geo.js gateway/deploy/.env.example
    test/fuel_reroute_363_test.dart test/routing_scenarios_363_test.dart test/fuel_warning_pipeline_test.dart
    gateway/test/route_fallback_363.test.js
32. fix(rides): host leaving hands the ride over; approve after end = 409; destination name
    gateway/src/convoys.js lib/data/services/convoy_service.dart gateway/test/qa_realworld_363.test.js
32b. feat(update): in-app update control: admin sets minimum (must update) and latest (asked) build + message;
    never during a ride; re-check on resume and every 6 h
    gateway/src/app_update.js gateway/src/routes.js gateway/public/admin/app_update.js gateway/public/admin/index.html
    gateway/public/admin/command.js lib/domain/update/update_policy.dart lib/data/services/meta_service.dart
    lib/data/services/app_version_service.dart lib/presentation/splash/splash_screen.dart
    gateway/test/app_update_363.test.js test/app_update_363_test.dart
32c. fix(ui): buttons never cut on small phones or with big text (FitRow, DsButton grows), ride detail header
    and "Use my location"
    lib/core/ui/fit_row.dart lib/core/ui/fit_row_spec.dart lib/core/ui/adaptive.dart lib/core/ui/design_kit.dart
    lib/core/ui/ui.dart lib/presentation/explore/ride_detail_screen.dart and the other button-row screens git status
    lists under lib/presentation test/fit_row_363_test.dart
32d. fix(safety): sibling refresh token no longer signs riders out; junk positions dropped; removed rider kept
    out; trip name capped; yelp in highway wind; NHAI helpline 1033
    gateway/src/sessions.js gateway/src/convoys.js lib/domain/audio/sound_awareness_engine.dart
    lib/core/constants/safety_constants.dart lib/presentation/safety/sos_hold_screen.dart
    lib/presentation/ride/assist_sheet.dart lib/presentation/widgets/emergency_sos_sheet.dart
    lib/presentation/ride/incident_banner.dart gateway/test/realworld_sweep_364.test.js
    gateway/test/qa_adversarial.test.js (changed on purpose: junk positions are now dropped, not clamped to 0/180)
    test/siren_realworld_364_test.dart test/mesh_realworld_364_test.dart test/sos_texts_realworld_364_test.dart
    test/scenario_battery_and_emergency_test.dart (changed on purpose: 1073 -> 1033) tool/pure_dart_test/run.sh
    docs/handbook/users/safety_guide.md docs/testing/*.md
32e. test: round 28 sweep of the remaining features, load and latency, widget tests; fix(voice): jitter reset
    gateway/test/realworld_sweep2_364.test.js gateway/test/load_latency_364.test.js
    lib/domain/audio/voice_jitter.dart test/intercom_realworld_364_test.dart
    test/privacy_rescue_card_realworld_364_test.dart test/checklist_realworld_364_test.dart
    test/fit_row_widget_364_test.dart test/ride_detail_layout_364_test.dart
    docs/handbook/users/safety_guide.pdf docs/handbook/users/_build/html/safety_guide.html
    docs/features_355/communities_chat_v360.md docs/NEXT_AGENT_PROMPT_v3.55_round25_26_10035.md
    (shared files carry several fixes: put each in the commit where most of its change belongs)
33. chore(release): 3.55.0+10035   pubspec.yaml (+ APK checksums as before)

=== 3. AUTOMATED TESTS ===
- cd gateway && npm test -> 1676+ tests, 0 failures. If job_lease / two_node_failover / jobs8 time out, re-run that
  file alone and report which.
- node deploy/gen_caddy_routes.js -> no diff.
- dart tool/play_policy_scan.dart -> 0 hits.
- flutter analyze -> 0 issues. flutter test -> all pass. See 5A for the tests that were NEVER run.

=== 4. BUILD ===
Bump to 3.55.0+10035 (commit 33). AAB + website APKs as for 10034 (main website APK arm64-v8a or universal; the 32-bit
one only at its "old phones" path). tool/check_16kb_alignment.sh on the AAB and both APKs -> all aligned.

=== 5. EVERYTHING THE CLOUD COULD NOT TEST (run every item; record PASS / FAIL / NOT RUN + evidence) ===
Devices: Samsung Galaxy S24 (One UI 6+) = PHONE A, a second Android phone (ideally small / older, Android 10-12) =
PHONE B, an iPhone with Safari = PHONE C, a laptop browser. Evidence = screenshot, screen recording, log line or
command output. For any FAIL on a phone: adb logcat -d > <id>.txt and web admin > Riders > the rider > Request app log.

5A. FLUTTER TESTS NEVER RUN (written without the SDK)
 A1 flutter test test/fit_row_widget_364_test.dart (ride detail bottom bar at 6 phone sizes x 4 text sizes; FitRow
    side by side / stacked; equal widths; taps; DsButton grows; bar height cap).
 A2 flutter test test/ride_detail_layout_364_test.dart (the owner's screenshot screen at 4 sizes x 3 text sizes:
    buttons whole, "Use my location" shown, pinned header covers the status bar after scrolling).
 A3 The widget tests that touch changed UI: test/ux_perf_responsive_test.dart (BottomActionBar),
    test/scenario_battery_and_emergency_test.dart (SOS sheet, 1033), test/e2e/ui_level_test.dart (sign-in),
    test/ux_perf_motion_widgets_test.dart (DsButton), test/sos_hold_screen_test.dart, test/crash_alarm_screen_test.dart.
 A4 The FLUTTER ONLY groups of test/siren_detector_355_test.dart and test/sos_sms_text_356_test.dart.
 Rule: when a widget test fails, open the screen: if it really cuts or overflows, fix the CODE; if the test measures
 wrongly, fix the test and say exactly why.

5B. INSTALL AND EVERY PHONE
 B1 PHONE A (S24): uninstall old CoRoute, install the NEW main APK from /download (not the 32-bit one). Pass: installs
    and opens. Fail: report the exact install message.
 B2 PHONE B (older / small): same install; the app opens; sign-in works.
 B3 Play internal testing build on PHONE A installs and opens (AAB path).
 B4 Permissions on PHONE A: location "Allow all the time", notifications, microphone, nearby devices: each prompt
    appears once, with the app's reason; denying one shows a clear message, never a crash.
 B5 Samsung battery: Settings > Battery > Background usage limits: CoRoute is NOT in Sleeping / Deep sleeping apps; the
    app's own battery prompt leads there.

5C. TEXT SIZE, DISPLAY SIZE, DARK MODE (screenshots of each)
 C1 PHONE A and B with Font size LARGEST and Display size LARGEST: Explore > a place (the owner's screenshot screen):
    scrolled, no text under the clock / battery (place name in the top bar); "Ride solo" and "Plan group ride" fully
    readable (stacked); "Navigate in your maps app" on its own line; "Use my location" asks permission and then
    draws the line from you.
 C2 Same settings: SOS screen and SOS sheet: Dial 112 / 108 / 100 / 1033 and "Send emergency SMS" readable, not cut.
    [SAFETY]
 C3 Same settings: ride invite (Decline / Join), join request card (Let in), trip report (Not now / Rate), People
    (Invite link / Enter code), trip planner bottom buttons, ride stops panel, expenses, checklist.
 C4 Same settings, DURING A RIDE: the cockpit (live map, glove buttons, quick settings, fuel card "Go there / Not now",
    incident and SOS banners of other riders). These were NOT changed on purpose; check nothing is cut or covers the
    SOS button. Anything cut -> report with screenshot (fix only after the owner agrees). [SAFETY]
 C5 Dark mode on PHONE A: the same screens as C1-C3 readable (contrast), the status bar icons visible over the photo
    header and over the folded bar.
 C6 Tablet or landscape (if available): ride detail, cockpit, SOS sheet usable.
 C7 TalkBack on PHONE A: SOS button, Join, Ride solo, Plan group ride, the fuel card buttons are announced with clear
    names; the SOS hold can be done with TalkBack. [SAFETY]

5D. SIGN-IN AND SESSIONS ON A REAL PHONE
 D1 New rider on PHONE A: sign up (e-mail verify), sign in, create the FIRST ride, start it, home button, lock the
    screen 10 min, reopen: still signed in, cockpit shows. Repeat with Google sign-up. If the sign-in screen EVER
    appears: logs (look for "Secure storage read note", "refresh", "SESSION_INVALID") to the owner. (Owner's bug.)
 D2 Airplane mode for 5 min during a ride, then back: still signed in, positions resume.
 D3 Swipe the app away during a ride, open it again: the ride is restored, still signed in.
 D4 Phone restart during a ride (owner's worst case): after the restart the app opens signed in; the ride / SOS state
    restores.
 D5 Admin: website /signin with the admin account -> ONE password, then only the 2-step code -> admin console; reload
    stays signed in. App: admin signs in -> admin console; several admin screens ask the 2-step code once.
 D6 Two phones, same rider: sign out on PHONE B; PHONE A stays signed in.

5E. GROUP RIDE ON REAL PHONES (PHONE A host, PHONE B rider, PHONE C guest)
 E1 Host creates a ride; PHONE B joins by code -> host sees "Let in" -> after Let in PHONE B is on the map within 5 s.
 E2 PHONE C (Safari) opens the invite -> "Join in your browser" -> host lets in -> PHONE C sees the map, shares its
    position; host sees the "Browser" badge.
 E3 Positions update on every screen at least every 5 s while riding (walk / ride 1 km).
 E4 Host leaves the ride -> PHONE B becomes owner and sees End / Let in without restarting.
 E5 Host removes a rider -> that rider cannot rejoin with the code (sees "The Trip owner removed you").
 E6 Paste an invite link in WhatsApp: the preview shows host first name, ride name, day.
 E7 Ride card: finish a ride -> trip report -> Share ride card (WhatsApp square and Story): no route near the start,
    end or a saved privacy zone.

5F. SOS, CRASH, SIRENS, EMERGENCY TEXTS (real phones, real network) [SAFETY: all]
 F1 SOS hold 3 s on PHONE B: PHONE A gets the alarm in under 2 s on 4G (time it with a stopwatch / recording).
 F2 SOS with the app swiped away on PHONE A (receiver): the push alarm arrives (closed-app SOS push).
 F3 SOS with NO data on PHONE B (airplane mode off, mobile data off): emergency SMS goes to the emergency contact and
    the nearest riders; the text has name, time, coordinates; no "0.00000"; check the received SMS on a real phone.
 F4 Dial buttons place real calls on a SIM phone: 112, 108, 100 and 1033 (hang up as soon as it rings; do not waste
    emergency services' time). 1033 must reach the NHAI helpline. Dual-SIM phone: the call uses the default SIM.
 F5 Crash test mode on PHONE B: countdown shows, sound and vibration; "I'm OK" stops it; letting it run raises the SOS.
 F6 Rescue beacon: after an unanswered crash test the siren and flash start; touching the screen silences it; the
    bystander "Stop siren" hold stops sound but the SOS stays open.
 F7 Siren alerts with a REAL ambulance or police siren (or a recording played from a speaker 5-10 m away) while riding
    or with wind (a fan): an alert within ~3-4 s; with earbuds + music the alert is spoken; music on the phone speaker
    alone never triggers it; a truck horn / temple music does not trigger it (note any false alert).
 F8 Privacy zone: save Home 500 m; start at home: PHONE A shows "Location hidden near a saved place"; raise SOS on
    PHONE B inside the zone -> PHONE A sees the EXACT position at once.
 F9 Family live link: from the SOS, share the live link; open it in a laptop browser: position moves; no phone numbers
    or medical data on the page; revoke -> the page stops.
 F10 Medical ID: during an SOS the group sees blood group / allergies; outsiders and the admin console never do.
 F11 Lock-screen cockpit and ride lock: lock the phone during a ride: cockpit on the lock screen, SOS usable from it;
    ride lock asks the code on a second device.

5G. FUEL AND ROUTING ON A REAL RIDE
 G1 Bike profile set, low range (or a long route): the card asks "Go there / Not now"; nothing reroutes until Go there.
 G2 Go there -> route to the station, then on to the destination; stop 3 min at the station -> "Filled up?".
 G3 Not now -> no new ask until worse; never an ask during an SOS. [SAFETY]
 G4 Off route -> new route within ~10 s; tunnel / no GPS -> keeps the route; airplane mode -> keeps the last route.
 G5 Lead sees "Fuel stop for the whole group" and the group gets it.

5H. MESH (NO NETWORK) ON REAL BLUETOOTH (two or more phones, mobile data OFF)
 H1 Offline link on: PHONE A and B see each other within 30 s at 50 m, and at 200 m outdoors (note the max distance).
 H2 SOS on PHONE B with no network reaches PHONE A over the mesh; PHONE B shows it was received. [SAFETY]
 H3 PHONE B walks out of range then back: a pending SOS / position arrives when back in range (store-and-forward).
 H4 Note which phones support long-range Bluetooth (Coded PHY) and which fall back.
 H5 Battery drain of the mesh over 30 min (report %).

5I. VOICE INTERCOM ON REAL NETWORKS
 I1 Hold-to-talk PHONE A -> PHONE B on 4G: clear voice, delay under ~0.5 s.
 I2 Weak signal / moving between towers: short gaps are concealed, voice recovers without restarting.
 I3 Helmet Bluetooth headset: talk and siren alert both audible; music ducks while someone talks.

5J. IN-APP UPDATE (STAGING ONLY)
 J1 Web admin > App update: Latest build = 10036 -> a 10035 phone shows the banner after reopening; Later hides it.
 J2 Minimum build = 10036 while that phone is IN A RIDE: the ride continues with no screen; end the ride ->
    "Update required" within ~15 s; "Get the update" opens the download. [SAFETY]
 J3 Set Minimum back to the server floor and Latest to 10035 -> "I have updated, check again" lets the phone in.
 Never leave production with Minimum above the build on Play.

5K. SERVERS, DATABASE, LOAD (staging first, then production after deploy)
 K1 npm test against a REAL Oracle staging database if the project has that mode (the cloud used the in-memory store
    only); otherwise run the deploy smoke checks on staging.
 K2 Two-node: after deploy, kill the app on vm1 for 30 s during a test ride: riders stay connected through vm2; SOS
    still delivered; vm1 comes back clean.
 K3 SOS latency on production from PHONE B (4G) to PHONE A (Wi-Fi): under 2 s, five tries; report each.
 K4 Load on STAGING (not production): node gateway/test/load_latency_364.test.js pattern against staging or a
    copy (20 rides x 8 riders): SOS p95 under 1 s including network.
 K5 /api/health both nodes HEALTHY; /api/meta returns minBuild / latestBuild / updateMessage.
 K6 DB 2 (intelligence database): NOT configured until the owner gives the details privately on the servers;
    report "waiting for owner" unless they did.

5L. WEB
 L1 Website on PHONE C (Safari) and PHONE A (Chrome): /, /plans, /get, /signin, /ride/<code>, /join/<code> load,
    readable at the largest text size, no horizontal scroll.
 L2 Web admin on a laptop: Settings, App update page (numbers, builds table), Plans & pricing, Riders.
 L3 Operator console: sign in, add a rider, see their ride.

Known limits (report if seen, do not try to "fix" in this release without the owner): a musical truck horn can rarely
trigger a siren alert in strong wind (1 in 20 in tests, also before); a slow police yelp in very strong wind can take
~9 s; a rider stopped far behind everyone (out of Bluetooth range of every phone) gets a mesh SOS only when back in
range.

=== 6. DEPLOY ===
deploy/release.sh, vm2 then vm1. Optional GEO_ROUTE_FALLBACK_URL only if the owner has a backup OSRM server. After
deploy: both nodes HEALTHY; /signin admin flow works on production; Command center loads; web admin > App update shows
"Server default" (do not change it on production unless the owner asks; after 10035 is live on Play the owner may set
Latest build = 10035). Then run 5K2, 5K3, 5K5 on production.

=== 7. PLAY ===
Internal testing first. Only after every [SAFETY] item in section 5 is PASS (or the owner accepts a NOT RUN in
writing). Notes: "Asks before taking you to a fuel station, smarter fill-up detection, steadier sign-in, fixes for
group rides, in-app update notices, clearer screens on every phone and text size, and the NHAI highway helpline 1033."

=== 8. REPORT TO THE OWNER ===
1. Test counts (gateway, flutter), re-run files, every test changed and why.
2. A results table for EVERY item in section 5 (A1 ... L3):
   | Item | Result (PASS / FAIL / NOT RUN) | Phone / place | Evidence (file or note) | Fix commit if any |
3. Every FAIL: what happened, the log file, the fix (commit) and the re-test result.
4. Every NOT RUN: why, and what is needed to run it.
5. S24 result in one line. Owner decisions still open: production pricing model, DB 2 details, iPhone app.
```
