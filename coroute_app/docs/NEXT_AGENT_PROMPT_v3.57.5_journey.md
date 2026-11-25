# CoRoute 3.57.5: Ride Journey redesign + report data fixes (on top of 3.57.3 and 3.57.4, not yet released)

Paste everything inside the block below into the release agent.

```markdown
Release 3.57.5 (app build 10042, gateway 3.57.5). It INCLUDES the unreleased 3.57.3 field fixes
(docs/NEXT_AGENT_PROMPT_v3.57.3_field_fixes.md) and 3.57.4 safety audit (docs/NEXT_AGENT_PROMPT_v3.57.4_safety_audit.md):
follow those prompts too (their tests, Kotlin work and device protocols). Cloud work synced as round r41 (md5-verified).
Same rules: no secrets/IPs/e-mails/phone numbers in chat or commits; production read-only; release only via
gateway/deploy/release.sh vm2 -> vm1 -> vm3; never weaken SOS/crash/emergency/ride lock.

Cloud checks for r41: `dart analyze lib test` no issues; pure tests journey_v365 (28), journey_data_v365 (3),
replay_board_3575 (8), ride_card_363 (6) pass; Play scan 0; gateway full suite 1836 / 1836. NOT run: widget tests.

## What is new (approved design: canvas "CoRoute Ride Journey")
- Ride report Summary tab (rider view; admin view unchanged): dark journey hero map with the route coloured by time of day
  (night blue -> sunrise amber -> day gold, sunrise/sunset computed from the route's position), kicker (NIGHT RIDE · N RIDERS),
  big stats, riding vs stopped bar, Highlights from real data only, Badges earned (stored on the phone; next-goal progress),
  Rode with -> Crew screen, Safety recap -> Story filtered to Safety, actions (Relive, Share story, Route and stops,
  Split expenses, Rate the ride); existing report parts under "Ride details".
- Crew screen (honours, tracking-gap notes), Story screen (chapters by time of day, filters), Route and stops screen
  (numbered, clustering markers + stop list), 9:16 Journey share card (1080x1920 PNG; start place hidden, initials only).
- Replay rewritten: night map, glowing trails, phase chip, event banners, x60/x300/x900, scrubber with stop marks and
  speed strip, LIVE LEADERBOARD BY SPEED (rows slide on overtakes, leader gold, up/down arrows).
- Data fixes from the Srisailam ride:
  - "everyone waiting" in replay: states now come from the recorded route (riding/stopped/no signal/left/finished).
  - "0 of 5 reached the destination": live radius 600 m (DEST_REACH_RADIUS_M); report also counts routes within 1.5 km
    (REPORT_DEST_RADIUS_M) or ending within 3 km (REPORT_DEST_END_M); old rides rebuild when the report is opened.
  - "5 SOS": report carries per-alert details (first name, type, raised, how closed) -> "5 SOS alerts: 4 false alarms, 1 resolved".
  - implausible speeds: rider flagged "route partly not recorded" (big gaps or > 85 km/h avg over > 50 km).

## Tests to run
flutter analyze; flutter test (all), especially: test/post_ride_ui_test.dart, test/share_card_quick_reply_test.dart,
test/privacy_rescue_card_realworld_364_test.dart, test/ui_audit_batch5_test.dart, test/replay_widgets_3575_test.dart,
plus everything listed in the 3.57.3 / 3.57.4 prompts. cd gateway && npm test; node deploy/gen_caddy_routes.js --check.

## Device QA (the Srisailam ride is the reference)
Open the report again (it rebuilds): arrived count > 0, SOS recap line shows, satya flagged "route partly not recorded".
Summary: route line blue -> amber -> gold, NIGHT RIDE kicker, "Rode into sunrise", badges "new" only first time.
Replay: no rider stuck on "waiting", leaderboard slides on overtakes, chip Night -> Sunrise around 06:15, Kadthal banner,
dark map in light theme, smooth at x900. Route and stops: clusters split on zoom, rows move the map. Share -> Journey:
1080x1920 PNG, no start place. Light theme: Ride details readable; TalkBack reads stats and badges. Admin report unchanged.
Send the owner screenshots of Summary, Crew, Story, Route and stops, Replay (playing) and the share card.
```
