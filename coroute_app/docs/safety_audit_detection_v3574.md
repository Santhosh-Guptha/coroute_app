# Safety audit S2: detection (v3.57.4)

Scope: crash detection, bike-down / rider-down, sudden stop, missing and silent rider, the server "possible incident"
rule. Method: adversarial read of the real code, then each defect reproduced with a synthetic trace before the fix.
Nothing here was tried on a phone; the device protocol is at the end.

Code: `lib/domain/safety/crash_detector.dart`, `rider_down_detector.dart`, `sensor_stall_watch.dart` (new),
`lib/data/services/safety_service.dart`, `sensor_safety_hub.dart`, `lib/domain/ride/missing_rider_check.dart`,
`silent_rider_watch.dart`, `lib/data/services/group_safety_service.dart`, `gateway/src/timeline.js`
(`_incident`, `_maybeOpenIncident`), `gateway/src/config.js`, `AccelStream.kt` (read only).

## Defects found and fixed

| # | Severity | Defect | Fix | Proof |
|---|----------|--------|-----|-------|
| D1 | High (missed real crash) | When the GPS goes quiet (phone under the rider or the bike, tunnel), ConvoyService feeds ESTIMATED fixes (dead reckoning, accuracy 80 m, the old speed) into the crash detector. They counted as "fixes kept coming, none was slow": the candidate was dropped as `no stop` after 10 s, so the lying-still rule for a lost GPS never ran. A projected position far ahead also cancelled an alarm after a measured stop. | A fix with accuracy worse than 65 m is neutral for a candidate (no `fixSeen`, no stop, no ride-on, no "moved 80 m"). The accelerometer decides, as designed. | `test/detection_audit_3574_test.dart` group 1 (3 tests; 2 failed before) |
| D2 | High (missed real crash) | Hit from behind while stopped (signal, junction, toll queue): `_slowBefore` rejected every impact when the 10 s before were slow. Only the 60 s bike-down check could catch it, and only if the bike fell. | New "hit while stopped" path: a SEVERE impact (>= 7 g raw or 6 g dynamic) of known long duration (>= 50 ms, a vehicle; a phone hitting the road is 5-30 ms), phone not handled in the 5 s before, then the bike down (tilt evidence) or shoved (fix >= 8 km/h or >= 8 m within 5 s), stop, 20 s no riding on. Scenario `IMPACT_WITH_STILLNESS`. | group 2 (5 tests: 2 alarms, 3 non-alarms: dropped phone, knock with nothing after, rides off) |
| D3 | Medium (missed second crash) | After any alarm the detector ignored every impact for 2 min, also when the rider had answered "I'm OK" and ridden off at speed. An existing test asserted this. | A fix above 25 km/h after the alarm ends the cooldown. A phone knocked about on the spot stays quiet for the full 2 min. | group 3; `crash_detector_test.dart` cooldown test updated on purpose |
| D4 | Medium (silent loss of detection) | If the sensor stream stops delivering with the screen off (no error is reported on some phones), crash detection is dead and nobody knows. | `SensorStallWatch`: on each GPS fix, a stream silent for 15 s is restarted (at most once a minute) and `crash/accel_stalled` is logged. | pure test in the same file |
| D5 | High (false alerts, owner report) | Server "possible incident": ANY stop from >= 40 km/h to <= 5 km/h within 15 s (ordinary braking for a tea stall) followed by 2 min still away from a planned stop paged the lead and the nearest riders "Possible incident". Also fired while paused in the resume grace and for riders parked with the group. | Staged and corroborated (below). | `gateway/test/incident_staged_3574.test.js` (6), `test/incident_staged_3574_test.dart` (2) |
| D6 | Medium (false alerts in the hills) | Silent-rider watch told the lead "Stop the group and call" after 7-10 min of silence even when the rider was just inside a valley without network. | `DeadZoneMemory`: the lead's phone remembers where its OWN link was down; a rider last seen near such a place gets twice the wait and honest text ("That stretch has no network"), and still escalates. | pure tests (3) |

### D5: the new possible-incident rule (all numbers in `gateway/src/config.js`, env in `.env.example`)

1. Hard stop as before (>= 40 to <= 5 km/h within 15 s), still 2 min inside 40 m, not near a planned stop, no stop
   reason, no open SOS; 5 min when stopped beside other riders. New: never while paused, in the 3 min after Resume, or
   while this rider is parked with the group (`RideAlertGate`).
2. **Phone still reporting** (an update in the last `INCIDENT_SILENT_S` = 45 s): event `INCIDENT_CHECK` with
   `notify: []`. Only the rider sees "Are you OK? You stopped suddenly" with I'm OK. Answer, a stop reason, riding
   on or walking off with the phone closes it and nobody is paged. `INCIDENT_ASK_S` = 90 s without any of these:
   `POSSIBLE_INCIDENT` (reason `HARD_STOP`, `asked: true`) for the lead and nearest riders.
3. **Phone silent since the stop** and another rider reports from within `INCIDENT_NET_NEAR_M` = 5 km:
   `POSSIBLE_INCIDENT` at once, reason `SILENT_AFTER_STOP`: "No signal from X after a sudden stop". This is the crash
   the phone itself cannot report (dead or crushed phone), so there is no ask stage.
4. **Phone silent and nobody reports from near there**: probably a dead zone. Waits `INCIDENT_STILL_DEADZONE_S` =
   10 min, then the same alert marked `deadZone` ("That stretch may have no network").
5. `INCIDENT_ASK_S=0` restores the 3.14 rule (kept in `gateway/test/incident.test.js`).
6. Older app builds do not know `INCIDENT_CHECK`: their rider is not asked, and the lead is paged 90 s later than
   before. Nothing breaks.

## Scenario matrix

Status: V = verified by an automated test, F = fixed in this round + test, D = needs a device, G = known gap.

| Scenario | Expected | Code path | Status |
|----------|----------|-----------|--------|
| Crash at 55-60 km/h: impact, slide, rest | Alarm ~20 s after the stop | `CrashDetector` high impact + stop + still | V (`crash_detector_test`) |
| Crash at 90 km/h, long slide | Alarm (stop window 18 s above 60 km/h) | `stopWithinForSpeed` | V |
| Low-side slide (2.4 g + rotation/tilt) | Alarm with tilt evidence | slide path + evidence | V |
| High-side | Alarm | high-side path | V |
| Fall at parking / junction speed (15-18 km/h) | Alarm | low-speed path | V |
| Bike tips over while stopped | "Bike down?" after 60 s still | `RiderDownDetector` | V (`sensor_safety_355_test`) |
| Hit from behind while stopped, bike down | Alarm in ~20 s | new stationary path | F |
| Hit from behind, bike shoved but upright, rider not riding on | Alarm | new stationary path (shove) | F |
| Hit while stopped, rider rides off | No alarm | ride-on rule | F |
| Phone dropped while stopped / parked / walking | No alarm | `_slowBefore`, duration, handled-before | V + F |
| Phone pops out of the mount at speed, ride goes on | No alarm | ride-on / no stop | V |
| Speed breaker, pothole series, rumble strip, corrugation | No alarm | duration, repetitive-shock evidence, ride-on | V |
| Hard braking to a stop, ride on | No alarm | hard-braking reject, ride-on | V |
| GPS lost at impact, phone lies still | Alarm | assumed-stop + stillness | V, and F with estimated fixes (D1) |
| GPS lost at impact, bike rides on (tunnel) | No alarm | "moving without GPS" | V, and with estimated fixes |
| Rider gets up and walks about | Alarm stays (rider taps I'm OK) | product rule r314 | V |
| Second crash after "I'm OK" and riding off | Alarm | cooldown lift | F |
| Crash while the ride is paused | Detection stays on while paused | `_rideOn` (status != ENDED) | V by reading; D |
| Planned trip not started / after ride end | No detection | plan is not a ride; `_rideOn` false, `_resetRide` | V by reading |
| Another alarm or SOS already open | No second alarm, detector cools down | `_openAlarm` refusal (`alarm_refused`) | V by reading |
| Countdown: voice, vibration, cancel, auto-send | 30 s, wall-clock based, spoken, notification actions | `_openAlarm`, `_tickAlarm` | V (widget tests not run here); D |
| Countdown with screen off / locked / face down | Runs (sensor session holds the wake lock), full-screen alarm, voice | `_updateSensor`, `AlarmNotifier` | D |
| Riding on during the countdown | Alarm cancels itself, learns | `_alarmRideOn` | V by reading |
| App process killed during the countdown | SOS should still go | Dart timer dies with the process | **G** (S3: engine lifetime) |
| Sensor stops delivering with the screen off | Restart + diagnostics | `SensorStallWatch` | F; D per phone brand |
| No accelerometer / sensor error | Detection off for the ride, shown before the ride and in the cockpit | `isSensorUnavailable` | V by reading |
| Phone in a pocket / backpack | More sensitive thresholds | `PhonePlacementPolicy` | V (`safety_realworld_364_test`) |
| Pillion phone and rider phone on one bike | One answer for the bike; both may alarm | pillion pair rules | V (group checks); crash alarm on both phones: D |
| Car / bus / train with a ride open | Arms by speed; a real collision alarms; vibration does not | same rules | not separately tested; low risk |
| Rider stopped, group rides away | "Are you OK?" on the rider's phone, lead told after 90 s | `MissingRiderCheck` | V |
| Phone silent but last seen moving (background throttling) | Not "stopped" | `MissingRiderCheck._track` | V |
| Rider's phone dead, group riding | Lead: quiet card 3-6 min, "stop and call" 4 min later | `SilentRiderWatch` | V |
| Same, on a stretch where the lead also had no network | Twice the wait, honest text, still escalates | `DeadZoneMemory` | F |
| Whole group without network | No silent-rider cards (nobody is fresh) | `SilentRiderWatch` (fresh < 2) | V by reading |
| Group stopped together / paused / just resumed | No stop-type cards | `RideAlertGate` | V (`alert_logic_speed_364`) |
| Ordinary quick stop (tea, photo), phone alive | Rider asked; lead not paged if answered or moving | `INCIDENT_CHECK` | F |
| Sudden stop, phone dead, others nearby report | Lead told at once, honest wording | `SILENT_AFTER_STOP` | F |
| Sudden stop, phone dead, dead zone | Lead told after 10 min, marked | `deadZone` | F |
| Fatigue prompt unanswered while riding | Lead not told while the rider visibly rides | `ridingNormally` | V by reading |
| Overspeed warnings | Hysteresis, voice policy | `overspeed_gate`, `speed_audio_policy` | V (existing tests) |

## Diagnostics written (for the ride summary and the daily report)

`crash/impact_candidate` (now with `stationary`, `baseTilt`, `place`), `crash/candidate_dropped` (now with
`stationary`, `shoved`, `gpsStop`, `fixSeen`, `speedBefore`), new `crash/candidate_confirmed` (why it alarmed),
new `crash/cooldown_lifted`, new `crash/accel_stalled`, `crash/alarm_open|alarm_send|alarm_refused|alarm_ride_on`,
new `ride/silent_rider` (step, seconds, distance, deadZone). Server events carry `reason`, `asked`, `silentS`,
`deadZone`, and the check's `result` (`OK`, `MOVED`, `REASON`, `NO_ANSWER`).

## Remaining gaps

1. **Process death during the 30 s countdown** loses the automatic SOS (the countdown is a Dart timer). Needs the
   native keep-alive work (S3) or a native alarm that sends when it fires.
2. **Hit while stopped with an unknown impact duration** (legacy 4-value sensor buckets) is not detected by the new
   path, on purpose (cannot tell it from a dropped phone). The 60 s bike-down check still applies.
3. **Thresholds are engineering estimates.** 7 g / 50 ms / 8 km/h / 8 m and the dead-zone factors need real traces.
   The ride summaries and `candidate_*` logs now carry the numbers to tune them.
4. **Pothole reject can hide a real impact with a very short pulse** (<= 35 ms, no rotation, no tilt). Kept: riding
   on is far more common; the rider-down and server rules are the backstop.
5. Estimated (dead-reckoning) fixes are recognised only by their accuracy (80 m). A proper `estimated` flag on
   `TrackPoint` would be cleaner.
6. Not analysed clean: `test/permission_revocation_safety_test.dart:51` (`onLocationRevoked` override, from the
   survivability fork) and `.env.example` misses `SOS_SEEN_FALLBACK_MS` / `SOS_UNSEEN_REALERT_MS` (from the SOS fork).

## Safe device protocol (never ask a tester to crash)

Use a consenting test contact or the developer test alarm (never texts). Two phones minimum; log with
Settings > Diagnostics > Send log and read the `crash/*` lines.

1. **Drop rig, real fall signature**: phone in a mount on a 1.5 m wooden pole (or strapped to a 5 kg sandbag).
   Ride a scooter at 25-30 km/h for 30 s with the rig phone in a ride, stop, wait 5 s, then tip the pole over onto
   grass and leave it for 40 s. Expect "Bike down?" (60 s) — this is the bike-down path.
2. **Moving fall**: pillion holds the sandbag rig, rider goes 20 km/h on an empty lot, pillion drops the bag onto
   grass, rider stops beside it within 5 s and waits 30 s. Expect the crash alarm ~20 s after the stop; check
   `candidate_confirmed`.
3. **GPS lost**: repeat 2 but drop the bag into a closed metal box (or wrap the phone in foil just before): expect
   the alarm from the lying-still rule; `candidate_confirmed gpsStop=false`.
4. **Hit while stopped**: rig phone on a stationary bicycle after a 30 s ride; a helper pushes the bicycle over from
   behind with a padded trolley so it falls and moves ~1 m. Expect the alarm in ~20 s (`stationary=true`).
   Then: drop the bare phone on the road while stopped — expect nothing (`candidate` never opens).
5. **False positives**: 10 speed breakers at 25 km/h, a gravel stretch, 5 hard stops from 40 km/h, phone in a jacket
   pocket while walking after parking. Expect no alarm; `candidate_dropped` reasons explain each.
6. **Second crash**: after an alarm tap I'm OK, ride 30 s at 30 km/h, repeat step 2 inside 2 minutes. Expect a
   second alarm (`cooldown_lifted` in the log).
7. **Sensor with the screen off**: 30 min ride with the screen locked on Samsung, Xiaomi, Oppo, Vivo, OnePlus.
   The log must show no `accel_stalled`, or stalls that recover within a minute.
8. **Ask first**: rider A brakes hard from 50 km/h to a stop away from the group and stands for 3 min with the app
   open: A sees "Are you OK? You stopped suddenly"; the lead sees nothing. A taps I'm OK. Repeat without answering:
   the lead gets "Possible incident ... did not answer Are you OK" about 3.5 min after the stop.
9. **Silent after stop**: A brakes hard, then switches to airplane mode within 5 s. With B within 5 km: the lead
   gets "No signal from A after a sudden stop" after ~2 min. Repeat with everyone else 6+ km away: after 10 min,
   with "may have no network".
10. **Dead zone**: lead rides through a known no-network stretch first; a rider follows 5 min later. The lead's
    card should come after 6+ min and say "That stretch has no network".
