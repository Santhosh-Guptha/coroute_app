# Agent prompt: build "Calm Alerts" (stop false SOS alerts safely, without scaring the pack)

**Owner approved:** 30 Nov 2026. **Base:** 3.58.1+10048 (gateway 3.58.1). Bump to the next version (`pubspec.yaml` +1 build, `gateway/package.json` patch) and start comments with that version.

**Read first:**
- `CLAUDE.md`: rules, especially rule 2, *safety is never weakened*.
- `docs/SOS_FALSE_ALERT_REVIEW.md`: the reasons behind every rule.
- The approved design: `docs/design/calm_alerts/` (10 `.dc.html` screens and `canvas.json` with the rule notes). Online: canvas "CoRoute Calm Alerts", `https://claude.ai/artifact/F87xxdogv5GZ5AHifQW2aw`.

The screens are design references (layout, sizes, copy). Build them with the app's design kit (`core/ui/design_kit.dart`) and theme tokens (`app_theme.dart` / `app_palette.dart`, light + dark). Never hard-code the hex colours from the mockups; map them as amber = warning token, red = danger, green = success, teal = primary.

---

## 1. Goal in one paragraph

Today every SOS, real or false, is a full red alarm for the whole group. Build three alert levels:
- **Checking** (amber): a possible fall the rider didn't ask for, being checked by the nearest rider.
- **Emergency** (red): exactly today's full SOS.
- **All clear** (green): one line that *replaces* the alert.

Also:
- Add a peer check ("Can you see Ravi?").
- Add a 10 s "keep it open" choice for the rider.
- Ask the rider first before sending a **late SOS** queued in a dead zone.
- Guard against a far-away member closing someone's SOS.
- Make sure family who got a text always get an **all-clear text**.

Real emergencies must never get slower.

## 2. Rules that must hold (write a test for each)

1. **No hold** for `MANUAL`, `NEED_HELP`, `WEARABLE`, `MEMBER_REPORT`, `NEARBY_REPORT`, `NOTIFICATION`: these go straight to today's flow (red, texts, safety network).
2. **Checking** is used only for:
   - (a) a phone crash alarm (`CRASH_AUTO`) while its existing 30 s countdown runs (`SafetyConstants.crashCountdown`);
   - (b) a late SOS (see rule 8).
   It lasts at most 15 s past the countdown, then becomes red automatically. A gateway restart during Checking = red.
3. Riders are asked only if they are among the nearest 1–2 riders **with a fresh fix (< 15 s) within 350 m, or a BLE neighbour**. No such rider = no Checking (straight to today's flow).
4. **Needs help** (a peer), **Can't see him**, or no answer by the deadline: red at once (status `CONFIRMED_ACCIDENT` for "needs help", else `ASSISTANCE_REQUESTED`). Later OK votes are ignored.
5. Closing as safe (new terminal status `PEER_VERIFIED_SAFE`) needs **one** of:
   - the rider's own "I'm OK";
   - **or** a peer OK + the rider moving > 20 km/h (steady 3 s) + a 10 s veto window passed;
   - **or** 2 different peers OK + the 10 s veto window passed.
   A **stopped** rider (< 5 km/h) with one peer OK is never closed: that peer gets "Roll up to him" and the deadline keeps running.
6. **Veto:** the rider always gets 10 s ("Keep SOS open" / headset hold). Silence closes it only when rule 5 holds; "Keep" = red at once.
7. **Guarded close by others:** a non-owner `SOS_RESOLVE` (any reason) is accepted only if the member:
   - is within 100 m of the alert position (fresh fix);
   - or has responder state "With him" (`ASSISTANCE_ARRIVED` / WITH_THEM);
   - or is the ride owner / Lead;
   - or is `MASTER_ADMIN`.
   Otherwise reply `403 CLOSE_NEEDS_PRESENCE`. The app shows the GuardedClose sheet with "Ask Ravi if he's OK" (new `SOS_ASK_OK`: the rider gets the Veto-style "I'm OK / Still need help" card). An accepted non-owner close also gives the rider the 10 s veto.
8. **Late SOS** (`PendingSos`):
   - **Phone:** a queued SOS older than 30 s, where the phone has since moved > 250 m at > 20 km/h, shows the LateSos card for 10 s. The default (no answer) = **send**. "I'm safe" = drop it and log it.
   - It is sent with `queuedForMs` and `movedSinceM`.
   - **Server:** an SOS with `queuedForMs > 30000` and `movedSinceM > 250` opens as Checking (rule 2b) for any source, except a held SOS button that the rider re-confirmed on the late card (`confirmedLate: true` = red).
   - Stopped or slow (< 5 km/h): no question, send at once.
9. **Texts can't be recalled.** The phone's own SIM texts (`EmergencyTexts.kt`, pre-armed countdown text) follow today's rules unchanged.
   - When an alert the rider's phone texted about ends as `CANCELLED` / `FALSE_ALARM` / `PEER_VERIFIED_SAFE`, the phone sends the **all-clear text** (copy in §5) to the same contacts.
   - The server already sends a "safe now" SMS via `sosSms.dispatchSafe` on `RESOLVED`. Extend it to the new terminal status, and use the all-clear template when the reason was a false alarm.
   - Never send an all-clear if no first text went out.
10. **Old app builds:** `CHECKING` must look like an open alert to them. Send it in `activeAlerts` with `resolved:false`, and keep the legacy `status` in an extra field if needed. Gate the new fields on `minBuild` like earlier rounds.
11. Alerts never weaken SOS fan-out, the Rescue Beacon, Medical ID or the lock-screen cockpit. `ride_kind.js ALWAYS_ON` is untouched.

## 3. Gateway (`gateway/src/`)

| Where | Change |
|---|---|
| `convoys.js` | Add `CHECKING` to the `EMERGENCY_OPEN` family as a pre-state, and `PEER_VERIFIED_SAFE` to `EMERGENCY_TERMINAL` (and `RESOLVE_REASONS`). Extend `TRANSITIONS`: CHECKING → CONFIRMED_ACCIDENT / ASSISTANCE_REQUESTED / PEER_VERIFIED_SAFE / CANCELLED. In `_raiseSos`, decide Checking per rules 1–3 and 8 (`msg.queuedForMs`, `msg.movedSinceM`, `msg.confirmedLate`, `msg.countdownEndsAt` for crash). Store `check: {askedIds, votes:[{by, vote, distM, at}], deadlineAt, vetoUntil}`. A timer escalates at the deadline (and on startup restore = red). New methods: `checkVote(gid, user, alertId, vote)` (vote: `OK` / `HELP` / `NOT_IN_SIGHT`), `vetoKeep(gid, user, alertId)`, `askOk(gid, user, alertId)`. `resolveSos` gets the rule-7 guard. |
| hooks | While CHECKING, **do not emit `RAISED`** to `safety_network`, `emergency_sms_gateway` and `sos_receipts` (that is what holds outside help). Emit `RAISED` when it turns red (same alert object, so the downstream code is unchanged). Emit a new `CHECKING` kind for anyone who wants it (receipts may ignore it). |
| `ws.js` | New in: `SOS_CHECK_VOTE`, `SOS_VETO_KEEP`, `SOS_ASK_OK`. New out: `SOS_CHECK_ASK` (to the asked riders only), `EMERGENCY_UPDATE` carries `level: 'CHECKING' / 'EMERGENCY' / 'CLEAR'` plus `check` summary (counts, who, no coordinates for non-asked riders). Add to `PRIO_0`. |
| `routes.js` (REST twins) | `POST /api/convoys/:id/sos/:alertId/vote`, `/veto`, `/ask-ok` for the mesh and offline replays. Add them to `deploy/route_split.md` as **LIVE**, then run `node deploy/gen_caddy_routes.js`. |
| `sos_sms.js` / `emergency_sms_gateway.js` | All-clear template for `PEER_VERIFIED_SAFE` / `FALSE_ALARM` / `CANCELLED` (only if the first SMS went out; check the DLT template needs; if a new template is needed, add the env and document it in `.env.example`). |
| `push_catalogue.js` | `SOS_CHECK_ASK` (high priority, nearest riders, closed app), `SOS_CLEAR`. |
| business summary / issue collection | Weekly counts: SOS by source; % CHECKING → CLEAR vs → red; median time to clear; median time to red for real alerts. Counts only. |
| config | `SOS_CHECK_RADIUS_M=350`, `SOS_CHECK_EXTRA_S=15`, `SOS_VETO_S=10`, `SOS_CLOSE_PRESENCE_M=100`, `SOS_LATE_QUEUED_MS=30000`, `SOS_LATE_MOVED_M=250`. Every one documented in `deploy/.env.example`. |
| tests | `test/calm_alerts_<ver>.test.js`: one test per rule in §2, plus a race test (HELP and OK in the same ms → HELP), an old-client test, and a restart-during-Checking test. The full `npm test` must stay green (except the known date test). |

## 4. App (`lib/`)

| Where | Change |
|---|---|
| `domain/safety/calm_alert_policy.dart` (new, pure) | Level for an alert (from status / `level`); who is asked; the rule-5 close guard; the late-SOS decision (age, moved, speed); the copy picker. Pure tests in `test/calm_alerts_test.dart`. |
| `data/services/safety_service.dart` | When the crash countdown starts, send the alert to the gateway at once as Checking (`source CRASH_AUTO`, `countdownEndsAt`), not only when the countdown ends. Ride-away cancel and "I'm OK" send `SOS_RESOLVE` CANCELLED (the pack then sees nothing, or the green line). Countdown end = the gateway turns it red (the phone also sends its confirm as today, deduped by clientId). |
| `data/services/convoy_service.dart` | Handle `SOS_CHECK_ASK` / `EMERGENCY_UPDATE.level`; send votes, veto and ask-ok (socket, REST twin, mesh packet like SOS). `PendingSos`: the rule-8 late card and the new fields. |
| UI: `presentation/rider/widgets/calm_alert_cards.dart` (new) | **Compact bottom cards while riding** (about ¼ of the screen, above the speed bar; the map and turn banner stay visible; buttons ≥ 64 px). Cards: NearbyAsk, PackRed, NearestGo, Veto, LateSos. Slim one-line banners under the turn banner: PackCalm (amber) and PackGreen (green, replaces the red card, fades after 20 s). These cards must be allowed through `RideTapGate` while moving (same exception as the SOS reply). |
| Full screen | Only the rider's own crash countdown (`Main.dc.html`): restyle the existing "Bike down?" screen to "Possible fall. Are you OK?", plus "Arjun is checking on you" when a peer was asked. GuardedClose is a bottom sheet (opens only on tap). |
| Headset / handlebar remote | Reuse `ble_remote_service.dart` / the media button path. While an ask is open: click = OK, hold 1 s = Needs help. While the veto is open: hold = Keep. While the countdown runs: click = I'm OK (as today). |
| Sounds and voice | Checking: one soft tone, no siren, no vibration loop. Red: today's alarm, played once, then quiet while someone is "With him". Voice lines in §5. |
| SIM all-clear | `EmergencyTexts.kt` + `domain/safety/emergency_texts.dart`: an all-clear message when the rider's own alert closes as a false alarm *and* a text went out (track the sent incident ids). |
| Strings | Plain words, stable widget keys (`calm_ask_ok`, `calm_ask_help`, `calm_ask_cant_see`, `calm_veto_keep`, `calm_veto_ok`, `calm_late_send`, `calm_late_safe`, `calm_close_ask_rider`). |
| Analysis | `dart analyze lib test` = "No issues found!". `dart tool/play_policy_scan.dart` = 0. |

## 5. Copy (use exactly, names filled in)

| Where | Text |
|---|---|
| Rider countdown | "Possible fall. Are you OK?" · "Your phone felt a hard jolt. If you don't answer, we ask for help when the timer ends." · "I'm OK, cancel" · "Get help now" · "Arjun is checking on you" |
| Nearest ask | "Can you see Ravi?" · "Hard jolt on his phone · 120 m ahead · you're closest" · "He's OK" · "Needs help" · "Can't see him" · "Headset: click OK · hold help · no answer = help" |
| Pack checking | "Checking on Ravi · nothing to do yet" · "Arjun is right behind him. You'll hear if help is needed." |
| Pack red | "Ravi needs help" · "Pull over safely when you can. Keep the road clear." · "I'll go too" · "Route to Ravi" |
| Nearest goes | "Ravi needs help · 90 m" · "Pull over safely next to him" · chips "Family texted", "Group told", "Beacon on" · "I'm with him" · "Call 112" |
| Guarded close | "You're 3.2 km from Ravi" · "Only someone with him can close his SOS…" · "Ask Ravi if he's OK" · "Ask Arjun (with him)" · "Keep it open" |
| Veto | "Arjun says you look OK" · "Closing your alert. Hurt? Keep it open and help starts now." · "Keep SOS open" · "I'm OK" |
| Pack clear | "Ravi is OK · checked by Arjun" · "False alarm (phone jolt). Ride on." |
| Late SOS | "Your SOS from the tunnel is about to send" · "Pressed 2 min ago · you rode 1.9 km since · still need help?" · "Send now (auto in 9 s)" · "I'm safe" |
| Voice | Ask: "Ravi may have fallen. Can you see him? Click for OK, hold for help." · Veto: "Arjun says you're OK. Closing in 10 seconds. Hold the button to keep it open." · Clear: "Ravi is OK." |
| All-clear SMS | "CoRoute ALL CLEAR: {first name} is safe. It was a false alarm, checked by {checker} at {time}. No action needed. The location link is now off." (no checker → "confirmed by {first name}") |

The first (possible-fall) SMS wording in the design is a **draft**. Keep today's emergency text unless the owner approves new wording.

## 6. Device QA (put the results in your round's NEXT_AGENT_PROMPT)

1. Pothole jolt while riding: the countdown starts, the nearest rider gets the ask and taps OK, the rider is moving, so after a 10 s veto: the pack sees the green line and no family text.
2. Phone drops at a red light (rider stopped): one OK is not enough; the second rider OKs → closed. With one OK only → red at the deadline.
3. Real crash staged (dummy, stopped): the nearest rider taps Needs help → red at once, texts plus safety network; red time ≤ today's.
4. No rider nearby: straight to today's flow with no delay.
5. Tunnel: press SOS inside, ride out → the late card; no answer → sent as Checking; "I'm safe" → nothing is sent.
6. A member 3 km away taps Mark as handled → the GuardedClose sheet; "Ask Ravi" → Ravi gets the card.
7. Old build in the same ride sees Checking as a normal open alert.
8. A false alarm after the SIM text already went → the all-clear text arrives.
9. The cards never cover the turn banner; the buttons work with gloves; light and dark mode.

## 7. Don'ts

- Don't add any hold to a held SOS button, Need help or wearable.
- Don't let any number of OK votes beat one Needs help.
- Don't try to cancel a text; send the all-clear instead.
- No commits / deploys / production writes unless the owner asks; release only via `release.sh`.
- No personal data in logs or summaries (use counts and ids only).


## 8. Admin switches (added 30 Nov 2026, owner request)

Every part gets an entry in `gateway/src/feature_flags.js` CATALOG (group `Safety`), read by the app through `feature_flags_service.dart`:
`calmAlerts`, `peerCheck`, `lateSosPrompt`, `guardedClose`, `allClearText`.

- Ship them with `defaultOn: false`; the admin switches them on after the field QA in section 6.
- Off must fall back to today's behaviour, never to nothing: `calmAlerts` off = every SOS is red at once as today (no Checking); `peerCheck` off = no ask, Checking ends at the countdown as today; `lateSosPrompt` off = queued SOS sends as today; `guardedClose` off = today's close rules; `allClearText` off = no all-clear text.
- Switching off while an alert is in Checking turns that alert red at once (safe direction).
- SOS, crash detection, emergency texts and Medical ID stay `locked` (no change).
- Tests: one per switch, proving the off-state behaviour above.
