# v3.62 hand-off: state on 6 Dec 2026, and how to pick it up

Read this first in a new session, after `CLAUDE.md`. Then read the top Log entries of `AGENT_BOARD.md`.

- **Branch:** `feature/v3.62-redesign` (worktree `.claude/worktrees/mobile-app-audit-optimize-01d5c8`).
- **Last push:** `95ce627` to GitHub `Santhosh-Guptha/coroute_app`. Pushed by the owner's choice, with this PC's saved GitHub sign-in and the git identity `santhosh`.
- **Not done:** no pull request, no deploy.

## 1. What is built (all owner-approved; designs in `docs/design/v3.62_redesign/`)

| Area | What | Main code |
|---|---|---|
| Layouts | Bold (default) / Calm on every tab, Layout page (Settings → App → Layout) | `lib/presentation/home_v3/`, `lib/presentation/layouts_v3/`, `AppLayoutStore` in `lib/data/services/home_v3_prefs.dart` |
| Club / community rides | Host flow (8 steps: basics, where/when, who, budget estimate, conditions, plan, safety, review), ride page, requests and roster, waitlist, roles, public rides after a first-ride check, Explore strip (location about 1 km) | gateway `club_rides.js`, `club_ride_routes.js`, `crew_ride_hosting.js`; app `lib/*/club_rides/` |
| Pillion seats | The bike's rider says yes, the host sees every pair; operator pillions are friends-only with consent (`PILLION_ASK/ANSWER`); pillion-first Calm Alerts peer check (switch `pillionPeerCheck`; reviewed: no added delay, thresholds unchanged) | gateway `crew_ride_pillions.js`, `convoys.js` `_pillionFirst`; app `lib/*/pillion_seats/` |
| Feed | Community feed and rider feed (Instagram-style for rides: finished ride + route, photos, route questions; likes, comments, save route, share), follow, Upcoming trips, interest, early join (48 h, max 60 % of seats), notices (max 3 a day) | gateway `feed_routes.js`, `feed_store.js`, `event_cards.js`; app `lib/*/feed/` |
| Trip planner | Up to 14 days, stops, stays, carry list (40 items, Required / Suggested), Plan B decided by host or lead | gateway `itinerary.js`, `trip_planner*.js`, `trip_templates.json`; app `lib/*/trip_planner/` |
| Operators v2 | Business page, trips, departures (up to 60 days), trip lead and backup, web console (`public/operator/console_v2.js`), in-app Operator mode, weather move with a 24 h seat hold, SOS-only emergency info for leads | gateway `operator_trips.js`, `operator_trip_routes.js`; app `lib/*/operators/`; `docs/operators_v2_migration.md` |
| Text size | In-app Text size (Settings → Appearance & language): Match my phone (default, 0.85-1.3x), Small, Standard, Large, Largest. `DsListRow` puts the value under the label when it does not fit; 37 button pairs use `FitRow` | `lib/domain/ui/text_size.dart`, `lib/data/services/text_size_store.dart`, `main.dart` builder, `lib/core/ui/design_kit.dart` |
| Marketing | WhatsApp / Instagram status image and message; promo videos (30 s, 15 s, square 20 s) and an influencer kit | `docs/marketing/launch/`. The mp4/wav files are NOT in git (about 36 MB, on this PC only); `video/source/render.py` and `audio.py` rebuild them |

Admin switches: every v3.62 switch is ON by default; OFF gives the old behaviour (`gateway/src/feature_flags.js`). New switches: `homeStoriesV3`, `clubRidesV2`, `communityRidesV2`, `pillionSeatsV2`, `pillionPeerCheck`, `tripPlanner`, `communityFeed`, `riderFeed`, `operatorsV2`.

Owner decisions that bind every build: `docs/design/v3.62_redesign/DECISIONS_community_operator_6dec.md`.

## 2. Verified on 6 Dec 2026

- **Gateway:** 294 test files, 2,080 tests, all pass (per-file runner, below). `node deploy/gen_caddy_routes.js --check` gives 904 routes, current.
- **App checks:** `dart analyze lib test` is clean. `dart tool/play_policy_scan.dart` finds 0 hits.
- **Flutter:** `flutter test` gives 5,763 passing tests.
- **Emulator-5556:** profile APK against the local QA gateway, phone text size 1.3x. Checked:
  - sign-in, Home, Explore, Feed, Community;
  - hosting a crew ride (all 8 steps), a rider asking for a seat (via the API), the host letting them in;
  - the Pillions page and Text size.
- **Privacy:** a rider who has only asked gets no meet point; the host is shown by short name only.

## 3. Open (not built or not checked)

- **QA seed:** `gateway/scripts/local_qa_v362.js` has no feed posts, operator trips or planner trips yet. Those screens are covered by tests only; add seed data to check them on the emulator.
- **Not built yet:**
  - automatic number-plate blur (manual blur only);
  - per-day route drawing in the planner;
  - weather Plan B suggestions;
  - the operator live board as a map (it is a list today);
  - an "Ask a question" inbox;
  - operator auto-join (a join code is shown instead);
  - partial-day seat counts for club rides;
  - an audit line for comment review;
  - women-only seats (needs a privacy-policy line and the owner's OK);
  - "Ride this route" plans only to the route end.
- **Release work (owner decides):**
  - a pull request to `main`;
  - the version bump;
  - the release APK / AAB;
  - deploying the gateway through `gateway/deploy/release.sh`;
  - the website stays a preview (`docs/website_preview_v362/`) until the owner approves it.
- **Separately:** the v3.61 hand-off. When the owner says Antigravity's 3.61 APK is built, Claude installs it on emulator-5554 (`medium_phone`) and goes through the Phase 2 QA table in `docs/NEXT_AGENT_PROMPT_v3.61_release.md`.

**Testing team:** the tester plan (setup, numbered tests with expected results, safety regression, bug template, sign-off) is in [TESTER_PROMPT_v3.62.md](TESTER_PROMPT_v3.62.md).

## 4. Owner rules (in force; also in CLAUDE.md §1)

- **No payments:** no payments for operators or communities anywhere, in the app or on the website. No prices, fees or pay links. Riders and operators settle up in person. Operator trips may show one neutral line only.
- **Commits and pushes:** no commit, push or deploy unless the owner asks. Before each one, ask whose identity / token to use.
  - The Azure DevOps tokens (in WSL) are for the `ivis-india` org only. They do not work for this GitHub repo.
- **Secrets and personal data:**
  - Secrets are never printed, copied or committed.
  - Personal data (e-mails, phones, medical, exact coordinates) stays out of logs, reports and commits.
  - The owner's e-mail is private.
- **Safety and policy:**
  - Safety is never weakened (SOS, crash detection, `ALWAYS_ON` in `gateway/src/ride_kind.js`).
  - The Play policy scan must print 0.
- **Files and folders:**
  - Designs and the website preview are edited in the repo only, not as claude.ai artifacts.
  - The owner's device folder disallows deletes: move unwanted files to `_to_delete/`.
- **Line endings:** keep each file's own. `AGENT_BOARD.md`, `gateway/public/privacy.html`, `docs/trip_plans_api_v364.md` and many working-copy files are CRLF; check with `file`.
- **Short-name rule:** show a rider's short name, never the username (app `StatusText.safetyName`, gateway `firstNameOf` / `shortNameOf`, fallback "Rider").

## 5. How to test (this PC has about 3 GB of free memory)

- **Flutter tests:** never run them in parallel with other heavy work. For targeted files, use the lock wrapper: `node tool/qa/ftest.js test/x_test.dart`. For the full suite: `flutter test -j 2` with the emulator stopped, about 55 minutes.
- **Gateway suite:** `bash tool/qa/gw_each.sh <out.txt>` runs each file alone with a timeout. Plain `npm test` with concurrency 4 can hang here.
- **QA APK:** run `flutter build apk --profile --target-platform android-x64 --dart-define=COROUTE_API=http://10.0.2.2:3000`, then stop Gradle (`cd android && ./gradlew --stop`). If an older APK with a higher version code is installed, uninstall it first.
- **Local QA gateway:** from `gateway`, run `node scripts/local_qa_v362.js` and wait for "LOCAL QA READY" (about 2 minutes). It is in memory, so restarting it signs the app out. The test accounts and notes are in the script header.
- **Emulator:** start `medium_phone_2` on port 5556 with `-gpu swiftshader_indirect -memory 2048`, and drive it with `bash tool/qa/emu.sh shot|ui|tap|text|key|swipe|font`. The sign-in screen is FLAG_SECURE (screenshots come out black); use `emu.sh ui` there.
- **Second rider:** to act as a second rider, run `node ../tool/qa/qa_api.js ../tool/qa/qa_example_ask_seat.js` from `gateway`.
