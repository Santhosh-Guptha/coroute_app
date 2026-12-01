# Agent prompt: Phase 1 Talk, build 2: three-way voice (one talk button, best path chosen automatically)

**Owner request:** 30 Nov 2026 (plan doc "CoRoute: Plan to Make It Outstanding", section 1 Talk). **Roles:** Claude (architect) wrote this and reviews; Antigravity builds.
**Order:** WORK QUEUE item 3 on `AGENT_BOARD.md`, after the Share Kit.
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `docs/features_355/voice_clarity.md`, `docs/features_355/offline_long_range_link.md`, `docs/NEXT_AGENT_PROMPT_voice_commands.md` (build 1, gesture priority).

---

## 1. Goal

One talk button. The rider never picks a network. The app sends voice on the best path it has, switches by itself when that path drops, and tells the rider with a short tone and a tiny chip, never a dialog:

| Path | When | Quality |
| --- | --- | --- |
| **Close** (phone to phone) | Riders within a few hundred metres, Wi-Fi/Bluetooth link up | Live, best quality, no mobile data |
| **Data** (gateway) | Mobile data works | Live (today's intercom) |
| **Mesh** (voice messages) | No signal and no direct link | Short clips passed rider to rider (today's mesh voice) |

## 2. What already exists (build on it, never duplicate)

| Area | Code | Today |
| --- | --- | --- |
| Live intercom | `lib/data/services/intercom_service.dart` | PTT / VOX, PCM16 or Opus, 40 ms frames, lead channel, 1:1 talk, data saver (8 kHz) |
| Separate voice socket | `lib/data/services/voice/voice_link.dart`, `gateway/src/voice_relay.js`, `voice_node.js` | `/voice` socket with ticket; falls back to `/ws` |
| Weak signal | `lib/data/services/intercom_network_resilience.dart` | Jitter buffer, FEC, loss concealment, memo bursts, canned signals |
| Mesh voice | `lib/domain/mesh/mesh_voice.dart`, `lib/data/services/offline_link/mesh_voice_link.dart`, `MeshBleChannel.kt`, `LongRangeBle.kt` | Clips over BLE mesh (ADPCM 8 kHz), one floor at a time, Lead priority |
| Floor rules | `voice_relay.js`, `mesh_voice.dart` | One speaker, Lead/sweep priority, fair share |

## 3. What to build

### 3.1 Path picker (pure Dart, `lib/domain/voice/voice_path_picker.dart`)
- Inputs: direct link state and its peers, `/voice` and `/ws` state, offline link state, measured loss and round trip, data saver setting.
- Output per talk: `close`, `data` or `mesh`, plus the codec plan. Order: close (if every rider who should hear is reachable directly, or the rest also get it over data), then data, then mesh.
- **Both at once when needed:** if some listeners are close and others are not, send close to the near ones and data to the rest. The gateway must not play the same talk twice to a rider: the talk carries one `talkId`; receivers drop a second copy of the same `talkId` (whichever path arrives first plays).
- Hysteresis: switch away from a path after 2 s bad, back after 10 s good. Never switch in the middle of a word if avoidable (switch at frame boundaries; a lost 100 ms is fine).
- Fully unit-tested with a simulated timeline.

### 3.2 Close path: phone to phone (new)
- Google **Nearby Connections** (Play services, free, works offline; strategy `P2P_CLUSTER`), Android only. iOS later.
- Only riders of the **same ride** connect: the advertised name is a short hash of the ride key (from the offline link key in secure storage), never a name or phone number. Every frame is encrypted with the existing mesh ride key (`lib/domain/mesh/crypto`).
- Opus frames as on `/voice`; the receiver uses the same jitter buffer and player.
- Battery: advertise/discover only while a ride is active and the intercom is on; stop scanning when the phone is below 15 % battery (data and mesh still work).
- New `android/.../DirectVoiceChannel.kt` (`coroute/direct_voice`). Permissions: reuse "Nearby devices"; never ask for location for this. If the phone has no Play services, the close path is simply never offered.
- Measure in device QA: range in metres on a highway, connect time, battery per hour.

### 3.3 Switching feel
- Tone: one short soft tone when voice moves to mesh ("voice messages now"), a different one when live voice is back. No tone for close ↔ data (the rider can't tell the difference anyway).
- Chip in the intercom bar: `Close` / `Data` / `Msgs` (one word, 13 px, teal; amber only for `Msgs`). Never red.
- During a talk on mesh, the talk button shows a clip timer (clips are short, max as today's `MeshVoicePolicy.clipMaxMs`).

### 3.4 Data saver (rider facing)
- Settings › Intercom: "Data used this ride: 14 MB · about 9 MB per hour" (count bytes sent and received by `/voice`, `/ws` voice frames; close and mesh count as 0).
- Low-data mode switch (existing data saver): also turns VOX silence into zero bytes (no keep-alive audio) and prefers Opus at the lowest bitrate the group supports.
- Weak signal fallback: when loss stays above 40 % for 5 s on data and there is no close link, send the talk as one clip over `/ws` (existing memo burst) and play it as a voice message on receivers. Back to live when loss is under 15 % for 10 s.

## 4. Safety rules (must)
- SOS, crash, Calm Alerts, positions and emergency texts never depend on the voice path. They keep their own paths (SMS, push, `/ws`, mesh). Voice is always lowest priority (as `voice_relay.js` does today) on every path, including close and mesh.
- An SOS or Calm Alert cuts in over voice on every path.
- Only members of the ride can hear (ride key on close and mesh, membership on data).
- Gesture priority from build 1 stays: Calm buttons, then intercom, then voice commands.

## 5. Admin switches (`gateway/src/feature_flags.js`, `defaultOn: false`, server-enforced where the server is involved, app reads them)
- `threeWayVoice` (path picker; off = today: `/voice` then `/ws`, mesh only through the offline link as now).
- `directVoice` (close path; off = never advertise or connect).
- `voiceDataMeter` (data used line and weak-signal clip fallback).
All off = exactly today's intercom.

## 6. Tests
- Dart: path picker table tests (every combination, hysteresis, split close+data, duplicate `talkId` dropped once); tone/chip only on the right transitions; data meter counting; encryption of close frames; no scanning below 15 % battery; switches off = old behaviour.
- Gateway: `talkId` passes through `voice_relay.js` unchanged; a receiver-side duplicate is never relayed twice by the server; switches.
- Run: `flutter analyze`, `flutter test`, `dart tool/play_policy_scan.dart` (0), gateway `npm test`.

## 7. Design
- No new screens. The chip and the data line follow the compact rules (one word, at the bottom bar, never over the turn banner). Match the intercom bar style already in the app and the Voice Commands canvas (`docs/design/voice_commands/`).

## 8. Hand back
On `AGENT_BOARD.md`: Log entry with files, tests, the device QA list (range, connect time, battery per hour, switching while riding apart and back together), item 3 set to `built, review pending`, then go on to item 4.

## 9. Don'ts
- No paid services, no Twilio/WhatsApp, no new servers.
- Never send location or names in the Nearby advertisement.
- Don't weaken SOS, crash detection, emergency texts, Medical ID, ride lock or the lock-screen cockpit.
- No commits or deploys unless the owner asks.
