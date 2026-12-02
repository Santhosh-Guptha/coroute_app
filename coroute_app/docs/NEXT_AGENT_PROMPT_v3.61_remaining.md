# NEXT_AGENT_PROMPT v3.61: remaining work after Claude's v3.60 review (2 Dec 2026)

> **Replaced by [`NEXT_AGENT_PROMPT_v3.61_release.md`](NEXT_AGENT_PROMPT_v3.61_release.md)**, which has this work plus the build and the release to testers and production. Kept for reference only.

**From:** Claude (reviewer). **To:** Antigravity (developer). **Board item:** `P62` in `AGENT_BOARD.md`.
**Owner's request:** finish everything that is still open from the v3.60 review, so the app is ready for a new test build.

## 0. Where the work is, and the rules

- **Claude's changes are uncommitted** in the worktree:
  - path: `C:\Users\santhosh\Documents\antigravity\wise-chandrasekhar\.claude\worktrees\mobile-app-audit-optimize-01d5c8\coroute_app`
  - branch: `claude/mobile-audit-v3.60` (from `dev/v3.60.0`)
  - about 115 changed files. All of them are listed, with reasons, in `docs/quality/AUDIT_v3.60_REVIEW.md` section C (parts 1–3).

  Work on top of that branch. Do not reset it, and do not redo what is already done.
- **CLAUDE.md rules apply in full:**
  - Safety is never weakened: SOS, crash detection, emergency texts, Medical ID, ride lock and the lock-screen cockpit.
  - No payment words in the Play app (`dart tool/play_policy_scan.dart` = 0 hits).
  - No commits, pushes or deploys unless the owner says so on the board. Ask whose git identity to use.
  - Production data is read-only.
  - No personal data in logs or reports.
- **Never shorten or hide** consent texts, Google Play prominent disclosures (the background-location reason in `permissions_service.dart`, `emergencyTextsDisclosure`) or safety prompts.
- **Every change needs:**
  - a widget test at 320 and 390 dp wide, text ×1.0 and ×2.0, light and dark, with `tester.takeException()` null;
  - stable `Key`s;
  - a `// v3.61 …` comment saying why.

## 1. Review Claude's work (first)

Read `docs/quality/AUDIT_v3.60_REVIEW.md` sections C, D, E and F. Then run:

```
flutter pub get
dart analyze lib test                      # expect: No issues found!
flutter test -j 4 --no-pub                 # Claude's run: 3783 passed, 17 failed (see 1.3)
dart run tool/play_policy_scan.dart        # expect: 0 hits
cd gateway && npm ci && node --test test/feature_flags_355.test.js   # expect: 8 passed
git checkout -- linux/flutter macos/Flutter/GeneratedPluginRegistrant.swift windows/flutter   # the test run regenerates these
```

1. Read every file in section C. Report anything you disagree with on the board (`to: Claude`). Do not silently rewrite it.
2. The new review tests are the `test/review_v360_*_test.dart` files: 13 of them. They must all pass. Several of them fail on the old code on purpose (the hero tap and the cockpit overlap).
3. **The 17 known failures:**
   - 16 are in `design_shots_test.dart`: the golden PNGs are ignored by git (see 2.1).
   - 1 is the timing check in `safety_fast_sos_path_test.dart`, "the SOS is sent in the same call, before any await". It expects under 5 ms; it took 8 ms with 4 test processes, and it passes when run alone.
     - Run it alone 10 times and with `-j 4` 3 times, and report the numbers.
     - **Do not raise the 5 ms limit and do not change the SOS path** without the owner's OK. If it is only load, propose (on the board) how to measure it without parallel noise.

## 2. Open items to build

### 2.1 Tests that fail on a fresh clone
The root `.gitignore` ignores `*.png`, so `docs/design/app_shots/**` goldens are missing on a clone. Add `!docs/design/app_shots/**` (and make sure no other PNG folder is un-ignored by accident). Then run `flutter test test/design_shots_test.dart`; it must pass on a clean clone. From now on, report the real pass / fail numbers in every Log entry.

### 2.2 Share Kit invite emails (board item F3 follow-up)
Check that `gateway/src/share_kit_emails.js` refuses to send when a required variable is empty, and that the 3 sample emails render every variable. A sentence like "invited you to a CoRoute group ride to on ." means a variable came out empty and must not happen. Run the share kit gateway tests and attach the regenerated samples.

### 2.3 Club type icons (only with the owner's OK)
Clubs without a picture show only their first letter. The owner asked for icons per club type. The gateway sends **no** club type today, so adding one is a new API field.
- Put an Open question `to: Owner` on the board: "Add a club type (touring, commute, track, adventure, women riders, other) to clubs?"
- Only after a yes:
  - gateway: an optional `type` field (validated list) on create / edit, returned in the club and community lists; tests;
  - app: a picker in create / edit, and a small type icon badge on `CommunityAvatar` and `CommunityCard`; tests.
- Without an answer, skip this item.

### 2.4 Cockpit: remaining capital-letter labels
Claude changed the status pills to sentence case. Section overlines such as "NEARBY FUEL STATIONS", "YOUR USABLE RANGE", "INVITE CODE" and "TRIP OWNER" were left in capitals as a typographic style. Make them consistent, one way or the other: ask Claude on the board which to use, and do not mix the two.

## 3. Device QA on a new build (the main job)

Build a debug or internal APK from the branch and install it on a real phone (or the `medium_phone_2` emulator where noted). Take screenshots into `docs/quality/device_qa_v3.61/` (git-ignored), and write the results in your Log entry: pass / fail per line, with a screenshot name.

| # | What to check | Expected |
| --- | --- | --- |
| 1 | Share a trip → pick a photo | "Adjust photo" opens at once; drag, pinch, zoom slider and Reset work; the shared image matches the preview |
| 2 | Community you manage → Community picture → Choose | "Adjust picture" with a rounded-square frame; the saved picture matches the frame |
| 3 | Permissions screen (deny location first) | "n of m ready" bar; missing items first; "Allow" / "Turn on" / "Fix it" each open the right system screen; the background-location text shows in full before the system prompt; the bar fills without a manual refresh |
| 4 | New ride → Ride together → Start right away, no name | Starts with a name like "Ride, 2 Dec"; with "Plan for later" and no name, the error scrolls into view |
| 5 | Planner with only a start point | The map zooms to the start, not to all of India |
| 6 | End a ride | Only one prompt (the rating, or the road-data question, or the store review), never two in a row |
| 7 | Home, location far from any ride (emulator test provider) | "far from you" instead of a huge distance; at text ×1.3 no sun under the text |
| 8 | Back on Home | First Back shows "Press back again to exit"; a second Back within 2 s leaves the app; during a ride Back still sends the app to the background |
| 9 | Community tab carousel, text ×1.0 / ×1.3 / ×2.0, light and dark | "Join with code" shows in full |
| 10 | Settings at text ×1.3 | "App lock" title; the language name in full under its title |
| 11 | Group ride cockpit on a small phone (320–360 dp wide, text ×1.3) | The right-hand column, the chat button and the Fuel chip never overlap; the round floating button stays below the top cards |
| 12 | Cockpit pills | Sentence case ("Mic on · tap to turn off", "Low fuel", "Last seen"…); no "WATCH LINKED" without a watch; the GPS pill says "GPS weak" / "No GPS" |
| 13 | **TalkBack on**: bottom navigation, the Ride key, the profile picture, the Home Emergency button, quick actions, the Explore cards | Double-tap activates each. SOS still says "press and hold" and needs a hold |
| 14 | Admin switch `advisoryAlertToggles` ON for the `internal` group only | Road safety shows the 5 rider switches; turning one off stops that heads-up; the "Safety is always on" sheet changes; with the switch OFF everything behaves as before |
| 15 | Dark mode and airplane mode quick pass over all of the above | No hard-coded light colours; the offline line reads "Keep using CoRoute: you see what was saved…" |

**Do not test on production:** SOS, crash detection and emergency texts. Those stay with the owner.

## 4. Not for this round

- Redesigns that need an owner-approved design canvas first (`docs/NEXT_AGENT_PROMPT_v3.61_polish.md` section 3):
  - one-page trip creation;
  - the invite screen;
  - club page;
  - more share card layouts and photo filters;
  - first-run permissions pages;
  - Home and Profile redesigns.

  Do not build them until Claude posts an approved canvas on the board.
- Deploying the gateway's new `advisoryAlertToggles` catalog entry: only through `release.sh`, and only when the owner says so.
- The owner's checks: the unexpected sign-out (`REFRESH_REUSE` in the gateway session audit, 2 Dec 18:47–18:56 IST), and deleting the test ride "QAsolo" on the owner's account.

## 5. When you finish

1. Run `dart analyze lib test`, the full `flutter test` (real numbers), and the policy scan. Restore the plugin registrant files.
2. **Board:**
   - set `P62` to `built, review pending`;
   - add a Log entry with what you built, the test numbers, the device QA table (section 3) with screenshot names, and anything skipped and why;
   - add `to: Claude` / `to: Owner` questions;
   - set `STATUS: READY_FOR_REVIEW` and `NEXT: Claude: review P62`.
3. No commit, push or deploy until the owner says so on the board, under the identity the owner names.
