# Fuel round v3.64 (A1-A20): audit and changes

## Root cause of "range stuck at ~405 km, nearest pump 1.8 km"
1. `SafetyService._resetRide()` created a new `FuelRangeTracker` for every ride, and the saved count was keyed to
   the ride's group id. Every ride therefore started from zero km ridden.
2. `estimatedUsableKm` assumed a full tank (`profile.rangeKm`, 13.5 L x 30 km/L = 405 km) whenever no fill had been
   confirmed. Together: a full tank at every ride start.
3. The quick-action tile always named the nearest station ahead ("1.8 km"); that is information, not a warning, but
   the low line was "max(50 km, a fifth of a full tank)", i.e. 81 km for a 405 km tank, regardless of pumps.

Fix: the tracker now lives across rides (`newRide()` re-anchors; saved per rider and per bike profile in
`coroute_fuel_state_v2`, old v1 records of the same rider are read once). Never confirmed = no number: the cockpit
asks a one-tap gauge. Low = under 50 km, or under 1.5 x the next reliable pump ahead.

## Audit (before -> after)
| # | Item | Before | Now |
|---|------|--------|-----|
| A1 | Gauge at ride start | missing | Gauge sheet 2 s after the cockpit opens when unknown/stale (`needsGaugeAsk`); skip = 6 h quiet |
| A2 | Count all riding km | partial (per ride, reset each ride) | carried across rides; a break > 2 h counts a possibly missed ride (`gapRides`) -> wider band, gauge after 12 h |
| A3 | Auto fill-up detection | exists (RefuelDetector, "Yes, full / No") | + "Some" -> amount in ₹ or litres (`RefuelAmountSheet`, `litresFromAmount`); no known level -> gauge |
| A4 | Group fuel stop counts as fill | partial (detector fires at any pump spot) | group stops are pump spots -> the same "Filled up?" one tap (no silent assumption); `groupStopCountsAsFill` rule |
| A5 | Reserve switch | missing | "On reserve" in the gauge sheet: range before reserve = 0 -> critical offers of pumps ahead |
| A6 | Range band | missing | `fuelBand` ("about 78-122 km"), tile title from it |
| A7 | Learn real mileage | exists (FuelEconomy full-to-full, bounds) | gauge answers are NOT fills (learning untouched) |
| A8 | Style/terrain factor | exists (FuelEconomy.adjust) | unchanged |
| A9 | Need-based warning | partial (max(50, 20 %)) | 50 km or < 1.5 x next reliable pump ahead (`fuelLowByNeed`, both advisors) |
| A10 | Pumps ahead | exists (route corridor, detour, 24/7) | unchanged |
| A11 | Long empty stretch | exists ("Fill up here") | unchanged |
| A12 | Night / 24 h | partial (24/7 flag) | night (21-06) prefers open/24 h pumps, offer says "may be closed" |
| A13 | No route: by direction | missing (nearby pumps all "behind") | pumps within ±40° of heading while moving count as ahead (`pumpsByHeading`) |
| A14 | Offline route pumps | exists (saved places cells) | unchanged |
| A15 | Fuel types incl. EV | exists (petrol/diesel/CNG/EV words, units) | gauge sheet in battery words for EV |
| A16 | Group lowest range | exists (GroupFuelConsensus, opt-in sharing) | unknown levels are no longer shared as a full tank |
| A17 | No alert spam | partial (tiers once; low offers were spoken) | spoken only from urgent; nothing during SOS (existing emergency gate); `FuelAlertLedger` rule |
| A18 | Bike switch | partial (profile change -> unknown) | each bike profile keeps its own count, restored on switch back |
| A19 | Simple mode | exists (full range km) | same gauge/band in km |
| A20 | Passed pump escalation | missing | "Turn back: X is N km behind" once when the chosen pump was passed and nothing ahead is reachable (`PassedPumpWatch`) |

## Files
- New: `lib/domain/fuel/fuel_level.dart`, `lib/presentation/ride/fuel_level_sheets.dart`, `test/fuel_v364_test.dart`.
- Changed: `lib/domain/safety/fuel_range.dart` (newRide, gapRides, boundary, addRiddenM, confirmedFor, json),
  `lib/domain/fuel/fuel_reroute_advisor.dart` (A9 low line, night), `lib/domain/places/fuel_advisor.dart` (A9),
  `lib/data/services/safety_service.dart` (carry-over, v2 save/restore per rider+bike, gauge/reserve/band API,
  voice only urgent, passed-pump), `lib/core/constants/safety_constants.dart` (keyFuelStateV2),
  `lib/presentation/rider/live_cockpit_map_screen.dart` (gauge at start, tile label, "Some", heading cone),
  `lib/presentation/rider/widgets/fuel_approval_card.dart` ("Some"), `minimal_cockpit_settings_cards.dart` (fuelLabel),
  tests `fuel_reroute_363_test.dart`, `map_places_logic_test.dart` (A9 expectations).

## Not done / limits
- km ridden without CoRoute running cannot be counted (no always-on background tracking: battery and Play
  background-location review). The missed-ride rule + gauge question covers it.
- No gateway change: group sharing stays opt-in with the existing fuelUsableKm field.

## Device QA
1. Fresh install / never filled: cockpit shows "Set fuel level"; the gauge sheet appears 2 s after the cockpit opens. Pick 1/2 -> tile "About N km range".
2. Ride 30 km, end, start another ride within 2 h: range continues (not back to full).
3. Next day: gauge asked again (missed rides possible); "Not now" -> not again for 6 h.
4. Stop 3+ min at a pump, ride off: "Filled up?" -> Some -> ₹500 -> range rises ~ 4.8 L worth.
5. Tap the fuel tile -> nothing unusual when known; "On reserve" from the gauge -> pumps ahead offered, spoken.
6. 400 km left with a pump 1.8 km ahead: no warning. 70 km left with the next pump 50 km ahead: "Fuel low" offer (shown, not spoken).
7. Night (after 21:00): offer prefers a 24 h pump or says it may be closed.
8. No route, riding north: a pump ahead to the north can be offered; one behind is only named when nothing ahead is reachable.
9. "Go there", then ride past the pump with low fuel and nothing ahead: "Turn back: ... km behind" once.
10. Switch bike in Garage and back: each bike keeps its own count.
11. Any SOS/crash alarm open: no fuel prompts or speech.
