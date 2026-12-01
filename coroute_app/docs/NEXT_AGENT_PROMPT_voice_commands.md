# Agent prompt: Phase 1, build 1: voice commands, spoken road reports, personal riding assistant

**Owner approved:** 30 Nov 2026 (design canvas "CoRoute Voice Commands", compact version).
**Roles:** Claude designed and will review; Antigravity builds.
**Start only after:** the Calm Alerts follow-ups in `docs/NEXT_AGENT_PROMPT_v3.58.2_calm_alerts.md` section 5 are done and logged on `AGENT_BOARD.md`.

**Read first:**
- `CLAUDE.md` and `AGENT_BOARD.md`.
- `docs/design/voice_commands/`: 12 `.dc.html` screens plus `canvas.json`, whose notes hold the rules. Online: https://claude.ai/artifact/P1CNE2tdvwLiH7exuZPvmK
- The plan doc "CoRoute: Plan to Make It Outstanding", sections "Hands-free", "Spoken road reports" and "Personal riding assistant".

Build the screens with the design kit and theme tokens (light and dark). Never hard-code the mockup hex colours.

---

## 1. Goal

While riding, the rider can do every ride action and riding setting by voice, without touching the phone:
- **Ride and group actions:** regroup, wait, intercom on or off.
- **Road reports:** "speed breaker ahead" reaches the riders behind just before they reach the spot.
- **Questions:** fuel range, weather, arrival time.
- **Own settings:** speed alert, volume, map mode.
- **Other apps:** open the route in Google Maps.

Commands work offline, for free, with no AI.

## 2. Rules (write a test for each)

1. **Listening starts only on a button or a wake phrase.**
   - Starts: one press of the headset or handlebar button, or the "Hey CoRoute" wake phrase if switched on.
   - The mic listens for at most 4 s.
   - No audio leaves the phone for commands.
2. **Calm Alerts buttons keep priority.** While a Calm Alerts card or the crash countdown is open, buttons keep their Calm meanings (click = I'm OK / He's OK, hold = Needs help / Keep). The voice listen gesture never overrides them.
3. **Recognition is offline, from a fixed command list (grammar).** English first; Hindi and Telugu phrases come next, for the same commands.
4. **Never guess.**
   - Low confidence or two possible intents → "Say again?" once.
   - Still unclear → "Sorry, didn't catch that", and nothing happens.
5. **Every action gets a spoken two-word reply** ("Pothole marked", "Volume up"). Answers are at most 2 sentences.
6. **Risky group actions need a spoken "yes" within 5 s.** These are: end the ride for everyone, change the group route, and any Lead-only action. Silence or anything else means nothing happens.
7. **Never by voice while moving** (above 8 km/h, the `RideTapGate` threshold):
   - switching off crash detection or SOS;
   - removing emergency contacts;
   - stopping location sharing in a group ride;
   - deleting anything;
   - turning the speed alert off.

   The reply is "Do this when stopped."
8. **Voice SOS.** "Help help help" or "CoRoute SOS" starts a 5 s spoken countdown: "Sending SOS in 5. Say cancel to stop."
   - "Cancel" or the Cancel button stops it.
   - Otherwise it becomes a full MANUAL SOS: red at once, never held (Calm Alerts rule 1).
   - **Fix the existing bug:** today `helmet_voice_service.dart` sends an SOS at once for "emergency", "help me", "need help" and similar. Remove those single generic phrases from the SOS intent; they are too easy to say in normal talk. Only "help help help" and "CoRoute SOS" remain, both with the countdown.
9. **Safety interrupts the assistant, never the other way round.** An SOS, a Calm Alert, the crash countdown or a missing-rider alert stops listening and stops any spoken answer at once.
10. **Speed alert by voice** stays between 20 and 150 km/h, in steps of 5.
11. **Calls** go only to emergency and favourite contacts, through the phone's own dialer. Replies are fixed short texts only; no dictation while riding.
12. **Compact UI (owner rule).** Every card shown while riding has a title of 4 words or fewer and at most one short line under it. It sits at the bottom, above the speed bar, and never covers the turn banner. Buttons are at least 64 px. The `RideTapGate` exception is the same as for Calm Alerts cards. No explanation text on riding screens.
13. **Admin switches** in `gateway/src/feature_flags.js`, all `defaultOn: false`, enforced on the server, and read by the app through `feature_flags_service.dart`:
    - `voiceCommands` (Riding), `wakePhrase` (Riding), `spokenReports` (Riding), `voiceNotes` (Group), `personalAssistant` (Riding).
    - Off means the feature is hidden and there is no listening.
    - Switching off never affects Calm Alerts buttons, SOS or crash detection.

## 3. Spoken road reports

| Rule | Detail |
| --- | --- |
| Types (fixed list) | `SPEED_BREAKER`, `POTHOLE`, `GRAVEL`, `OIL`, `WATER`, `ANIMAL`, `POLICE`, `ACCIDENT`, `ROAD_CLOSED`, `BROKEN_VEHICLE`. Add a server whitelist: `road_hazards.js` takes any `classification` string today. |
| Who can report | **Server change:** `ws.js` case `ROAD_HAZARD` today allows only the Lead / Road Captain. Allow every rider of the ride when `spokenReports` is on, with `source: 'VOICE'`. Limit: 1 report per rider per 20 s (refused with `RATE_LIMITED`, spoken "Too soon"). The Lead's reports keep today's behaviour. |
| Pin | At the rider's position projected about 40 m ahead along the heading (speech takes time), with heading for carriageway matching (already in the registry). |
| Delivery | Riders behind on the same carriageway hear it as they approach, at max(150 m, speed × 8 s) before the spot: "Speed breaker in 200 metres, from Ravi." The compact line is "200 m · Speed breaker / from Ravi". Riders already past the spot (along-route position) hear nothing. Each spot is announced once per rider. |
| Same spot again | Within the 100 m dedup radius it is a confirmation, never a second announcement. |
| "Gone" | A rider who says "gone" within 150 m after a spot votes it away. Two "gone" votes remove it for the ride. |
| Remembered | Permanent types (`SPEED_BREAKER`, `POTHOLE`, `GRAVEL`) are saved for future rides (existing `saveRoadHazard`, no rider id) only when 2 riders report them, or 1 rider plus the phone's own jolt detection within 50 m. |
| Expiry | `ANIMAL`, `POLICE`, `OIL`, `WATER`, `BROKEN_VEHICLE`: 30 to 120 min (define one value per type in the pure policy). `ACCIDENT`: 60 min. `ROAD_CLOSED`: until 2 "gone" votes or ride end. |
| No signal | Typed reports go rider to rider over the existing BLE mesh as a small new frame type (type, position, heading, reporter first name, time), merged by the gateway when any phone has signal (`mesh_bridge`). |
| Mute | "Mute reports" = 15 min quiet for that rider only. |

## 4. Voice notes (anything that is not a known command or report)

- After a "say again", if the words still match nothing and the rider started with "Tell the group…" or "Message…", record a clip of at most 8 s (Opus, at most 24 KB) plus an on-phone transcript.
- New socket message `VOICE_NOTE` (and a REST twin for the mesh/offline lane), relayed to the ride room. It plays once, with music ducked. The line shows "Kiran" plus a short transcript.
- Kept only until the ride ends; then deleted. Not stored in reports.
- Limits: 1 note per rider per 30 s, at most 10 per rider per hour.
- No signal: queued (`OfflineSync` is not for audio, so use a small in-memory queue). Played with "sent 2 min ago"; dropped after 10 min.
- Switch `voiceNotes`. Off means the phrase gets "Voice notes are off".

## 5. Personal riding assistant (only this rider's app changes)

| Intent | Source in the code |
| --- | --- |
| Fuel range, next fuel | `domain/safety/fuel_range.dart`, `fuel_profile.dart`, route POIs |
| Temperature, rain ahead | route weather (gateway `route_weather.js`, cached) |
| Arrival time, distance left | `RouteGuide` |
| Sunset | `sun_times.dart` |
| Speed limit here | existing speed-limit logic (`speedLimits` feature) |
| Own settings (speed alert, volume, directions level, night map, data saver, battery saver, rest reminder) | `SettingsService`, with the bounds in rule 10 |
| Open in Google Maps / Mappls | `domain/navigation/nav_handoff.dart` (already builds `google.navigation:q=…&mode=l`). CoRoute keeps riding in the background; any safety alert brings it to the front. |
| Call a contact | `PhoneCallChannel`, emergency and favourite contacts only |
| Read the last message, fixed reply | chat service; fixed quick replies only |

Every answer comes from local data and works offline. Online AI answers are phase 5, not this build.

## 6. Architecture

| Where | What |
| --- | --- |
| `android/.../SpeechChannel.kt` (new, `coroute/speech`) | Android `SpeechRecognizer`; use `createOnDeviceSpeechRecognizer` where available (Android 12+), else `EXTRA_PREFER_OFFLINE`. Languages en-IN / hi-IN / te-IN. Returns the n-best list with confidence. Takes the mic only through `ride_mic_hub.dart`, never while intercom talk is on. Requests audio focus with ducking. |
| `lib/domain/voice/voice_grammar.dart` (new, pure) | Intents, phrases per language, values (numbers, saved places, contact names, report types), risk class (`safe`, `confirm`, `stoppedOnly`, `sos`). It replaces `HelmetVoiceMatcher`; keep a thin adapter so existing tests still compile. |
| `lib/domain/voice/road_report_policy.dart` (new, pure) | Report types, expiry, announce distance, passed-spot check, permanent rule, mute window. |
| `lib/data/services/voice_command_service.dart` (new) | State machine: idle → listening → (say again once) → confirm / countdown / execute → reply. Runs actions through the existing services. Speaks through `VoiceService` priorities. Rebuilds `helmet_voice_service.dart` on top of it, or replaces it. |
| `lib/presentation/rider/widgets/voice_cards.dart` (new) | Listening, Done line, Say again, Confirm, Voice SOS, Report heard, Voice note, Assistant answer, "CoRoute riding" bubble. All compact (rule 12). |
| Settings screen | "Voice" section as in `Settings.dc.html` and "What can I say?" (`Help.dc.html`), available when stopped. |
| Gateway | `ws.js` `ROAD_HAZARD` permission change plus rate limit plus type whitelist; `road_hazards.js` expiry per type and "gone" votes; `VOICE_NOTE` relay plus REST twin; `feature_flags.js` switches; `push_catalogue.js` if a report push is added; `route_split.md` rows (LIVE) and `gen_caddy_routes.js`; `.env.example` for any new setting. |
| Gesture map | Document the final map for headset and handlebar remote (single, double, long press) in the prompt you hand back. It must not conflict with Calm Alerts or the existing intercom talk button (`talk_button_state.dart`). |

## 7. Tests

- **Gateway:** `test/voice_reports_<ver>.test.js`.
  - any rider can report when the switch is on; refused when off (Lead still allowed);
  - type whitelist;
  - 20 s rate limit;
  - dedup confirmation;
  - "gone" votes;
  - expiry per type;
  - permanent save only on 2 riders or rider plus jolt;
  - `VOICE_NOTE` size and rate limits and room-only relay;
  - switches.
- **Dart (pure):** `test/voice_grammar_test.dart` and `test/road_report_policy_test.dart`.
  - every rule in section 2;
  - "help me" / "emergency" alone never starts an SOS;
  - "help help help" goes to the countdown;
  - stopped-only intents are refused while moving;
  - the speed alert bounds;
  - announce distance and the passed-spot check.
- **Widget tests:** each compact card has a title of 4 words or fewer and at most 1 line, and never overlaps the turn banner. Calm Alerts cards win over voice cards.
- Full `npm test` green (known date test aside). `flutter analyze` and `flutter test` green. `dart tool/play_policy_scan.dart` = 0.

## 8. Device QA (record the results in your hand-back)

1. Headset button: "regroup" → the group gets it; spoken "Regroup sent".
2. With wind noise at 60 km/h: 10 commands, count the recognised ones (target 8 of 10 with a headset mic).
3. "Speed breaker ahead" from rider A: rider B 1 km behind hears it at about 200 m; rider C ahead hears nothing.
4. The same spot from rider B → confirmation, no second announcement; after the ride it's saved as a road note.
5. Tunnel / no signal: a report from A reaches B over the mesh.
6. "Help help help" → countdown → "cancel" stops it; letting it run → red SOS.
7. "Emergency" said in a normal sentence → nothing happens.
8. "Turn off crash detection" while moving → "Do this when stopped."
9. "Open this route in Google Maps" → Maps opens; trigger a test SOS from another phone → CoRoute comes to the front.
10. Each switch off → the feature is hidden, and Calm Alerts buttons still work.

## 9. Don'ts

- No cloud speech services and no recording uploads for commands.
- Never let the voice listen gesture take a button meaning away from Calm Alerts or SOS.
- No long text on riding screens.
- No commits or deploys unless the owner asks. Add your Log entry to `AGENT_BOARD.md` when done.
