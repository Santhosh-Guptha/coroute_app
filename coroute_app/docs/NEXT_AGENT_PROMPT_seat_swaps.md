# Agent prompt: Seat and bike changes during a ride, always by request and approval

**Owner request:** 1 Dec 2026: "in between, riders may exchange bikes, pillions can change, pillions may ride and riders may become pillions; on user request and approval". **Roles:** Claude (architect) wrote this and reviews; Antigravity builds.
**Order:** WORK QUEUE item 6 on `AGENT_BOARD.md`.
**Read first:** `CLAUDE.md`, `AGENT_BOARD.md`, `lib/domain/ride/vehicle_swap.dart`, `lib/domain/ride/pillion_seat.dart`, `gateway/src/convoys.js` (3.55 swap and pillion seat sections).

---

## 1. Goal

Every change of who rides which bike, or who sits pillion, is **asked by one person and approved by the other** (never applied first and declined later), and after the change the app treats each person correctly: rider vs pillion, which bike, fuel, crash checks, stats.

## 2. What already exists (3.55, keep and extend)

| Change | Today |
| --- | --- |
| Two riders swap bikes | `SWAP_ASK` → asked rider accepts within 2 min → `SWAP_DONE` (`SwapKind.bikes`) |
| Rider and their pillion change places | Same flow (`SwapKind.pillion`) |
| Someone sits pillion on a bike | `PILLION_SEAT`: applied at once, the bike's rider may **decline within 1 min** (not an approval) |
| Pillion gets off / rider removes pillion | `PILLION_UNSEAT`, always allowed |
| Fuel and group safety | A seated pillion gets no fuel offers; one "Are you OK?" answer per bike |

## 3. The changes to support (one flow for all)

| # | Change | Who asks | Who approves |
| --- | --- | --- | --- |
| 1 | Swap bikes (A rides B's bike, B rides A's) | A or B | the other |
| 2 | Rider and pillion change places on the same bike | either | the other |
| 3 | Sit pillion on a bike (person without a bike, or a pillion moving to another bike) | the pillion | **the bike's rider, before it applies** |
| 4 | **Pillion takes over a bike** whose rider is leaving it (rider goes pillion elsewhere or stops riding) | the bike's rider ("Hand over my bike to P") | P |
| 5 | **Rider becomes a pillion** on another bike | the rider | the other bike's rider; and the rider's own bike must be handed over (#4, same request) or marked **parked** ("Leave my bike here", stays out of the ride map and stats) |

- Combined request: #5 with a hand-over is one request with two approvals (the new pilot of my bike, and the rider I'll sit behind). Nothing changes until both approve; either "No" cancels all of it.
- A request expires after 2 min. One open request per person. Rate limit as today (4 per 10 min).
- **Accept / Decline buttons only when both phones are stopped** (moving: the request is spoken once, as `SwapAsk.speech` does today). Asking is also stopped-only.
- The Lead gets one short info line ("Ravi now rides Kiran's bike"); no Lead approval.
- `PILLION_SEAT` with the new switch on: becomes a request (#3). Switch off: today's claim-then-decline.
- Getting off as a pillion (`PILLION_UNSEAT`) stays always allowed, no approval.

## 4. After a change (must)
- **Crash detection and SOS follow the person**, never pause. A pillion's phone keeps crash detection but in pillion mode (as today: one answer per bike, no duplicate group alert). Medical ID and emergency contacts always stay with the person.
- **Fuel follows the bike:** after #1, #4 or #5 this phone's fuel tracker must not keep counting its own bike's range for a bike it is not riding. Use the bike's rider's shared fuel (opt-in) if any, else show "Fuel: not tracked on this bike" and ask the gauge once at the next stop. Swapping back restores the saved tracker.
- **Map and group strip:** bike marker colour/model follow the bike; a parked bike is not shown as a rider; the group strip counts bikes, not people.
- **Ride stats and trip card:** km split into "ridden" and "pillion" per person; ridden km on another person's bike are credited to the person (not the bike's owner). Speed never appears (existing rule).
- **Speed alert** stays the person's own setting.
- Calm Alerts / SOS in progress: no seat change requests can be sent or accepted until it is clear.

## 5. Screens (compact rules)
- From the rider card (existing `rider_card_sheet.dart`): actions "Swap bikes", "Change places", "Sit pillion here", "Hand over my bike", "Ride pillion with ..." (only the ones that apply).
- Ask sheet (stopped): title of 4 words or fewer, one line, one short reminder line "Licence and insurance: your call", buttons ≥ 64 px.
- Approve card at the bottom (never over the turn banner): "Ravi asks: swap bikes" + Accept / Decline (stopped only) and a 2-min ring.
- Result line for everyone: one line, 4 s.
- No red (red stays for SOS). Claude fixes screens that don't match during review (add them to the S1 screenshot test).

## 6. Gateway
- One `SEAT_CHANGE_ASK {kind, targetUserId, handoverToUserId?, park?}` → `SEAT_CHANGE_RESULT` / room `SEAT_CHANGED`, replacing the separate paths when the switch is on (keep `SWAP_*` and `PILLION_*` working for old apps).
- Server checks: same group ride, not ended, both members, no open SOS / CHECKING for either, kinds valid for current seats, bike has at most one pillion, a pillion has no bike, one open request per person, expiry, rate limit.
- Persist in the room snapshot as today; replicate; never log names or positions.

## 7. Admin switch
- `seatChangeApproval` in `gateway/src/feature_flags.js`, `defaultOn: false`. Off = today's 3.55 behaviour exactly.

## 8. Tests
- Gateway: every kind (#1-#5) ask → approve → applied; decline / expire → nothing changes; combined request needs both approvals; refused during SOS / CHECKING; one open request; rate limit; old `SWAP_*` / `PILLION_*` still work; switch off = old behaviour.
- Dart: rules table (who can ask whom), stopped-only buttons, fuel tracker switches and restores, parked bike hidden, stats split ridden/pillion, crash detection stays on in pillion mode.
- Run: `flutter analyze`, `flutter test`, `dart tool/play_policy_scan.dart` (0), gateway `npm test`.

## 9. Hand back
`AGENT_BOARD.md`: Log entry (files, tests, device QA list: 3 phones, swap bikes, change places, pillion moves bike, hand over, rider goes pillion with bike parked, request during SOS refused), item 6 to `built, review pending`, screenshots added to `docs/design/app_shots/seat_changes/`.

## 10. Don'ts
- Never pause crash detection or SOS for anyone.
- Never apply a change before approval when the switch is on.
- Don't weaken SOS, crash detection, emergency texts, Medical ID, ride lock or the lock-screen cockpit.
- No commits or deploys unless the owner asks.
