# CoRoute app v3.60.0+10051: audit, fixes and production readiness (Claude review, 2 Dec 2026)

Branch `claude/mobile-audit-v3.60` (from `dev/v3.60.0`). Nothing committed. Evidence lives in
`docs/quality/device_qa_v3.60/` (screenshots, videos and renders are git-ignored: they show the owner's account).

## H. Verdict first

**Not yet ready for Production rollout. Ready to keep testing on `internal` / `alpha`.**

- **Code:**
  - The code is in good shape. `dart analyze lib test` is clean.
  - The Play policy scan finds 0 hits.
  - The test suite passes, except for one known false-failure group (see F).
- **What blocks Production:**
  1. **P1 layout:** the cockpit orbit button overlaps the top alert and share-code cards on small phones and at large text (see D-1).
  2. **Device QA that only the owner can do is still open:** solo and group rides, TalkBack, and SOS / crash detection on a real phone. Dark mode, text ×1.3 and offline mode passed on the emulator.
  3. **An unexplained sign-out** after repeated force-stops during start-up. It needs a look at the gateway session log.
- **What is safe as it stands:** no safety path was changed. SOS, crash detection, emergency texts, Medical ID and check-ins stay always on.

## A. Audit summary

| Area | Result |
| --- | --- |
| Static analysis | `dart analyze lib test`: No issues found |
| Play payments policy | `dart run tool/play_policy_scan.dart`: 0 hits |
| Network | `ApiClient` has timeouts on every call and in-flight guards on sign-in |
| Async safety | 6 places called `setState` after an `await` without a `mounted` check. Fixed (see C) |
| Error text | The admin device screen showed raw exception text (`ApiException(500): …`, socket errors). Fixed: it now shows the gateway's message or a plain sentence |
| Text | No typos, double spaces or placeholders in ride / home / safety strings. Jargon and SHOUTING labels on the cockpit were found; part fixed, the rest listed in G |
| Layout | Solo and group cockpit rendered at 320 / 360 / 412 dp, text ×1.0 / ×1.3, dark and light. One P1 overlap, one P2 overlap (D) |
| Tests | Golden images used by `design_shots_test.dart` are ignored by git (root `.gitignore` `*.png`). A fresh clone or CI gets 16 false failures (F) |

### Priorities

| # | P | Finding | State |
| --- | --- | --- | --- |
| 1 | P1 | Cockpit orbit button covers the top alert / share-code cards at 320×640 and 360×740 ×1.3. `_sheetAwareFab` (`coroute_orbit_control.dart`) clamps against the bottom sheet only (`minTop = padding.top + 72`) | **Fixed** (part 2; test at 320×640 / 360×740 ×1.3) |
| 2 | P1 | Unexpected sign-out after repeated force-stops during start-up (suspected refresh-token reuse → `REFRESH_REUSE` revokes the session) | Open, owner to check the gateway session log for 2 Dec, 18:47–18:56 IST |
| 3 | P2 | "Fuel" chip overlaps the chat button on the cockpit at small sizes | **Fixed** (part 3) |
| 4 | P2 | A tap on a Home hero card body did nothing; only the pill button reacted | **Fixed** |
| 5 | P2 | `setState` after `await` without a `mounted` check (login ride-lock path ×2, community time picker, admin device screen ×3) | **Fixed** |
| 6 | P2 | Raw exception text shown on the admin device screen | **Fixed** |
| 7 | P2 | 16 false test failures on a fresh clone (golden PNGs git-ignored) | Open: un-ignore `docs/design/app_shots/**` |
| 8 | P2 | Antigravity's log says "+3724 All tests passed". On this branch the baseline was 3708 passed and 16 failed | Open, to Antigravity: report the real numbers |
| 9 | P3 | Cockpit jargon and shouting labels | Part fixed (C). Rest in G |
| 10 | P3 | Back on Home closes the app with no "press again to exit" | **Fixed** (part 3) |
| 11 | P3 | Avatar and bottom-nav items are not marked clickable in the accessibility tree | **Fixed** (part 3: 34 buttons got a tap action). Still check with TalkBack on a phone |
| 12 | P3 | The Explore map preview showed no tiles on the emulator | Resolved: tiles show once signed in with a location |
| 13 | P3 | Carousels clip "Join with code" (seen again in dark mode) | **Fixed** (part 3) |
| 14 | P3 | Home "Rides near you" shows "~18,130 km" as nearest; the sun graphic overlaps the text; the distance stays stale after a location change | **Fixed** (part 3: "far from you" beyond 300 km; sun hidden at large text). The stale distance was the emulator |
| 15 | P3 | At text ×1.3, Settings cuts the language value and the app lock title short | **Fixed** (part 3) |
| 16 | P3 | Road safety "Bends and speed limits" is one long paragraph | **Fixed** (one line + "Learn more") |

## B. Screen by screen (emulator, release APK v3.60.0, Android 16, 1080×2400)

| Screen | Light | Notes |
| --- | --- | --- |
| Sign-in | ok | Screenshots are black by design (FLAG_SECURE). Survives a light→dark switch without restarting |
| Home | ok | Hero card body tap fixed in code (not yet on the installed APK). Emergency button visible without scrolling |
| Explore | ok | Map preview without tiles (P3 #12) |
| Community | ok | "Join with code" clipped in the carousel (#13) |
| Chat | ok | Clear empty state |
| Alerts | ok | Empty state |
| Profile | ok | — |
| Settings | ok | Lean, grouped. "Safety is always on" sheet ok |
| Road safety | ok | Advisory switches added in code (see E), hidden until the admin switch is on |
| Ride hub sheet | ok | — |
| Phone check | ok | 31 passed, 3 warnings expected on an emulator |
| Cockpit (solo / group) | widget renders | See D. Not ridden on the device: that needs sign-in plus a second rider |

**Signed-in device pass (2 Dec, evening).** Covered dark mode, text ×1.3 and airplane mode. Shots are `shots/5*_dark_*`, `6*_font13_*`, `7*_offline_*`; the video is `videos/f04_dark_tour.mp4`.

- **Dark mode:** Home, Explore (the map shows tiles), Community, Chat, the Ride hub sheet, Profile, Settings, the "Safety is always on" sheet and Road safety. All read well with good contrast, and nothing is hard-coded light.
- **Text ×1.3:** no overflow. Two labels are cut short:
  - Settings → Language value ("System lang…");
  - the app lock title ("…fingerprint or screen lo…").
- **Airplane mode:** saved data stays on every tab. After a failed load the "Offline · showing saved data" pill appears, and it clears by itself once the network is back.
- **Home "Rides near you":**
  - With the emulator located abroad, it said "Nearest: Horsley Hills · ~18,130 km". Hide the distance, or say "far from you", beyond a few hundred km.
  - The decorative sun graphic overlaps that text, more visibly at ×1.3.
  - The distance did not change after the location moved to Bengaluru and a refresh. Check on a phone whether it uses an old saved location.
- **Road safety is a wall of text:** the "Bends and speed limits" card is one long paragraph. Fold it behind "Learn more".
- The earlier captures `shots/_invalid/*` and `videos/f03_dark_mode.mp4` show the secure sign-in screen or the launcher. They are not evidence.


**Solo ride on the owner's account (2 Dec, emulator, release APK).** Shots are `shots/8*`–`9*`; the video is `videos/f05_solo_start.mp4`. The location was simulated with the Android test provider at about 25–30 km/h, the optional check-in timer was not used, and SOS was not touched. The ride is named "QAsolo"; delete it when you clean up.

- **Works:**
  - New ride, then Ride together, then Start right away, Review, the pre-ride check, then the cockpit.
  - The road name and speed update live. The fuel question appears, and the range shows (495 km).
  - The ride sheet shows distance, moving time, max and average speed.
  - End ride asks to confirm and saves the ride.
  - Every cockpit control has a clear screen-reader label.
- **P2 (fixed in part 2):** the cockpit showed **"WATCH LINKED · BLE"** with no watch connected (emulator). It must only show a real connection.
- **P2 (fixed in part 2):** an orange pill says only **"Unavailable"**, without saying what.
- **P3** (the name default, the name error, "Fix it" and sentence case are fixed in part 2; the map zoom and the stacked prompts are P61 items 8–9):
  - "Start right away" still asks for a trip name. Default it (e.g. "Ride · 2 Dec").
  - The "Give the trip a name" error shows while the name box is scrolled out of view.
  - The planner map opens zoomed out to all of India, not the start point.
  - "Fix Permission" (pre-ride check, on battery items) → "Fix it"; "End Ride" / "Leave Ride" → sentence case.
  - After a ride ends, two prompts stack: the road-data question, then the rating. Show one per ride end.
- **Not an app bug:** the stale "~18,130 km" distance came from the emulator ignoring `geo fix`. It cleared with the test location provider, so finding #14 is only about hiding very large distances and the sun graphic.

## C. What was changed (all uncommitted)

| File | Change |
| --- | --- |
| `lib/presentation/home/home_screen.dart` | The whole hero card is tappable (InkWell + light haptic); the pill keeps its own ripple |
| `lib/presentation/auth/login_screen.dart` | `mounted` check before `setState` on both ride-lock paths |
| `lib/presentation/social/community_widgets.dart` | `mounted` check after the time picker |
| `lib/presentation/admin/admin_device_compatibility_screen.dart` | `mounted` checks after 3 awaits. Shows the gateway's message (`_errorText`), never the raw exception |
| `lib/presentation/rider/widgets/cockpit_permission_warning_banner.dart` | "CRITICAL · GPS TURNED OFF" → "LOCATION IS OFF · TURN IT ON"; "CRITICAL · GPS REVOKED" → "NO LOCATION ACCESS · ALLOW IT"; "FEATURE LIMITED · OPTIONAL PERMISSION" → "SOME FEATURES OFF · ALLOW ACCESS" |
| `lib/presentation/rider/widgets/cockpit_dual_state_banner.dart` | "OFFLINE · TERRAIN UNCACHED" → "OFFLINE · MAP NOT SAVED HERE" |
| `lib/presentation/rider/live_cockpit_map_screen.dart` | Offline group sheet in plain words ("Still working", "Back when signal returns", …) |
| `lib/presentation/rider/widgets/smart_airbag_hud_pill.dart` | "..." → "…" |
| `lib/presentation/rider/widgets/road_ahead_settings_card.dart` | "Always on." → "Speed limit warnings are always on." (bends can now get a switch) |
| `lib/presentation/explore/ride_detail_screen.dart` | No promise that rough road / twisty warnings always speak (a rider may turn them off) |
| Advisory switches (E) | `domain/safety/advisory_alerts.dart` (new), `settings_service.dart`, `intel_care_service.dart`, `safety_service.dart`, `feature_flags_service.dart`, `settings/road_safety_screen.dart`, `settings/settings_screen.dart`, `gateway/src/feature_flags.js` |
| Tests | New: `review_v360_hero_tap_test.dart`, `review_v360_cockpit_text_test.dart`, `review_v360_advisory_alerts_test.dart`. Updated for the new strings: `offline_gis_navigation_test.dart`, `permission_revocation_safety_test.dart` |
| Cockpit P1 / P2 (part 2) | Orbit button stays below the top cards and fades out when there is no room (`coroute_orbit_control.dart`, `_EdgeReporter` in `live_cockpit_map_screen.dart`). "WATCH LINKED" only for a real watch (`biometric_safety_bridge.dart`). GPS pill: "GPS good / updating / weak / No GPS" (`ride_facts.dart`) |
| Fewer words (part 2) | About 20 long texts shortened; new `DsMoreText` ("Learn more" / "Show less", `core/ui/more_text.dart`). Consent and disclosures stay fully visible |
| Share trip photo | "Adjust photo" sheet (drag, pinch, zoom slider, Reset), opened after picking. `PhotoFraming` in `TripCardConfig`; the file is never changed (`share_kit_models.dart`, `share_card_renderers.dart`, `trip_card_editor_screen.dart`, new `trip_photo_adjust_sheet.dart`) |
| Club picture | Opens "Adjust picture" with a rounded-square mask instead of cutting the centre square (`community_widgets.dart`, `avatar_crop_screen.dart` `roundMask`) |
| Permissions screen | "n of m ready" bar, missing items first, "Allow" / "Turn on" / "Needed", "Allow all needed (n)". Play disclosures unchanged |
| Trip creation | "Start right away" defaults the name ("Ride, 2 Dec"); the name error scrolls into view; Ride hub: "Ride alone or with friends, now or later" |
| Labels | "Fix it" (pre-ride check, cockpit banner), "End ride", "Leave ride" |
| Tests (part 2) | New: `review_v360_more_text_test.dart`, `review_v360_trip_photo_adjust_test.dart`, `review_v360_permissions_screen_test.dart`, `review_v360_trip_create_test.dart`, `review_v360_club_picture_test.dart`. Updated: `round9_settings_live_test.dart`, `biometric_safety_bridge_test.dart`, `ride_facts_test.dart`, `scenario_a_tunnel_blackout_test.dart`, `pre_ride_checklist_test.dart`, `minimized_cockpit_sheet_test.dart` |
| New UI, not canvas-approved | The "Adjust photo" sheet and the permissions progress bar were asked for directly by the owner and built without a design canvas. Owner to look at them on the next build |
| Part 3: planner and ride end | The planner map zooms to the start point (it stayed on all of India). One prompt per ride end: new `RideEndPromptGate` (`domain/engagement/ride_end_prompt_gate.dart`) shared by the ride wrap-up, the road-data question and the store review; "Was this a real crash?" is not gated |
| Part 3: Home | "Rides near you" says "far from you" beyond 300 km (`ExploreRanking.nearKmLabel`); the sun / moon is left out at text above x1.15 and the top of hero cards is darkened (`PlaceArt` `orb`, `topScrim`); "Press back again to exit" on Home (`rider_home_screen.dart`) |
| Part 3: Community | "Join with code" (and every community card button) is never cut: less padding, label scales down (`club_widgets.dart`). Club type icons: not built, the gateway sends no club type (a new field needs the owner's OK) |
| Part 3: Settings | "App lock" title (how it unlocks is in the subtitle); at large text the language choice goes under its title, full width |
| Part 3: Cockpit | D-2 fixed: the right-hand control column ends below the top cards; short of room it leaves out the quick toggles (also in quick settings), then puts the chat button beside the column (`CockpitColumnFit`). Test fails 10 cases without the fix. Status pills in sentence case ("Mic on · tap to turn off", "Remote paired", "Low fuel", "Watch linked", "Give way", "Last seen", "Aman · going for fuel"…); section overlines stay as they are |
| Part 3: Ride kinds and texts | Shorter ride-kind lines, "Alone or with friends: pick a kind". Four more long explanations shortened. Consents, Play disclosures and safety prompts are kept in full on purpose |
| Part 3: Accessibility (P3 #11) | 34 buttons (nav bar, Ride key, avatar, Home Emergency, quick actions, Explore, chat, community, locked-cockpit chip…) used `Semantics(button: true, excludeSemantics: true)` without a tap action, so TalkBack could not activate them. Each now has its own `onTap`. SOS buttons keep "press and hold" (`onLongPress`), unchanged. A source-guard test stops the pattern coming back |
| Tests (part 3) | New: `review_v360_ride_end_prompt_test.dart`, `review_v360_home_near_test.dart`, `review_v360_community_card_test.dart`, `review_v360_a11y_tap_test.dart`; extended `review_v360_cockpit_text_test.dart` (column / chat overlap); updated `behaviour_regressions_test.dart` (back to exit) and the pill-text tests |
| Next build list | `docs/NEXT_AGENT_PROMPT_v3.61_polish.md` (board item `P61`): bounded fixes now, canvas items later |

## D. Cockpit, solo and group text and layout (`review_v360_cockpit_text_test.dart`)

- **Matrix:**
  - Rides: solo (1 rider) and group (4 riders with long names, Lead / Sweeper / fueling).
  - Sizes: 320×640, 360×740 and 412×915.
  - Text scale ×1.0 and ×1.3, in dark and light.
  - Real fonts. Renders go to `device_qa_v3.60/render/`.
- **Checks:** no overflow errors in any case, and the SOS button is fully on screen in every case.
- **D-1 (P1):**
  - At 320×640 and 360×740 ×1.3, the orbit button sits over the top alert / share-code cards.
  - Fix for Antigravity: clamp `_sheetAwareFab` below the top card stack (measure it, or reserve its height), not only above the sheet.
- **D-2 (P2):** the "Fuel" chip overlaps the chat button at small sizes.
- **D-3 (P3, text):**
  - "LAST SEEN FIX" on rider map labels → suggest "Last seen".
  - Mixed case "Name DIVERTING FOR FUEL" → "Name · going for fuel".
  - 62 ALL-CAPS HUD labels (e.g. `biometric_pulse_hud_pill` "TRAUMA L1 · NN BPM"): consider sentence case for anything a rider reads while riding.
  - "You · Speed unavailable" next to a 52 km/h reading in the render: probably test data, but check it on a phone.

## E. New: rider switches for advisory road warnings (owner decision, 2 Dec 2026)

- **What it is:**
  - Admin switch `advisoryAlertToggles`, **default OFF**.
  - It is in the gateway catalog under Safety, and in the app's `defaultOffIds`.
  - While it is off, nothing changes: every warning stays always on (round 9).
- **When it is on, Road safety → "Warnings while riding" shows five switches** (default on):
  - rough road ahead;
  - twisty road ahead;
  - sharp bend ahead;
  - long ride and night nudges;
  - lower music when speeding.
- **Never switchable:**
  - SOS, crash detection, emergency texts, Medical ID and check-ins;
  - hazards / accidents on the route;
  - road speed limits and the overspeed warning;
  - the 2 h break reminder (it repeats every hour until a real break) and the lead's group break prompt;
  - `setAdvisory` refuses any key that is not one of the five.
- **Storage:**
  - New keys (`advisory_*_v360`). An "off" stored under the old round 9 keys can never come back.
  - The keys are not in `alwaysOnKeys` or `retiredKeys`.
- **The "Safety is always on" sheet:** when the switch is on, it stops listing the three switchable lines. It shows "Hazard warnings on your route" instead of "Hazard, rough road and twisty road warnings".
- **Music:** `SpeedAudioService` listens to settings. Turning "Lower music" off while music is lowered restores the volume at once.
- **Known limit:** a one-off night notice skipped while the switch is off counts as given for that night.
- **Tests:**
  - `review_v360_advisory_alerts_test.dart`: rules, storage, refusal of other keys, the always-on list, a break reminder at 2 h / 3 h / 4 h, and the switch rows in both themes at ×1.0 / ×1.3.
  - Gateway `feature_flags_355.test.js`: 8 / 8 pass.
- **Rollout:** needs a gateway deploy before admins can see the switch; until then the app treats it as off. Device QA with the switch on is still to do.

## F. Tests (actually run, this machine)

| Run | Result |
| --- | --- |
| Baseline `flutter test` on v3.60.0 before any change | 3708 passed, 16 failed (all 16 in `design_shots_test.dart`: golden PNGs missing because git ignores them) |
| `flutter test` after these changes | 3739 passed, 23 failed: the 16 known `design_shots_test` golden failures, 6 from the new cockpit review test comparing its own evidence renders (since fixed: renders are written only with `--update-goldens`; the file now passes, 39 / 39 with the other review tests), and 1 `account_security_round4_test` MFA case that passed when re-run alone (timing under load; worth watching). No other failures |
| `flutter test` after part 2 (2 Dec, evening) | **3772 passed, 16 failed**: only the 16 known `design_shots_test` golden failures (PNGs ignored by git). The `account_security_round4` timing flake did not recur. Plugin registrant files restored afterwards |
| `flutter test` after part 3 (2 Dec, night) | **3783 passed, 17 failed**: the 16 known golden failures, and 1 timing check in `safety_fast_sos_path_test` ("SOS sent in under 5 ms": 8 ms while 4 test processes ran at once). It passes when run alone (checked twice); nothing in part 3 touches the SOS path. Worth watching on the release machine |
| `dart analyze lib test` | No issues found |
| `dart run tool/play_policy_scan.dart` | 0 hits |
| Gateway `node --test test/feature_flags_355.test.js` | 8 passed |
| New review tests (hero tap, cockpit matrix, advisory switches) | all pass. The hero tap test fails on the old code, as intended |

## G. Still open (not fixed here)

1. Fixed in parts 2 and 3: D-1 and D-2 cockpit overlaps, cockpit wording (D-3 pills), back to exit, the clipped carousel, the accessibility tap actions. Still to check on a phone: TalkBack.
2. The sign-out after force-stops: owner checks the gateway session audit. If it confirms `REFRESH_REUSE`, widen the reuse grace for a reply lost while the app is killed mid-refresh.
3. Golden PNGs ignored by git: add `!docs/design/app_shots/**` to the root `.gitignore`.
4. Club type icons need a club-type field from the gateway (owner decision). The canvas items in `docs/NEXT_AGENT_PROMPT_v3.61_polish.md` section 3 need an approved design first.
5. Owner-only device QA:
   - a group ride (2 phones);
   - font scale 2.0 (1.3 is done);
   - TalkBack;
   - cold / warm start on an idle machine (measured 8.1 s warm and 13–14 s cold, but with tests running at the same time);
   - SOS and crash detection on a real phone (never on production from an agent).

## More ideas (features, automation, fewer settings)

- **Already automatic (round 9):** curve / limit / overspeed warnings, auto re-route, screen-on while moving, ride AOD, wind noise, and the overspeed margin (+10 %, at least 5 km/h, 0 near schools).
- **Can be automatic next:**
  - Turn on battery saver by itself below 20 % during a ride (SOS reserve already does this at 10 %).
  - Turn on low-data mode by itself on a roaming or 2G network.
  - Suggest the speed warning from the bike type in the fuel profile.
- **Switches the owner can now turn on:** `advisoryAlertToggles`, `settingsSearch`, `findAnything`, `homeNextSteps`, `declutterMerge`. All are default OFF; turn each on for `internal` first.
- **Small polish:** "press back again to exit" on Home, sentence case on the cockpit, and a "Last seen 2 min ago" label instead of "LAST SEEN FIX".
