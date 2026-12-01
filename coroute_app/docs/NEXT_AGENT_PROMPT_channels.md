# Agent prompt: Phase 1 Talk, build 3: Friends channel + opt-in Nearby riders channel

**Owner request:** 30 Nov 2026 (plan doc section 1 Talk; owner said yes to the opt-in Nearby channel). **Roles:** Claude (architect) wrote this and reviews; Antigravity builds.
**Order:** WORK QUEUE item 4 on `AGENT_BOARD.md`, after three-way voice (item 3).
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `docs/features_355/usernames_friends_profiles.md`, `docs/NEXT_AGENT_PROMPT_three_way_voice.md`.

---

## 1. Goal

Three channels on the one talk button:

| Channel | Who hears | Default |
| --- | --- | --- |
| **Ride** | The ride group (today) | On during a group ride |
| **Friends** | Accepted friends who are riding now and have Friends on, any ride or solo | Off; rider turns it on |
| **Nearby** | Other CoRoute riders within about 2 km who also turned Nearby on | Off; opt-in per ride, adults only |

## 2. What already exists (build on it)

- Friends graph, blocks, invite codes: `gateway/src/friends.js`, `social_routes.js`, `lib/data/services/friends_service.dart`.
- Rider reports: `user_reports` collection (`social_routes.js`).
- Voice relay with channels `ALL` / `LEAD_ONLY`: `gateway/src/voice_relay.js` (header `channel`), `intercom_service.dart` (`IntercomChannel`).
- Path picker from item 3 (close / data / mesh).

## 3. Friends channel
- A rider turns Friends on (Settings › Intercom, or voice "Friends on" while stopped). The server keeps a **friends room per rider**: listeners = accepted friends who are online, riding (moving in the last 10 min or in a ride) and have Friends on. Blocked either way = never.
- Talk: push to talk only (no VOX), max 30 s per talk, data path only (no close or mesh: friends are rarely near; if they are in the same ride they use Ride).
- In a group ride, Ride always wins: a Friends talk is played only when the Ride channel is quiet, and never over Lead talk, turn prompts or any safety sound.
- One line on the receiver: "Ravi (friend)". No location is ever sent with a Friends talk.
- New header `channel: 'FRIENDS'` in `voice_relay.js`; the relay checks the friend edge (ACCEPTED, no block) at talk start, not per frame.

## 4. Nearby riders channel (safety first)
- **Off by default. Opt-in per ride** (the switch turns off at ride end). Turning it on asks once for an adult confirmation ("I'm 18 or older"), stored on the profile; without it the switch stays off. Accounts younger than 7 days can't use it.
- **Matching on the server only:** the gateway groups opted-in riders by a coarse grid (about 2 km cells plus neighbours) using the positions it already has. Clients never receive another rider's position, only first name, bike type if public, and a rounded distance ("under 1 km", "about 2 km"). Never the exact place, route, ride name, group or phone.
- Push to talk only, max 20 s, plus quick cards: "Need help?", "Fuel nearby?", "Road ahead OK?", "Thanks". No free text, no photos, no voice notes stored.
- **Block and report in one tap** on the speaker line (after the talk, when stopped: a stopped-only sheet). Block hides both riders from each other in Nearby forever (and uses the existing block). Report writes to `user_reports` with the last 20 s audio **not** stored (only the report).
- Rate limits: 1 talk per 30 s, 20 per hour, per rider. 3 reports from different riders in 24 h = Nearby off for that account until an admin looks (admin list in web admin).
- Never during SOS: when a rider is in SOS or Calm CHECKING, they are removed from Nearby until clear.

## 5. Channel picker (compact UI)
- In the intercom bar: three pills `Ride` / `Friends` / `Nearby`, 64 px tall, only the ones that are on. Changing channel: tap when stopped, voice ("Talk to friends", "Talk to ride", "Talk to nearby") while moving.
- The talk button shows the channel in one word. Receiver lines: one short line, bottom, never over the turn banner.
- Colours: teal for Ride, Visor blue for Friends, Ink with teal outline for Nearby. Never red. Claude will fix screens that don't match during review.

## 6. Admin switches (`gateway/src/feature_flags.js`, `defaultOn: false`, server-enforced)
- `friendsChannel`, `nearbyChannel`. Off = the channel is hidden and the relay refuses its header. All off = today's intercom.

## 7. Privacy and Play policy
- Data safety form: Nearby uses approximate location to match riders (server side only); add to `docs/` privacy notes for the owner.
- Personal data stays out of logs: log channel and counts, never names or positions.

## 8. Tests
- Gateway: friends room (accepted only, blocked never, shadow edges never), Nearby grid matching (only rounded distances leave the server, cell edges, 7-day and 18+ gates, rate limits, 3-report auto-off, SOS/CHECKING removal), relay refuses `FRIENDS`/`NEARBY` headers when switches are off, no positions in any Nearby message.
- Dart: channel picker rules (stopped tap, voice while moving), Ride wins over Friends, Nearby resets at ride end, block/report sheet only when stopped, switches off = old behaviour.
- Run: `flutter analyze`, `flutter test`, `dart tool/play_policy_scan.dart` (0), gateway `npm test`.

## 9. Hand back
`AGENT_BOARD.md`: Log entry with files, tests and device QA list (two phones in different rides as friends; two strangers within 2 km with Nearby on; block; report), item 4 set to `built, review pending`, then item 5.

## 10. Don'ts
- Never send a stranger's exact position, route, phone or full name.
- Never on for riders without the adult confirmation.
- Don't weaken SOS, crash detection, emergency texts, Medical ID, ride lock or the lock-screen cockpit.
- No commits or deploys unless the owner asks.
