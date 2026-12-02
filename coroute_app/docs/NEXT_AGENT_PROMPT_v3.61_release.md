# Agent prompt: finish v3.61, build it, release to testers, then to production

**Owner's request (2 Dec 2026):** "give the full prompt so that it will build and release apk to first testers and if testers approves then to prod".

This is the owner's go-ahead for:
- a release branch and commit, under the git identity the owner names (see step 3.3);
- a signed build;
- publishing to the Play testing tracks.

**Production needs a second, separate yes from the owner** after the testers approve (Phase 5).

| | |
| --- | --- |
| **Roles** | Claude wrote this. Antigravity runs it. The owner and the testers tap the phones and approve. |
| **Board item** | `P62` in `AGENT_BOARD.md` |
| **Version** | app `3.61.0+10052`. The gateway stays at `3.59.0` (see Phase 4). |
| **Read first** | `CLAUDE.md`, the HAND-OFF block of `AGENT_BOARD.md`, `docs/quality/AUDIT_v3.60_REVIEW.md` (sections C–G), `docs/RELEASE_HANDOFF.md`, `docs/PLAYSTORE_PERMISSIONS.md`, and the Log entry "App Release `3.60.0+10051`" on the board (the last release; repeat its steps). |

---

## 0. Rules (must; any break stops the release)

- **Secrets:** never print, log, copy or commit them. This covers `key.properties`, keystores, the Play service-account JSON (`play-service-account.json`), `.env`, FCM JSON, every key and password, and `CLUSTER_CREDENTIALS.md`.
  - No real IPs, OCIDs or e-mails in tracked files.
  - Testers' names, e-mails and phones stay out of the board and the logs: write "tester A", "tester B".
- **Never commit:**
  - `_incoming/`, `_to_delete/`, `support/out/`, `audit_logs/`;
  - `*.local.env`, `.env`;
  - the binaries in `release/` (only `SHA256SUMS.txt`);
  - `docs/quality/device_qa_v3.61/` screenshots.
- **Safety is never weakened:** SOS, crash detection, emergency texts, Medical ID, ride lock and the lock-screen cockpit.
  - Never shorten consent or Play disclosure texts.
  - Never test SOS or crash detection against real emergency contacts. Use test contacts and the owner's test accounts only.
- **No payment words** in the app: `dart run tool/play_policy_scan.dart` = 0 hits.
- **Admin switches stay as they are.** Every new switch ships OFF; this includes `advisoryAlertToggles`, `declutterMerge`, `findAnything`, `homeNextSteps` and `settingsSearch`. Testers may get a switch only through the `internal` group, and only if the owner says so on the board.
- **Gateway changes:**
  - only through `gateway/deploy/release.sh`, and only in Phase 4 with the owner's yes;
  - a failed health gate stops; never force it.
  - Production data is read-only.
- **Release order:**
  - The `production` track is untouched until Phase 5.
  - Never upload a debug build.
  - Never re-use a version code.
- **Don't wait silently.** When a step is blocked, write it on the board (`to: Owner`) and stop.

---

## Phase 1: Finish the open work (on `claude/mobile-audit-v3.60`)

Claude's v3.60 review fixes are **uncommitted** on branch `claude/mobile-audit-v3.60`, about 115 files, in the worktree `…\.claude\worktrees\mobile-app-audit-optimize-01d5c8\coroute_app`. All of them are listed, with reasons, in `docs/quality/AUDIT_v3.60_REVIEW.md` section C (parts 1–3).
- Do not reset the branch.
- Do not redo work that is already done.
- If you disagree with something, ask `to: Claude` on the board.

1. **Review Claude's work.** Read section C and the 13 tests in `test/review_v360_*_test.dart`, which must all pass. Then run the checks:
   ```
   flutter pub get
   dart analyze lib test                    # No issues found!
   flutter test -j 4 --no-pub               # Claude's run: 3783 passed, 17 failed (below)
   dart run tool/play_policy_scan.dart      # 0 hits
   cd gateway && npm ci && npm test         # only the known date test business_summary_356 may fail
   git checkout -- linux/flutter macos/Flutter/GeneratedPluginRegistrant.swift windows/flutter
   ```
   The last command restores files the test run regenerates.
2. **Golden tests on a fresh clone:** 16 of the 17 failures are `design_shots_test.dart`. The root `.gitignore` ignores `*.png`.
   - Add `!docs/design/app_shots/**`, and do not un-ignore any other PNG folder.
   - Re-run that test; it must pass.
3. **SOS timing flake** (1 of the 17): `safety_fast_sos_path_test.dart`, "the SOS is sent in the same call, before any await". The limit is under 5 ms; Claude's run measured 8 ms under `-j 4`.
   - Run it alone 10 times and with `-j 4` 3 times. Write down the numbers.
   - **Never raise the limit and never change the SOS path** without the owner's OK.
   - If it fails alone, stop the release and report it `to: Owner` and `to: Claude`.
   - If it fails only under load, propose a fix on the board and run it alone as the release gate.
4. **Share Kit invite emails:** `gateway/src/share_kit_emails.js` must refuse to send when a required variable is empty. The 3 sample emails must show every variable (never "invited you to a CoRoute group ride to on ."). Run the share kit gateway tests.
5. **Capital-letter overlines in the cockpit** ("NEARBY FUEL STATIONS", "INVITE CODE"…):
   - Ask `to: Claude` whether they stay in capitals or become sentence case, then make them consistent.
   - If there is no answer before Phase 2, leave them as they are and note it.
6. **Club type icons:** these need a new gateway field.
   - Ask `to: Owner`: "Add a club type (touring, commute, track, adventure, women riders, other)?"
   - **Not in this release** unless the owner says yes before Phase 2. Otherwise it goes in the next round.
7. **Every change you make** needs:
   - a widget test at 320 and 390 dp wide, text ×1.0 and ×2.0, light and dark, with `tester.takeException()` null;
   - stable `Key`s;
   - a `// v3.61 …` comment saying why.

**Gate 1:** analyze is clean, the policy scan is 0, and the full `flutter test` has 0 failures. The only exception is the SOS timing test under `-j 4`, and only if step 3 shows it passes alone 10 out of 10. Write the real numbers in the Log.

## Phase 2: Device QA before anyone else gets it

Build a debug APK from the branch and install it on a real phone. Use the `medium_phone_2` emulator for the small-screen and test-location rows.
- Screenshots go to `docs/quality/device_qa_v3.61/`, which is git-ignored.
- Record pass or fail for each line, with the screenshot name.

| # | Check | Expected |
| --- | --- | --- |
| 1 | Share a trip → pick a photo | "Adjust photo" opens at once; drag, pinch, zoom slider and Reset work; the shared image matches the preview |
| 2 | Community you manage → Community picture → Choose | "Adjust picture", rounded-square frame; saved picture matches |
| 3 | Permissions screen, location denied first | "n of m ready" bar, missing items first; "Allow" / "Turn on" / "Fix it" each open the right system screen; background-location text in full **before** the system prompt; the bar fills without refreshing |
| 4 | New ride → Ride together → Start right away, no name | Starts as "Ride, 2 Dec"; with "Plan for later" and no name, the error scrolls into view |
| 5 | Planner with only a start point | Zoomed to the start, not all of India |
| 6 | End a ride | One prompt only (rating, road-data question or store review), never two in a row |
| 7 | Home, far from every ride (emulator location) | "far from you"; at text ×1.3 no sun under the text |
| 8 | Back on Home | "Press back again to exit"; a second Back within 2 s leaves the app; during a ride Back sends the app to the background |
| 9 | Community carousel at ×1.0 / ×1.3 / ×2.0, light and dark | "Join with code" in full |
| 10 | Settings at ×1.3 | "App lock" title; language name in full |
| 11 | Group ride cockpit at 320–360 dp, ×1.3 | Right column, chat button and Fuel chip never overlap; the round button stays below the top cards |
| 12 | Cockpit pills | Sentence case; no "Watch linked" without a watch; "GPS weak" / "No GPS" |
| 13 | TalkBack on: bottom bar, Ride key, profile picture, Home Emergency, quick actions, Explore cards | Double-tap activates each one. SOS still says "press and hold" and needs a hold |
| 14 | Dark mode and airplane mode over the rows above | No hard-coded light colours; the offline text reads "Keep using CoRoute: …" |
| 15 | Two phones (test accounts): create a ride, join with the code, both on the map, group talk, end the ride | Same as 3.60 |
| 16 | SOS hold-to-send **and cancel before sending**; crash countdown **appears and is cancelled** (test contacts only) | Behaviour equal to 3.60; nothing reaches a real contact |

**Gate 2:** every line passes. If one fails, fix it (back to Phase 1 and its tests) or write it `to: Owner` and stop.

## Phase 3: Build and release to the first testers

1. **Release branch and version:** `git switch -c release/v3.61.0` from the finished branch. Then update:
   - `pubspec.yaml` to `3.61.0+10052`;
   - the `CLAUDE.md` round table (row r48, one line);
   - `gateway/deploy/VM_OPERATIONS_LOG.md` (a release entry, same layout as 3.60.0).
2. **Release notes:** write `docs/handbook/users/release_notes_v3.61_users.md` in plain words, with no prices. Also write a ≤500-character Play text, for example: "Adjust your trip photo and club picture before sharing. Clearer permissions screen. Start a ride without typing a name. Fewer pop-ups after a ride. Easier to read on small phones and with large text. Better TalkBack support."
3. **Commit:** first ask the owner on the board **which git identity and token to use**, and wait for the answer. Then:
   - commit with message `chore(release): v3.61.0+10052 …`;
   - show `git --no-optional-locks status` in the Log, to prove nothing private is staged;
   - push only the way the owner's usual flow does.
4. **Checks again on the release branch:** run the Phase 1 commands, plus `cd android && ./gradlew :app:compileDebugKotlin --no-daemon`. Everything must be green.
5. **Signed build:** use the existing production signing and never print it. Build exactly like 3.60.0:
   - `flutter build appbundle --release`;
   - split APKs `arm64`, `arm32`, `x86_64`, plus `universal`;
   - `mapping.txt` and `native-debug-symbols.zip`.

   Put them in `release/v3.61.0/` with `SHA256SUMS.txt`. Then:
   - check that `missing_rules.txt` is absent;
   - verify the upload certificate with `keytool -printcert -jarfile` on the AAB and the arm64 APK. It must match the 3.60.0 certificate (`SHA256: EC:87:7C:44:…`).
6. **Publish to the testing tracks only:**
   ```
   python scripts/publish_play_console.py --aab coroute_app/release/v3.61.0/coroute-v3.61.0.aab \
     --mapping coroute_app/release/v3.61.0/mapping.txt --version-name 3.61.0 \
     --release-notes "<Play text from step 2>" --tracks internal alpha Groups
   python scripts/check_tracks.py
   ```
   `check_tracks.py` must show `3.61.0 (10052)` `completed` on `internal`, `alpha` and `Groups`, and `production` unchanged at its current version.
7. **Testers without Play access:** the owner may hand them `coroute-v3.61.0-arm64.apk` (or `universal`). Do not publish it on the website `/download`: that needs a gateway deploy (Phase 4).
8. **Tell the testers what to test.** Put a short tester checklist in the Log; the owner forwards it. It covers:
   - Phase 2 rows 1–13 in plain words;
   - "use the app normally for 2 days";
   - "report anything odd with Settings → Send feedback, or to the owner".

**Gate 3:** the board shows `P62: on testers (internal/alpha/Groups), waiting for approval`. Then:
- set `STATUS: WAITING_FOR_OWNER`;
- set `NEXT: Owner: testers' approval of 3.61.0 (10052), then "go production" on this board`;
- stop.

## Phase 4: Gateway (only if the owner says yes on the board)

The app works with gateway `3.59.0`: the new switch `advisoryAlertToggles` simply stays absent, which means off. The gateway in the branch has 2 changes:
- the `advisoryAlertToggles` catalog entry;
- the Share Kit email check from Phase 1.4.

Deploy them only if the owner writes "deploy gateway 3.61" on the board. Then:
1. Bump `gateway/package.json` to `3.61.0`.
2. Run `release.sh --dry-run`, then `release.sh` (vm4 → vm2 → Pi web → vm1).
3. Check `/healthz` on every node.
4. Old apps 3.59 and 3.60 must still connect and ride.

The W1 homepage stays held; it is a separate owner decision.

## Phase 5: Production, only after the testers approve

**Start only when the owner writes on the board:** "testers approved 3.61.0 (10052), go production".

Then check first:
1. **Play Console health for 10052:**
   - pre-launch report: no crash and no accessibility error that blocks a screen;
   - Android vitals: crash rate and ANR rate no worse than 3.60.0 (10051).

   If either is worse, stop and report `to: Owner`.
2. **Open tester reports:** none tagged as blocking. A blocking report means fix → `3.61.1+10053` → back to Phase 3.
3. **Data safety and permissions:** compare with `docs/PLAYSTORE_PERMISSIONS.md`. 3.61 adds no new permission or data type. If the manifest diff shows one, stop and ask the owner.

**Staged rollout.** `scripts/publish_play_console.py` today always uploads and sets `status: completed` (100 %). Add 2 options, with a dry run first:
- `--promote-version-code 10052`: no upload; assign the existing version code to the track;
- `--rollout 0.2`: sets `status: inProgress` and `userFraction: 0.2`.

Then:
```
python scripts/publish_play_console.py --promote-version-code 10052 --version-name 3.61.0 \
  --release-notes "<Play text>" --tracks production --rollout 0.2
python scripts/check_tracks.py      # production: 3.61.0 (10052) inProgress, userFraction 0.2
```
The owner may prefer to press "Promote release → Production, 20 %" in Play Console instead. Either way is fine; write which one was used.

**Raising the rollout:**
- 20 % → 50 % → 100 %, each step after at least 24 h with vitals no worse than 3.60.0;
- each step needs a one-line owner OK on the board;
- `--rollout 1.0` sets `status: completed`.

**If something goes wrong** in production (a crash spike or a safety bug):
- halt the rollout at once (`status: halted`, or "Halt rollout" in the Console);
- report `to: Owner`;
- Play cannot go back to an older version code, so the fix ships as `3.61.1+10053` through Phases 1–3 again.

## Hand-back (after each phase)

On `AGENT_BOARD.md`:
1. **Log entry:**
   - what you built;
   - test numbers: analyze, the full `flutter test` pass / fail, the SOS timing runs, policy scan, gateway tests;
   - the device QA table with screenshot names;
   - the commit hash;
   - the artefacts with sizes and SHA256;
   - the certificate check;
   - the Play edit ID and the `check_tracks.py` output;
   - the tester checklist;
   - anything skipped, and why.
2. **Item `P62` state:**
   - `on testers, waiting for approval`, then
   - `production 20 %` → `50 %` → `100 %`, or `halted`.
3. **STATUS / NEXT:**
   - after Phase 3: `WAITING_FOR_OWNER`;
   - after the full rollout: `READY_FOR_REVIEW`, with `NEXT: Claude: review P62 release`.
4. A matching release entry in `gateway/deploy/VM_OPERATIONS_LOG.md`.

## Don'ts

- Don't touch `production` before the owner's "go production".
- Don't turn on any admin switch.
- Don't deploy the gateway or the website without the owner's yes.
- Don't print, commit or paste secrets or testers' personal data.
- Don't loosen the SOS timing test or any safety behaviour.
- Don't build the canvas redesigns: trip creation page, invite screen, club page, share card layouts, first-run permissions, Home and Profile.
