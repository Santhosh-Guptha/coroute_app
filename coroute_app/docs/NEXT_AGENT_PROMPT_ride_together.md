# Agent prompt: Phase 2 Ride Together: follow the Lead, meeting point, spread and pace, road ahead, group fuel

**Owner request:** 30 Nov 2026 (plan doc section 2 Navigate together; design canvas "CoRoute Ride Together"). **Roles:** Claude (architect) wrote this and reviews; Antigravity builds.
**Order:** WORK QUEUE item 5 on `AGENT_BOARD.md`, after the channels build (item 4).
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `docs/design/ride_together/` (12 boards + README + `canvas.json` notes).

---

## 1. Goal

A group rides as one without phone calls or chasing: everyone sees the group at a glance, can follow the Lead with or without a route, meets at a safe point, and gets calm pace, road-ahead and fuel cards. Nothing here ever pushes a rider to go faster.

## 2. What already exists (build on it, never duplicate)

| Area | Code |
| --- | --- |
| Spread along the route, stretch alert | `lib/domain/ride/group_stretch.dart` (`GroupSpread`, `StretchMonitor`) |
| Falling behind prediction | `lib/domain/intel/falling_behind.dart` (`FallingBehindPredictor`) |
| Safe regroup stop | `lib/domain/ride/regroup_point.dart` (`RegroupPointPicker`) |
| Who's on the way, arrivals | `lib/domain/ride/arrival_board.dart`, ride kind "Meet up, then ride" (150 m arrival) |
| Missed turn, way back to group | `lib/domain/route/off_route_group.dart`, `off_route_detector.dart`, `reroute_policy.dart` |
| Hazards ahead, spoken reports | `lib/domain/intel/hazard_ahead.dart`, `gateway/src/road_hazards.js`, voice build 1 (`source: 'VOICE'`) |
| Group fuel | `lib/domain/fuel/group_fuel_consensus.dart`, `fuel_sharing_binding.dart` (opt-in sharing), `docs/fuel_v364.md` |
| Roles | `lib/domain/ride/ride_roles.dart` (Lead, co-lead, Sweep) |
| Mesh frames | `lib/domain/mesh/mesh_frame.dart`, `gateway/src/mesh_bridge.js` (voice used `0x11`) |

## 3. Screens (match the canvas exactly)

Canvas: https://claude.ai/artifact/4W33Xdw5p4M8AzrUTK3Wp8, copied to `docs/design/ride_together/`. Compact rules: cards at the bottom above the speed bar, never over the turn banner, title of 4 words or fewer plus one short line, buttons 64 px or taller, Manrope, brand colours, amber for attention, green for all good, red only on SOS.

| Board | Build |
| --- | --- |
| 1 Group strip | Thin strip above the speed bar: Lead left, Sweep right, me highlighted, spread in km, "all moving" or "Ravi stopped". From `GroupSpread`. Tap opens board 9 only when stopped or for a pillion. |
| 2 Follow the Lead (no route) | No route set: draw the Lead's trail (last 5 km, simplified) and give turn prompts from it ("Anu turned left here", 300 m before). Trail comes from the Lead's positions the app already receives. |
| 3 Missed the Lead's turn | Off the trail by more than 60 m for 10 s: amber card "Anu went left" + turn-by-turn back to the trail (reuse `off_route_group.dart` logic; target = nearest trail point ahead, never a different highway). |
| 4 Meeting point (Lead) | Lead or co-lead only, only while stopped: long press on the map or "Pick a suggested stop". **The pin snaps to the nearest safe place within 300 m: fuel station, rest stop, junction bay or lay-by** (map places cache). None found: no pin; the group gets "Lead will wait ahead" instead. |
| 5 Riding to the meeting point | One card for everyone: "Meet at <place>", distance, "set by Anu", "3 of 8 there". Arrival within 150 m. |
| 6 At the meeting point | Who's here / on the way with ETA (`ArrivalBoard`). "Ride on" (Lead) asks once if someone is still on the way; "Wait". |
| 7 Lead: falling behind | From `FallingBehindPredictor`: "Ravi falling behind · 1.2 km back". "Regroup ahead" picks a stop with `RegroupPointPicker` and sends it as the meeting point; "OK" closes. |
| 8 Rider behind | Never a hurry message. Only "No rush, <name>" and "Group waits at <place> · 5 km" once a regroup point exists, else "Group 1.2 km ahead". Green card. |
| 9 Group spread list | Stopped or pillion only. Front to back, **gaps only**, next regroup point. Riders' speeds are never shown or compared anywhere. |
| 10 Road ahead | Reports from riders in front (voice/tap, hazards) plus rain and ghat sections on the route. One card, nearest first, second item in the line ("then ghat 15 km"). |
| 11 Lead: group fuel | From `GroupFuelConsensus` (only riders who opted in to fuel sharing): "Kiran low on fuel · about 45 km left · HP in 12 km", "Stop at HP" / "Not now". The pump must be reachable by the lowest range with margin (`fuelLowByNeed` rule). |
| 12 Everyone: fuel stop | "Fuel stop: HP · 12 km · whole group stops". **Never names the low rider** to anyone but the Lead. The low rider keeps their own fuel card as today. |

## 4. Rules (must)

1. **Follow the Lead with a route:** when the Lead takes a detour longer than 300 m, the group's route follows (only the named Lead can change it). Detours under 300 m (fuel stop, U-turn) are ignored. Followers hear one notice. A rider can always choose "My own route".
2. **Group split:** when the group ends up on two roads (spread rule + two route branches), both halves get the same meeting point ahead (a safe place reachable from both), with one voice notice.
3. **Pace:** the app only ever says "slow down a little" / "no rush", never "speed up". No pace card or voice to a rider who is above the road's speed limit (the existing speed alert stays). Lead's "Group stretched 1.5 km, ease off for a minute" uses `StretchMonitor` (existing thresholds).
4. **Road ahead:** a warning needs an auto-detection or a mark from a rider who was there; it fades after its time and goes when two riders say "gone" (existing hazard rules).
5. **Card order:** SOS and Calm Alerts > voice cards > ride together cards. One ride together card at a time; the rest wait. All spoken lines go through the existing alert audio policy (never during SOS).
6. **Offline:** meeting point and regroup point travel over the mesh as a new small frame (`0x12`: lat, lon, place name ≤ 24 chars, setBy, ts; ≤ 40 bytes + auth), and the Lead's trail is built from mesh positions when there is no data.
7. Nothing in this build can end a ride, stop sharing, change SOS or touch crash detection.

## 5. Gateway
- `MEET_POINT` message (Lead/co-lead only, must be a safe-place category, rate-limited 1 per 20 s), stored on the room (ephemeral), relayed to the room and to `mesh_bridge.js`.
- Group route follow (rule 1): the Lead's accepted detour updates the room's route; others get `ROUTE_FOLLOW`.
- No new collections. No positions in any log.

## 6. Admin switches (`gateway/src/feature_flags.js`, `defaultOn: false`, server-enforced where the server is involved)
- `rideTogether` (master: group strip and all cards), `followLead`, `meetPoint`, `groupPace`, `roadAhead`, `groupFuelStop`. Off = today's behaviour (stretch alert, off-route offer, fuel cards as now).

## 7. Tests
- Dart: trail turn prompts; missed-turn target is on the trail; snap to safe place (and "Lead will wait ahead" when none); arrival 150 m; Ride on asks once; rear rider never gets a hurry text (scan all strings); no pace card above the speed limit; spread list has no speed; fuel stop card never contains the low rider's name for non-Leads; card order and one-at-a-time; mesh frame `0x12` encode/decode/size; switches off = old behaviour.
- Gateway: `MEET_POINT` role check, safe category, rate limit, relay + mesh bridge; `ROUTE_FOLLOW` only from the Lead and only for detours over 300 m; switches.
- Widget tests for boards 1, 3, 5, 8, 12 against the canvas sizes.
- Run: `flutter analyze`, `flutter test`, `dart tool/play_policy_scan.dart` (0), gateway `npm test`.

## 8. Hand back
`AGENT_BOARD.md`: Log entry with files, tests, the device QA list (3 phones: follow with no route, missed turn, meeting point, falling behind, fuel stop, mesh-only meeting point), item 5 set to `built, review pending`, then `STATUS: READY_FOR_REVIEW` if nothing `ready` is left. Claude fixes screens that don't match the canvas during review.

## 9. Don'ts
- Never show, rank or compare riders' speeds. Never "speed up".
- Never name the low-fuel rider to the group.
- Don't weaken SOS, crash detection, emergency texts, Medical ID, ride lock or the lock-screen cockpit.
- No commits or deploys unless the owner asks.
