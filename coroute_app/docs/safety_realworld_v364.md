# Real-world safety (C1-C22): audit and v3.64 changes

Scope: section C of docs/scenarios_fuel_perf_safety_v364.md. Rule: every change makes safety stronger, never weaker;
when unsure the existing behaviour stays. Status: EXISTS (already covered), STRENGTHENED (changed now), PARTIAL, NOT
FEASIBLE (explained).

| # | Scenario | Status | Evidence / change |
|---|---|---|---|
| C1 | Crash with phone in pocket / tank bag / mount / backpack | STRENGTHENED | Before: lib/domain/safety/mount_classifier.dart only showed a tip card. Now lib/domain/safety/phone_placement.dart (pure): rider choice ("Where is your phone while riding?", pre-ride phone check) or Automatic (this ride's mount check, else last ride's). CrashDetector.setPlacementScale (crash_detector.dart) lowers the high-impact and slide thresholds for pocket (0.85) and backpack (0.8), clamped 0.8..1.0 so it can only become MORE sensitive; post-impact evidence rules untouched. Wired in sensor_safety_hub.dart (_loadPlacement / _applyPlacement). Test: a cushioned 3.6 g frontal fall is missed by the mount rule and caught in a pocket; pothole and parked-drop guards still hold. |
| C2 | Phone drops while parked | EXISTS | crash_detector.dart arms only at riding pace (crashArmSpeedKmh, armSustain); test "phone dropped while parked" in crash_detector_test.dart and again with the pocket scale in safety_realworld_364_test.dart. |
| C3 | Speed breakers, potholes, off-road; countdown UX | EXISTS + STRENGTHENED | riding_motion.dart (riding on cancels), pothole/speed-bump rejection and repetitive-shock guard in crash_detector.dart; crash_alarm_screen.dart has big I'm OK / Need Help, haptic every second, alarm notification. New: the alarm is also SPOKEN at open ("Possible crash. If you are fine, tap I am OK...", speakEmergency, music pauses) in SafetyService._openAlarm. |
| C4 | Crash with no signal: SMS fallback, retry when signal returns | STRENGTHENED | Native queue EmergencyTexts.kt retries NO_SERVICE / RADIO_OFF / GENERIC / no report and retries at once when the network returns. Retry schedule was 4 tries over ~17 min; now 8 tries over ~2 h (= maxIncidentAge) in EmergencyTextPolicy.retryDelays (Dart only: the delays are passed to the native queue per job). |
| C5 | Crash with screen locked / app killed | PARTIAL (documented) | Screen locked: works (foreground service keeps the engine; AccelStream.kt + BackgroundService). App process killed by an OEM battery killer: detection stops; mitigation is the existing OEM battery guide (presentation/safety/oem_battery_guide.dart) and fork B's kill detection. A fully native crash detector is a large native project; not done here (cannot be built/tested in this environment). |
| C6 | Rider unconscious | EXISTS | Countdown runs out -> crash SOS (crashAuto), bystander siren (_startBystanderSiren), texts to contacts, Medical ID on the alarm screen. |
| C7 | Rider down in group | EXISTS | rider_down_detector.dart -> same alarm and SOS; group sees the alert with distance; assist sheet for helpers. |
| C8 | Rider falls behind or vanishes | STRENGTHENED | Existing: falling-behind predictor, buddy watch (offline buddy), missing-rider check on the rider's own phone. Gap: a phone that DIED cannot ask "Are you OK?". New lib/domain/ride/silent_rider_watch.dart on the lead's/sweep's phone over every rider: no update for 3 min (fast group) / 6 min (slow group) while the group rides -> card + speech; 4 min later one stronger "Stop and call"; then at most every 30 min; never for a parked group, a rider who gave a reason, or while an emergency is open; cleared when heard again. Wired in group_safety_service.dart (_checkSilent, switch 'silentRider', on by default). |
| C9 | Phone dies mid-ride | STRENGTHENED | Existing: below 10 % the SOS battery reserve sends the last location to the group once (LAST_GASP_BEACON -> RIDER_BATTERY_SHUTDOWN). New: at 5 % (not charging, in a ride, once per ride) one SIM text to the emergency contacts: "phone battery at 5 %, may go quiet, this is not an SOS, last position <map link>" (EmergencyTextLedger.planBattery, kind B, its own incident: never closes an open SOS; skipped while an SOS is open). sos_battery_reserve_policy.dart claimLastWords, sos_battery_reserve.dart onLastWords, main.dart wiring, SafetyService.sendBatteryLastWords. |
| C10 | SOS from lock screen / power button / helmet button | EXISTS + NOT FEASIBLE (power button) | Lock screen: ride notification SOS action (RideNotification.kt, opens hold-to-send over the lock screen), app lock gate SOS, Medical ID tile (MedicalTileService.kt). Helmet/BLE remote: triple press or 2.5 s long press (ble_remote_service.dart). Power button: Android does not let apps read it; riders should turn on Android's own Emergency SOS (press power 5 times) - add to release notes / help. |
| C11 | Accidental SOS | EXISTS | 3 s press-and-hold (sos_button.dart), 10 s text grace (EmergencyTextPolicy.pressGrace), False alarm closes it, "I'm safe now" text to contacts already texted (planSafe). |
| C12 | SOS while paused, before start, alone, no ride | STRENGTHENED | Paused / planned-in-ride: the ride's SOS path. Gap: with no ride at all (Home, a planned trip not started yet - plans no longer activate a ride) triggerManualSos returned notInConvoy and nothing was sent automatically. Now SafetyService.triggerManualSos sends it to the emergency contacts from the phone (texts with 10 s grace, retried; messages app when not allowed), first trying the dead-zone-restored ride queue as before. The SOS sheet shows a big "Send SOS to <contact>" button when not in a ride. |
| C13 | SOS with music, Focus mode or a call | EXISTS | alert_audio_policy.dart: SOS / crash pause music; FocusModeChannel.kt keeps alarms audible (priority-only DND allows alarms); alarm stream for critical lines (TtsChannel.kt). |
| C14 | Medical ID | EXISTS | MedicalIdActivity.kt (lock screen), MedicalTileService.kt, alarm/assist sheets; removed after the ride on the server. |
| C15 | Night riding, fatigue | EXISTS | fatigue_tracker.dart, fatigue_score.dart, night_care.dart. |
| C16 | Overspeed, dangerous stretches, sharp bends | EXISTS | overspeed_gate.dart, risky_stretch.dart, road_risk (gateway), bend_advisor.dart, curve_predictor.dart, road_ahead_engine.dart. |
| C17 | Bad weather ahead | EXISTS | route_weather (gateway + app) live WEATHER_UPDATE banners; no speech during SOS. |
| C18 | Riding alone to remote areas, check-in timer | EXISTS (solo with destination) | eta_check_in.dart + solo_guardian_service.dart (text contact if not arrived by ETA + margin), solo_check_in.dart. Without a destination (v3.64 round 2, DONE): `SoloTimerCheckIn` offered once per solo ride (30/60/90 min, Settings > Road safety), reminder 5 min before (spoken, duck), "Are you OK?" at the time, loud last call +5 min, missed +10 min -> one "missed check-in, last position, not an SOS" text per missed check-in to the emergency contacts (EmergencyTextKind.checkIn `C`, own incident `chk-<ride>-<n>`, native retries; skipped while an SOS is open), "checked in, OK" after a late answer; riding along at the time counts as a check-in; never during an SOS; not in group rides. |
| C19 | Animals / obstacles reported by others | EXISTS | public_ride.js ROAD_WARN / ROAD_WARNING with confirm / not there; hazards. |
| C20 | Emergency numbers + nearest hospital | EXISTS | 112, 108, 100, 1033 (NHAI highway helpline) in assist_sheet.dart and the SOS sheet; 112 works in every Indian state (ERSS); nearest hospital in the SOS sheet (HospitalLine). |
| C21 | Theft / tow while parked | NOT FEASIBLE on the rider's phone | The rider carries the phone away from the bike, so the phone cannot feel the bike move. Needs a phone or tracker left on the bike (a later "bike tracker mode" on a spare phone). Nothing built. |
| C22 | Monthly safety drill | NEW | lib/domain/safety/safety_drill.dart + presentation/safety/safety_drill_screen.dart (entry in the pre-ride phone check, "Safety drill", last-drill line and "due" after 30 days). Checks contact / sensor / crash detection / texts allowed / Medical ID; a 15 s practice countdown with big I'm OK, voice and vibration; at the end shows what a real alarm would do. NEVER raises an SOS, never texts, calls or notifies anyone, no server call. |

## Native changes
None. Every change is Dart (the retry schedule is passed to the existing native queue per job). Kind letter `B`
for the battery text is stored and echoed by EmergencyTexts.kt as an opaque string (line 125 / 257).

## Play policy
No new permissions. The battery text uses the existing SEND_SMS emergency-texts permission and disclosure (only
when the rider already allowed emergency texts). Update the emergency-texts disclosure / Play SMS declaration text
to mention "a battery-almost-empty note with your last position during a ride (once per ride)".

## Device QA protocol (safe methods; never on a public road)
1. C1 placement: Settings > pre-ride phone check > "Where is your phone" = Pocket; ride slowly in an empty lot, phone in a
   jacket pocket; then simulate with the hidden developer impact (test alarm, never texts) to confirm the alarm opens and
   speaks. Real thresholds: drop a phone in a padded bag from 1 m onto a mattress while a helper rides the trace in the
   simulator (no real crash).
2. C3 voice: with a Bluetooth helmet connected and music playing, trigger the developer test alarm: music pauses and the
   spoken line plays; I'm OK cancels.
3. C4 dead zone: airplane mode on, trigger SOS (developer test is excluded from texts; use a real SOS with a consenting
   test contact), wait 20 min, airplane mode off: the text goes out within seconds; after 2 h without signal nothing is sent.
4. C8 silent rider: three phones in a group (lead + 2); drive slowly in a lot; switch one phone to airplane mode: after
   ~3-6 min the lead sees "<name>'s phone has gone quiet" and hears it; 4 min later "Still no update... stop and call";
   turn the phone back on: the card clears. Parked group: nothing.
5. C9 battery: in a ride, let a test phone drain (or use adb `dumpsys battery set level 5` and `unplug`): the consenting
   contact gets one "battery at 5 %... not an SOS" text; repeat level changes: no second text; `dumpsys battery reset` after.
6. C12 no ride: on Home (no ride, a planned trip saved), press and hold SOS -> sheet -> "Send SOS to <contact>": within
   10 s the contact gets the SOS text; False alarm within 10 s: nothing sent; after it was sent, False alarm sends "safe now".
7. C22 drill: run the drill with no emergency contact (issue shown), then with one; let it run out: nothing is sent
   (check the contact's phone and the server: no alert), the summary lists what would happen; the tile shows "Last drill: today".
8. Regression: SOS, crash alarm, rider down, emergency texts and Medical ID in a live ride behave exactly as before.
