# Review: "Peer-verified SOS, lead-anchored routing" blueprint, focused on stopping false alerts safely (v3.58.1)

Reviewed: `coroute_enhancement_and_safety_routing_architecture.md` (Antigravity brain, 30 Nov 2026), checked against the code at 3.58.1+10048.
Goal from the owner: **stop false alerts safely and in a user-friendly way, so other riders don't panic.**

## 1. What the blueprint gets right (confirmed in code)

| Claim | Code | Verdict |
|---|---|---|
| Any member can close an SOS with "Mark as handled" | `convoys.js resolveSos`: a non-owner's close becomes `RESOLVED` with no distance or "with them" check | **True, real gap** |
| Only the rider or an admin can mark `FALSE_ALARM` | same function | True (correct, keep it) |
| A queued offline SOS is not told apart from a fresh one | the server stores `occurredAt` (clamped to 6 h) but never compares it with the time it arrived; the app replays `PendingSos` as is | **True, real gap** |
| Peers cannot say "I can see them" | there is no such message | True |
| Safety escalation must always beat suppression | the doc's "golden invariant" | **Keep as the first rule** |

## 2. Where the blueprint is risky or incomplete (fix before building)

1. **Holding a manual SOS for 20 s is a step back.** Holding SOS for 3 s is already a deliberate act. Any added wait for a real crash costs minutes for family and help, so a peer hold must not apply to manual SOS. **Recommendation: 0 s hold for manual, Need help and wearable SOS.**

2. **For crash auto, the 20 s comes *on top of* the existing 30 s countdown (50 s total).** Instead, **run the peer check *during* the 30 s countdown** that already exists (`SafetyConstants.crashCountdown`): when the countdown starts, nearby riders get "Check on Ravi" at once. A peer's "Ravi is OK" ends the countdown early; "needs help" skips the rest of it. The worst case adds no delay; the usual false alarm ends sooner.

3. **The "cancel queued SMS" step misses that texts go from the rider's own SIM first** (`EmergencyTexts.kt`, plus the v3.58 pre-armed countdown text). A server hold cannot stop them. Also, *no mobile data* is not the same as *no SMS*: in many ghat and tunnel areas texts still go out while data is down. So when a false alarm is confirmed late:
   - send a **follow-up "All clear" text** to the same contacts, from the phone and from the gateway if the gateway texted;
   - never rely on cancelling a text that may already be gone.

4. **The vote needs taps while riding, but `RideTapGate` blocks taps while moving.** Fix it with:
   - one big button the gate allows (the same rule as the SOS reply);
   - the **headset button** (one click = "OK", hold = "Needs help");
   - an optional voice word.
   - Ask only the **nearest 1–2 riders**, never the whole pack.

5. **"Nearby within 350 m" from server positions can be stale.** Count a peer only if their fix is under 15 s old and it is plausible they can see the rider: same road direction, behind or near. In a dead zone, use the BLE neighbour table. A peer with no fresh fix counts as "not nearby" (which is safe: it escalates).

6. **The rider's speed alone must not close an SOS.** A phone that is moving could be in an ambulance or in a friend's bag. Moving fast counts only together with a peer's "OK" or the rider's own "I'm safe". There is always a 10 s rider veto. Silence closes it only when one of the §5 rule-4 conditions holds; otherwise it stays open. Design: "CoRoute Calm Alerts" canvas.

7. **The computed "tactical safe-shoulder staging point" is too complex for v1.** Telling 8 bikes to go to a computed point during a crash is risky if the point is wrong. v1:
   - plain advice: "Pull over safely when you can, keep the road clear";
   - the nearest rider gets "Go to Ravi";
   - computed staging later, using the meeting-point solver once it is proven.

## 3. The main fix for "other riders don't panic": three alert levels

Today every SOS is a full red alarm for everyone. Instead, show what each person needs:

| Level | When | Rider (sender) | Nearest 1–2 riders | Rest of the pack | Family / outside |
|---|---|---|---|---|---|
| **Checking** (amber) | crash countdown running; late SOS being checked | "Bike down? Cancel in 30 s" (existing) | "Check on Ravi. Can you see him?" with **OK / Needs help** | Calm amber card: "Checking on Ravi. Nothing to do yet." No siren, a short soft tone | Nothing yet (the phone's own pre-armed text follows the existing countdown rule) |
| **Emergency** (red) | manual SOS; countdown ended; any "needs help"; check timed out | Full SOS screen | "Go to Ravi" with the route | Full alert + "Pull over safely when you can" | Texts, live link, safety network, beacon (existing) |
| **All clear** (green) | rider "I'm safe"; peer OK + guard rule passed | "Closed. Ride on." | "Thanks, closed." | One green line: "Ravi is OK (checked by Arjun)". The red card is replaced, not stacked | "All clear: Ravi is safe, it was a false alarm." Only if they were texted |

Notes:

- **Wording:** plain and calm, never "accident detected" until it is confirmed.
  - Checking: "Possible fall".
  - Confirmed: "Ravi needs help".
  - False alarm: "False alarm. Ravi is OK."
  - Late SOS: "Delayed alert, Ravi rode on."
- An old app build has no amber state, so it sees Checking as a normal open alert. This is safe because it errs toward alerting.

## 4. Handling each false-alert source

| Source | What happens now | Suggested handling |
|---|---|---|
| **Crash auto from a pothole, phone drop or mount knock** | 30 s countdown, ride-away cancel (above 15 km/h for 3 s) | Add the peer check during the countdown (see 2.2). After a ride-away cancel, the pack sees nothing at all. If the phone fell off the mount (impact and then 0 km/h, while the rider's bike or neighbours keep moving), the nearest rider gets: "Ravi's phone may have fallen. Can you see him?" |
| **Late queued SOS after a dead zone** | sent as a fresh alert | **Phone first:** when the queued SOS is older than 30 s and the phone has ridden over 250 m at over 20 km/h since, show the *rider*: "Your SOS from 2 min ago is about to send. Still need help?" **[Send now] [I'm safe]**, 10 s, **default = Send**. Then send it with `queuedForMs` and `movedSinceM`. **Server:** an SOS marked late and moving opens as **Checking** (amber) with a 15 s rider prompt plus the nearest peer, then becomes red unless "safe" is confirmed. It is never dropped. |
| **Pocket or glove press on manual SOS** | 3 s hold, owner cancel within 60 s = CANCELLED | Keep the 0 s hold. Make cancel easy: a full-width "I'm OK, cancel" for 60 s, plus the headset button. The pack's red card turns into the green line within a second. Count presses per rider: after 2 false presses in 7 days, suggest the SOS button lock / slide-to-confirm option (offer it, never force it) |
| **Someone else closes it by mistake** | any member, `RESOLVED` | A non-owner close is allowed only if that member is **within 100 m or marked "With them"**, or is the Lead / admin. Otherwise the button reads "Ask Ravi if he's OK" (it sends him a prompt). The rider gets a **10 s veto** ("Arjun closed your SOS. Keep it open?") |
| **Conflicting votes** | n/a | **Needs help wins** at once and locks out OK votes. Closing then needs "Help reached" or the rider / admin. |
| **Repeated alerts from one bad sensor** | storm guard (2 per 60 s) | Keep it. Add: 3 crash-auto false alarms on one ride → suggest raising crash sensitivity for that bike (never turn it off silently) |

## 5. Guard rules (for tests)

1. Manual, Need help, wearable and member reports are **never held**.
2. A hold or Checking state lasts at most 15 s past the existing countdown, then becomes red automatically. A server restart during Checking means red.
3. No fresh peer (fix under 15 s, or a BLE link) means no Checking: escalate as today.
4. Closing as safe needs **one** of these:
   - the rider's own "I'm safe";
   - **or** a peer OK + the rider moving above 20 km/h + 10 s with no veto;
   - **or** 2 peer OKs + 10 s with no veto.
   A stopped rider with only 1 peer OK is never closed: the peer is asked to "Roll up to him". A peer OK is never enough by itself.
5. Any "needs help", "can't see him" or timeout escalates at once and cannot be undone by later OKs.
6. Once family were texted, a close always sends the "All clear" text.
7. Every Checking → All clear decision is audited:
   - who voted, distances, speeds, and the times involved;
   - kept as aggregate counts only: no personal data in reports.

## 6. Measure it (to show it helps)

- Weekly: SOS raised, by source; % closed as FALSE_ALARM / CANCELLED / peer-verified; median time to close a false alarm; median time to red for real ones (it must not rise).
- Add this to the existing business summary and the daily issue collection script.
- Target: false alarms seen by the whole pack drop by more than 70%, and time-to-red for confirmed SOS is unchanged.

## 7. Answers I suggest for the blueprint's 4 questions

1. **Hold window:** 0 s for manual. For crash auto, the peer check runs *inside* the existing 30 s countdown. For a late queued SOS: 15 s. Never 20 s on top.
2. **Stopped rider + "OK":** 2 peer OKs + a 10 s veto, or the rider's own "I'm safe". Lead + rider is too strict (the Lead may be far ahead).
3. **Meeting point:** route the split riders automatically with a voice notice, because tapping while riding is unsafe. The Lead gets the same notice with a "Change" option when stopped.
4. **Next after Phase A:** the accordion pack radar and pace advisor first (cheap, uses existing data, reduces dangerous chasing), then Android Auto. Direct P2P voice and offline vector routing are big projects: decide after the Pi / cluster work settles.

## 8. Short notes on the rest of the blueprint

- **Lead detour promotion (60 m / 12 s):** good. Add hysteresis, and ignore detours under 300 m (fuel bunks, U-turns). Only the designated Lead can promote. Phase out the "nearest rider" target in "Route to group" in favour of the Lead's corridor.
- **Convergence solver:** good idea. Start with the junction-merge case only; add POI scoring later. It needs the routing engine (Valhalla on pi8 per the cluster plan).
- **Competitor table:** treat the claims about rivals as unverified until checked; keep layout ideas only, never copy.

## 9. Suggested build order (one round)

1. Gateway: Checking state (`EMERGENCY_OPEN` gains `CHECKING`, which old clients read as open); `SOS_CHECK_ASK` / `SOS_EYE_VOTE` / `SOS_VETO`; late-SOS fields; the guarded non-owner close; "All clear" texts; audit counts. Tests for every guard rule in §5.
2. App: amber Checking card and the pack's calm card; nearest-rider ask (big button + headset button); pending-SOS "still need help?" prompt; green All clear line replacing the red card; follow-up texts from the SIM.
3. A design canvas for the 3 alert levels (owner approves first, per CLAUDE.md).
4. Field QA: pothole jolt, phone drop at a light, a tunnel with a queued SOS, a real crash staged with a dummy, conflicting votes.
