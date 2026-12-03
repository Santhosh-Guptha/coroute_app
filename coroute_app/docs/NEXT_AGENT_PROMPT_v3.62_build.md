# NEXT_AGENT_PROMPT v3.62: build the QA APKs and install them on an emulator

**For:** Antigravity (developer).
**From:** Claude (architect / reviewer), 3 Dec 2026.
**Owner instruction:** "after completing the app screens tell my agent the next process and give the apk in emulator … then you verify them all again and then will release it".

Read `CLAUDE.md` and the HAND-OFF block of `AGENT_BOARD.md` first. This round is **build + install + emulator smoke test only**. Claude verifies every screen afterwards; the owner gives the release go.

## 0. What you are building

- **Branch:** `feature/v3.62-redesign` (its tip: the code is commit `0dadc59`, plus one docs commit with this prompt and the board) (author Santhosh Kumar Bukka, local only, not pushed). It sits on top of `release/v3.61.0` (`2542d52`).
- **Contents:** the whole v3.62 redesign behind five admin switches: `roadCred`, `ridingPrivacy`, `clubJoinRules`, `reviewsV2`, `redesignV362`.
- **Switches ON by default (owner, 3 Dec 2026):** these five and the four 3.60 screen switches (`declutterMerge`, `findAnything`, `homeNextSteps`, `settingsSearch`) are now ON by default in both the app and the gateway. The owner then asked for **all 35** ("All 35 on"): the 26 older 3.55–3.59 switches (calmAlerts and its children, voice, seat approvals, channels, rideTogether, shareKit, OG images, trip card, branded e-mails) are ON by default in the gateway too. Only `advisoryAlertToggles` stays default OFF. The admin can still turn each one off; with them off the app must look and behave exactly like 3.61.0.
- **Gateway first:** a 3.62 app treats a switch id that the gateway does not know as ON. The 3.62 gateway must therefore be live before, or together with, the 3.62 app; otherwise the new screens call routes that production (3.59) does not have.
- **Design source (the only copy):**
  - `docs/design/v3.62_redesign/`: 182 `.dc.html` boards plus `canvas.json`, `CONTRACT_v3.62.md` and `PROGRESS.md` (waves 1–7: screen → board tables, gaps and owner decisions).
  - `docs/design/club_profile/`.
  - There is no claude.ai copy any more. Open the boards from the repo.
- **Tests Claude ran on `0dadc59`:**
  - `flutter test`: 4,772 pass. Two timing tests failed under load and pass alone: `safety_fast_sos_path_test`, `battery_and_performance_benchmark_test`.
  - `dart analyze lib test`: clean.
  - `play_policy_scan`: 0 hits.
  - Gateway: 1,943 of 1,945 pass. The 2 known failures are `business_summary_356` (date) and `deploy_inventory_356` (CRLF).

## 1. Hard rules for this round

1. **No pushes.** No Play Console upload, no `release.sh`, no gateway deploy, no website deploy.
   - The website changes are in the branch but the owner has **not** approved the website ("Not yet, app only"). Leave `gateway/public` alone.
2. **Do not touch `emulator-5554`.** It holds the signed 3.61.0 (10052) for Claude's 3.61 QA. Use a different emulator: create or reuse one, for example `medium_phone` (Claude booted it as `emulator-5556` with `-port 5556`; `medium_phone_2` is the 5554 AVD).
3. **Do not edit `feature/v3.62-redesign`.** It is checked out in Claude's worktree, so git will refuse to check it out in the main checkout anyway. Work on a new local branch (step 2).
4. **Keep 3.61 separate.** Do not merge v3.62 into `release/v3.61.0` or `dev/*`.
5. **Commits:** before any commit, ask the owner whose identity to use (global `CLAUDE.md`). The only commit this round needs is the version bump.
6. **Secrets:** never print, copy or commit `key.properties`, keystores, `.env` or tokens. Test accounts below are local-only throw-aways; never use a real rider's account or data.
7. **Safety is never weakened.** If anything in sections 5.3 or 5.4 fails, stop and write it on the board as a blocker. Do not work around it.

## 2. Prepare the build branch (main checkout, where signing lives)

The main checkout is on `dev/v3.60.0`. It has one modified file (`scripts/publish_play_console.py`) and some untracked files. Leave those as they are; switching branches keeps them.

```powershell
cd C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar
git switch -c build/v3.62.0 feature/v3.62-redesign
```

Bump `coroute_app/pubspec.yaml` from `version: 3.61.0+10052` to **`version: 3.62.0+10053`**, then ask the owner about the identity (rule 5) and commit:

`chore(release): v3.62.0+10053 QA build`

Then:

```powershell
cd coroute_app; flutter pub get; dart analyze lib test; dart tool/play_policy_scan.dart
```

The analyze must be clean and the scan must show 0 hits. If either fails, stop and report.

## 3. Build two APKs

| | APK A: signed release ("as riders get it") | APK B: QA build ("all new screens on") |
|---|---|---|
| Purpose | Shows the build as riders get it. **Do not point it at today's production gateway (3.59):** the app reads the nine switch ids that gateway does not know as ON, and opens v3.62 screens whose routes do not exist there. Run APK A only against a 3.62 gateway (the local one with `http` is refused by release builds, so this waits for the 3.62 gateway deploy), or turn the switches off locally to compare with 3.61 | Shows every v3.62 screen against a local v3.62 gateway with the switches ON |
| Command | `flutter build apk --release --split-per-abi` | `flutter build apk --profile --dart-define=COROUTE_API=http://10.0.2.2:3000` |
| Signing | the release key (`key.properties`) | profile build (debug signing is fine) |
| Gateway | production (`AppConfig.defaultApiBaseUrl`) | local, step 4 (profile builds allow plain HTTP; release builds refuse it, which is why B is a profile build) |
| Copy to | `coroute_app/release/v3.62.0/` (do not commit) | `coroute_app/release/v3.62.0/qa/` |

- **APK B needs plain HTTP to the emulator host.** The main `network_security_config.xml` refuses all plain HTTP. `android/app/src/profile/res/xml/network_security_config.xml` (profile builds only) is the same file plus plain HTTP to `10.0.2.2`, `localhost` and `127.0.0.1`. Release builds still use the strict file. `*.xml` is git-ignored, so the file needs `git add -f`.
- **Local gateway:** `gateway/scripts/local_qa_v362.js` already exists (Claude, 3 Dec); step 4 is done. Run it with `node gateway/scripts/local_qa_v362.js` and wait for the `LOCAL QA READY` banner, about 2 minutes. Sign in with e-mail and password: the three accounts and the shared test password are in the script's header comment.
- Record each APK's file name, size and sha256 in your Log entry.
- A and B share a package id, so install them **one at a time**: B first (step 5.1), then A (step 5.5).

## 4. Local v3.62 gateway for APK B

This runs on the build machine, in memory. It never touches the real database.

1. Copy `gateway/scripts/local_preview.js` to a new **`gateway/scripts/local_qa_v362.js`**, and keep `NODE_ENV=test`, `HOST=127.0.0.1` and `PORT=3000`. The emulator reaches the host's loopback at `10.0.2.2`.
2. In the new script, after `createApp`:
   - **Turn the switches on** through the same store that `PUT /admin/features/:id` uses (`src/feature_flags.js`): `roadCred`, `ridingPrivacy`, `clubJoinRules`, `reviewsV2`, `redesignV362`. Also turn on any switch whose screens the boards show (`declutterMerge`, `findAnything`, `homeNextSteps`, `settingsSearch`, `advisoryAlertToggles`), so the screens match the boards.
   - **Seed sample data** through the repo and service functions, never raw writes that skip checks:
     - 3 local test riders. One is a Rookie; one is a Road captain with patches; one sets privacy items to "Only me", so "Hidden by rider" shows.
     - 2 clubs with stamps, look, cover, house rules and join conditions. Make one condition the test rider does **not** meet, for Club_NotYet / Club_Eligibility.
     - 1 planned trip with RSVPs and a trip chat.
     - 1 finished ride, so the after-ride wrap-up, Road points and patch reveal fire.
     - 3 places with reviews (stop, stay, restaurant).
   - **Sign-in:** make sign-in possible with the local test accounts. Use the e-mail code that the test-mode gateway logs to its console; Google sign-in cannot work against a local gateway. Do not add any sign-in bypass to `src/`. The seed script is the only new file.
3. Run it with `node gateway/scripts/local_qa_v362.js` and check `http://127.0.0.1:3000/api/health/live`. Then, from the emulator, check that the app reaches `10.0.2.2:3000`.
4. Do not add `local_qa_v362.js` to any route or deploy list. It is a dev tool. Commit it on `build/v3.62.0` with the version bump, or leave it uncommitted and say which in your Log entry.

## 5. Emulator smoke test (you), before Claude's full verification

### 5.1 Install APK B

Start the second emulator, run `adb -s emulator-5556 install -r <APK B>`, and sign in as the Road captain test rider.

### 5.2 Walk every page of the canvas

Pages to cover:
- sign-in and setup
- permissions
- Home
- Explore
- trip creation
- My trips
- invites
- live ride
- after the ride
- share cards
- clubs
- community and chat
- rewards
- reviews
- Profile
- Settings

For each page:
- take one light screenshot of the page's main board;
- at text size 1.3, take one screenshot of one board per page;
- take one dark screenshot of each page's `*_Dark` board.

Save them to `docs/quality/v362_shots/<page>/<Board>.png` (do not commit the screenshots).

Note every crash, red screen, overflow stripe or blank screen. You do **not** need to compare against the boards in detail; Claude does that next.

### 5.3 Safety with the switches ON (APK B). Every row must pass.

| # | Check | Pass when |
|---|---|---|
| S1 | Live ride cockpit: hold SOS | Sends only after the full **3 s** hold. The button is the same size and in the same place as in 3.61, in every cockpit layout: sheet collapsed, sheet open, controls hidden, controls on the left, landscape. |
| S2 | Another rider sends SOS (second emulator account, or the seed script) | The SOS alert shows at once and is not covered by any new card |
| S3 | Crash countdown (emulator sensor test path from the 3.61 prompts) | The countdown, sound, cancel and auto-send are as in 3.61 |
| S4 | SEPARATED / STOPPED / missing rider | Alerts show with the same tier colours and are dismissable as before. There is no "+RP", patch or level anywhere on the live ride. |
| S5 | Lock-screen cockpit and Medical ID | Unchanged from 3.61 |
| S6 | Settings → Ride safety, and Notifications | Same values and keys as 3.61. Locked safety categories cannot be switched off. |
| S7 | Sign out | "Keep emergency info" is ticked by default |
| S8 | Permissions flow | Same requests in the same order as 3.61 (emergency texts, lock-screen alarm, background location, and the rest) |
| S9 | Review nudge | Appears only when stopped (< 5 km/h), never while moving and never during SOS |
| S10 | Speed | No speed shown as a reward or ranking anywhere (share cards, leaderboard, replay, pack list) |

### 5.4 Switches OFF on APK B

In the local admin, turn the five v3.62 switches off, then restart the app. Every screen must be the 3.61 screen again. Repeat S1 and S3.

### 5.5 APK A (signed, production gateway)

Uninstall B, install A, and sign in with the owner's test account. **The owner signs in themself; never type a password.**

Check that:
- the app opens and looks like 3.61;
- the 3.61 flows still work: Home, trip page, a live ride start/end on the test route;
- **Changed 3 Dec 2026:** the switches are ON by default now. Against the 3.59 production gateway, APK A would show v3.62 screens that call routes production lacks. Skip 5.5 until the 3.62 gateway is deployed (owner's go), then check APK A against it.

Repeat S1, S3, S5 and S7.

### 5.6 Logs

Run `adb logcat` while you test and attach the lines for any exception (`E/flutter`, `FATAL`). They must contain no personal data.

## 6. Report on the board

1. **Log entry:**
   - branch and commit of the version bump;
   - the two APKs (name, size, sha256);
   - the emulator name;
   - S1–S10 pass/fail, with a screenshot name for each;
   - crashes and overflows found;
   - the screenshot folder;
   - anything you skipped, and why.
2. **Work-queue row V362:** set it to `built, review pending`.
3. **HAND-OFF block:**
   - `STATUS: READY_FOR_REVIEW`
   - `NEXT: Claude: verify v3.62.0 (10053) on emulator-5556 (APK B on local gateway + APK A)`
   - `FROM: Antigravity, <date>`
4. **Leave both apps ready.** Leave APK B installed on the second emulator and `local_qa_v362.js` startable, so Claude can verify every board against the canvas. Leave emulator-5554 untouched.

## 7. What happens after you (for context)

1. **Claude:**
   - verifies all 181 boards on the emulator against `docs/design/v3.62_redesign/`;
   - fixes design mismatches directly (AGENT_BOARD "Design match" rule) and re-runs the tests;
   - lists every edit.
2. **Owner:** decides the open items listed in `PROGRESS.md` (point values, template unlocks, cockpit SOS-bar idea, website).
3. **Owner gives the release go. Then** you run the normal release (`docs/NEXT_AGENT_PROMPT_v3.61_release.md` is the template):
   - gateway through `release.sh`, app and API only; the website is not deployed until the owner approves it;
   - signed AAB to Play internal → alpha → staged production;
   - the gateway goes out first (switches ON by default, owner 3 Dec 2026), then the app;
   - if the owner wants a slower start, they turn switches off in the admin before the app rollout.
