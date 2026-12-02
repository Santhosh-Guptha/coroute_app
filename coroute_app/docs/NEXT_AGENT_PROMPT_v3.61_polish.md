# NEXT_AGENT_PROMPT v3.61: every-screen polish (owner, 2 Dec 2026)

**From:** Claude (architect / reviewer). **To:** Antigravity (developer). **Board item:** `P61` in `AGENT_BOARD.md`.

**Owner's words (2 Dec 2026):**
- "reduce the texts, make it very comfortable for users to see and understand easily";
- "enhance the trip creation and invitation and users and different types of trips and communities and clubs and their icon and sharing trip having the image upload so give options to adjust the image and enhance the permissions screen also with latest user experience";
- "enhancing the whole application in each and every place and every screen".

**Read first:** `docs/quality/AUDIT_v3.60_REVIEW.md` (sections B, D and G, and the P-table in A). That review built part of this already, on branch `claude/mobile-audit-v3.60` (uncommitted). Rebase on that work; do not redo it.

## 0. Rules for this round

1. **Safety is never weakened.** SOS, crash detection, emergency texts, Medical ID, ride lock and the lock-screen cockpit stay exactly as they are, in both wording and behaviour.
2. **Never shorten or hide** consent texts, Play prominent disclosures, or safety prompts. This covers the background location reason in `permissions_service.dart`, `emergencyTextsDisclosure`, and anything a rider must read before acting. `DsMoreText` ("Learn more") is for explanations only (see its doc comment).
3. **Design first:** every item marked **[canvas]** needs an owner-approved Design canvas (`.dc.html`) before you build it. Claude draws the canvas when the owner asks. Items without the mark are bounded fixes you can build now.
4. **Play policy:** no prices, coupons or buying words. `dart tool/play_policy_scan.dart` must print 0 hits.
5. **Each change needs proof:**
   - a widget test at 320 and 390 dp wide, text ×1.0 and ×2.0, light and dark, with `tester.takeException()` null;
   - stable `Key`s;
   - a version comment (`// v3.61 ...`) that says why.
6. **Writing style:** sentence case for labels ("End ride", not "End Ride"); one short line first, details behind "Learn more"; plain words.

## 1. Already done by Claude on `claude/mobile-audit-v3.60` (review, then keep)

| Area | What | Tests |
| --- | --- | --- |
| Fewer words | About 20 long texts shortened. New `DsMoreText` (`core/ui/more_text.dart`). Road safety consent, private places and "Bends and speed limits" fold their details behind "Learn more" | `review_v360_more_text_test.dart`, `round9_settings_live_test.dart` |
| Advisory switches | Rider switches for rough road, twisty road, bends, long ride / night nudges and lower music, behind admin switch `advisoryAlertToggles` (default OFF; the gateway catalog needs a deploy) | `review_v360_advisory_alerts_test.dart` |
| Cockpit | Orbit button no longer covers the top cards (P1). "WATCH LINKED" only shows for a real watch. GPS pill says "GPS weak" / "No GPS" instead of "Unavailable" | `review_v360_cockpit_text_test.dart`, `biometric_safety_bridge_test.dart`, `ride_facts_test.dart` |
| Share trip photo | "Adjust photo" sheet: drag, pinch, zoom slider, Reset. Opens right after picking a photo. `PhotoFraming` in `TripCardConfig`; the photo file is never changed | `review_v360_trip_photo_adjust_test.dart` |
| Club picture | Goes through "Adjust picture" with a rounded-square mask (it used to cut the centre square with no choice) | `review_v360_club_picture_test.dart` |
| Permissions | "3 of 5 ready" bar, missing items first, short labels ("Allow", "Turn on", "Needed", "Allow all needed (n)"). Disclosures untouched | `review_v360_permissions_screen_test.dart` |
| Trip creation | "Start right away" needs no name (defaults to "Ride, 2 Dec"). The name error scrolls into view. Ride hub reads "Ride alone or with friends, now or later" | `review_v360_trip_create_test.dart` |
| Labels | "Fix it", "End ride", "Leave ride" | `pre_ride_checklist_test.dart`, `minimized_cockpit_sheet_test.dart` |

## 2. Build now (bounded, no canvas needed)

> **Update, 2 Dec 2026 (later): Claude built items 1–5, 7–10 and 13–14 on the same branch** (see `docs/quality/AUDIT_v3.60_REVIEW.md` section C, "Part 3"). For Antigravity: review them, then do item 6 only if the owner adds a club type on the gateway, item 11 (check the email samples) and item 12 (device QA). The list below is kept for reference.

### Cockpit
1. **Fuel chip and chat button overlap** at 320 dp (P2, AUDIT D-2). Use the same approach as the orbit fix: measure, then clamp. Add a test at 320×640 and 360×740 at ×1.3.
2. **Remaining shouting labels:** sentence case across the cockpit (e.g. "LAST SEEN FIX" → "Last seen 2 min ago"). Keep `Semantics` labels in step with the visible text.

### Home
3. **"Rides near you":**
   - beyond 300 km, show "Far from you" instead of the distance;
   - the sun graphic must not overlap the text at ×1.3 (move it behind the text or drop it when text scale is above 1.15).
4. **Back on Home:** "Press back again to exit" (2 s window, snackbar).

### Community
5. **"Join with code" clipped in the carousel** (light and dark): give the card a minimum width or wrap the label.
6. **Club type icons:** clubs without a picture show their first letter. Add a type icon next to the letter (e.g. touring / commute / track / adventure / women riders), but only if the gateway already sends a type. Do not add a new field without the owner's OK (it is a new contract).

### Settings
7. **At text ×1.3:** the Language value ("System lang…") and the app lock title are cut short. Let the value wrap under the title instead of truncating.

### Trip creation and invitations
8. **Planner map:** open zoomed to the start point (or the rider's location), not to all of India.
9. **One prompt per ride end:** the road-data question and the rating stack. Show the rating; ask the road-data question on the next ride end, and only if it is still unanswered.
10. **Ride kinds (together / meet-up / destination / commute / long):**
    - each chip gets an icon;
    - one line under the selected chip says who it is for (e.g. "Everyone meets first, then rides together");
    - no other text change.
11. **Invites:** the share sheet's invite message is two short lines (what, when) plus the link. Check `share_kit_emails.js` samples still render every variable (board F3).

### Permissions
12. Device QA on a real phone:
    - each "Allow" opens the right system screen;
    - the background location row shows its full disclosure before the system prompt;
    - the bar fills as items turn green without a manual refresh.

### Everywhere
13. **Text sweep:** find every user-facing string over 120 characters (a line-based scan of `lib/presentation`). For each one, either shorten it or fold the detail behind `DsMoreText`, except the protected texts in rule 2. List every change in your Log entry.
14. **Tap targets and accessibility:**
    - every icon-only button is at least 48 dp and has a tooltip;
    - mark the avatar and the bottom-nav items clickable for TalkBack (P3 #11).

## 3. Needs a design canvas first **[canvas]**

| # | Screen | Idea |
| --- | --- | --- |
| C1 | Trip creation | One-page flow: kind → where → when → who, with a live summary card at the bottom. Fewer steps for "Ride alone, right now" (one tap from Home) |
| C2 | Invitations | Invite screen with recent riders, crews and clubs as one list (avatars, one tap to add), plus code / link / QR |
| C3 | Community and club pages | Header with cover photo (adjustable like the trip card), type icon, member count, next ride; tabs reduced to Rides / Members / Chat |
| C4 | Share trip card | More layouts (map-only, stats strip), photo filters (none / warm / mono), and placing the title over the photo |
| C5 | Permissions (first run) | One permission per page with a picture, then the list as now for later visits |
| C6 | Home | "Next steps" and hero merged into one card stack; fewer cards above the fold |
| C7 | Profile | Rider card with bike, score and badges in one view; edit in place |

## 4. Not for this round

- New server contracts (club type field, cover photos on the gateway) without the owner's OK.
- Anything that changes SOS, crash detection or emergency texts.
- Payment wording in the Play app.

## 5. When you finish

1. `dart analyze lib test` → "No issues found!".
2. Run the full `flutter test` and report the real pass / fail numbers. The baseline on the review branch was 3739 passed, 23 failed: 16 golden PNGs ignored by git, 6 gated cockpit renders now fixed, and 1 timing flake.
3. `dart tool/play_policy_scan.dart` → 0 hits.
4. Restore the generated plugin registrant files (`git checkout -- linux/flutter macos/Flutter/GeneratedPluginRegistrant.swift windows/flutter`).
5. Board: set item `P61` to `built, review pending`, add a Log entry with screenshots at 320 / 390, ×1.0 / ×2.0, light / dark, then set `STATUS: READY_FOR_REVIEW`.
