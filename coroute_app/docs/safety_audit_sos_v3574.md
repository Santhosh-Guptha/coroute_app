# Safety audit S1 (v3.57.4): the SOS pipeline and safety notifications

Scope: an SOS from the press (or crash alarm) to the group, the emergency contacts and back to "closed";
and how the other riders are alarmed. Method: adversarial code review of the real paths, defects fixed with
tests. Crash / rider-down detection is S2, ride survivability (service, location, dead zones) is S3.

Status words used below
- **fixed + test**: a defect found in this audit, fixed, with a new test that runs in the cloud.
- **verified (test run)**: existing behaviour, its existing test was run again in this audit and passes.
- **reviewed**: the code path was read end to end and no defect found; its tests are widget tests that
  need the Flutter SDK (`flutter test`), so they were NOT run here.
- **device**: can only be proven on a phone (protocol at the end).
- **gap**: not solved; the reason is given.

## 1. Defects found and fixed

| # | Severity | Defect | Fix | Proof |
|---|---|---|---|---|
| D1 | High | **A group SOS could reach nobody's phone without anyone knowing.** The push (GROUP_SOS) skips every rider whose socket "looks open" on the server. A phone that just lost signal, switched Wi-Fi/4G, or whose app was frozen or killed by the phone maker keeps looking open for up to a minute. Such a rider got neither the socket alarm nor the push. | Delivery receipts (`gateway/src/sos_receipts.js`, app `SOS_SEEN`): a phone that really raised the alarm confirms it. 8 s after the raise every rider who has not confirmed or answered is pushed as well, open socket or not (same push id, so nobody is pushed twice). 45 s after the raise with nobody confirmed: one more push that rings again. Older apps keep the old behaviour. | `gateway/test/sos_receipts_3574.test.js` (4 tests) |
| D2 | High | **The rider in trouble could not tell whether anyone had the alarm.** "SOS sent to your group" only meant the server stored it. | The SOS sheet shows "Alarm reached 2 of 4 riders"; with nobody after 45 s: "No rider has confirmed yet. Call 112 or your emergency contact now." (`SosReceiptNote`, `EmergencySosSheet.receiptNoteOf`). | `test/safety_audit_sos_3574_test.dart` |
| D3 | High | **A cancelled SOS could stay open for the group.** "I am safe" pressed while the SOS still showed "sending" dropped it on the phone only. When its frame (or the HTTP copy) had already reached the server, the alert stayed open: the group kept its alarm for a rider who said they were fine, until someone closed it by hand. | The phone remembers the cancel (clientId + reason, 24 h, survives a restart). The moment the server shows that alert (ALERT echo or the SNAPSHOT after a reconnect) it is closed with the same reason (`CancelledSosMemory`, `ConvoyService._closeIfCancelledBefore`). | `test/safety_audit_sos_3574_test.dart` (logic); wiring analyzed, needs `flutter test` + device step 4 |
| D4 | Medium | **Emergency texts could send people to an old position as if it were current.** The text carried the SOS time next to a position that might be many minutes old (GPS lost in a tunnel, ghat or building). | A position taken 3 min or more before the SOS is labelled: "Position from 14:02." (all three text forms; `SmsText.positionAgeNote`). | `test/safety_audit_sos_3574_test.dart` |
| D5 | Medium | **A group SOS that arrived while the app was not running rang once.** The in-app alarm repeats until the rider looks; the push notification did not. | The native SOS notification is insistent too (`CoRouteMessagingService.kt`, 3 lines: `FLAG_INSISTENT`, raise only, never the close). | Kotlin, not compiled here: **device** step 2 |
| D6 | Medium | **A rider who muted the "SOS alerts" channel in Android settings was never told.** The pre-ride check only looked at the app-level notification permission. | The phone check reads the channels: "SOS alert sound" row, critical when turned off, "Open settings" (`SafetyChannelCheck`, `DeviceDiagnosticService._safetyChannels`). | `test/safety_audit_sos_3574_test.dart` (logic); row needs `flutter test` + device step 7 |
| D7 | Low | With D1 one alert could show twice (in-app alarm + its push copy). | The app removes the push copy of an alert it is already alarming for (`SosPushTwin`, `AlertService._reconcile`, `PushRouterHost._onForeground`); the id is computed like the native side. | `test/safety_audit_sos_3574_test.dart` |

No change weakens an existing path: the ALERT, the first push, the emergency texts, the SOS resend and the
end-of-ride guard are untouched. Everything new is additive and off for older apps / gateways
(capability `seen1`).

## 2. Scenario matrix

### Raising an SOS
| Scenario | Code path | Status |
|---|---|---|
| Manual SOS in a group ride | `SafetyService.triggerManualSos` -> `ConvoyService._raise` (kept on disk, socket frame + HTTP lane, resent until the echo) -> gateway `_storeAlert` (room first, store on the SAFETY database lane, push) | verified (test run): gateway `sos.test`, `safety_sos`, `safety_fast_sos_http_357`, `sos_latency_361`, `rt8_sos_probe` |
| Solo ride (offline solo) | `_raiseSoloSos` -> emergency texts from the SIM, messages app when not allowed | reviewed |
| No ride at all (Home, planned trip not started, "Older plan") | `triggerManualSos` -> `raiseSos` answers notInConvoy -> `_raiseSoloSos` (10 s grace, retried texts) | reviewed (v3.64 C12) + device step 5 |
| Paused ride | same as a group ride (the room exists while paused); gateway accepts SOS in PAUSED | verified (test run): gateway `ride_lifecycle_364` (SOS while paused), `safety_sos` |
| While joining (not in the room yet) | no active group and no unconfirmed ride -> notInConvoy -> contacts are texted; restarted mid-ride in a dead zone -> queued for that ride + HTTP lane | reviewed |
| No network, then network back | pending SOS on disk; `_sendPendingSos` after SNAPSHOT / reconnect; emergency texts go from the SIM meanwhile | reviewed; texts verified (test run) `emergency_texts_357` (22) |
| Server answers 429 / 5xx / slow | gateway: alert goes to the room first, store raced against `SOS_STORE_WAIT_MS`, unsaved alerts stored again on the phone's resend; `alerts`, `sos_sms`, `safety_audit`, `emergency_outbox` are on the SAFETY lane (never queued behind other work, 4 retries) | verified (test run): `server_reliability_3573`, `sos.test` |
| Duplicate sends (socket + HTTP + resends) | one alert per (rider, clientId) on the gateway; the app drops the pending SOS only on the echo | verified (test run): `safety_fast_sos_http_357`, `sos_push_medical_362` (resend = no second push) |
| Socket reconnecting while raising | frame fails -> stays pending; HTTP lane fires at once; resent after the SNAPSHOT and on the 10 s tick | reviewed |
| App killed during the 10 s text grace / right after send | pending SOS on disk (reloaded at start); texts wait in the native queue which survives the app (EmergencyTexts.kt) | reviewed; **device** step 6 |
| Phone reboots mid-SOS | pending SOS and text ledger are in SharedPreferences; reloaded at next start; cleared when the server says there is no ride | reviewed; **device** step 6 |
| Two riders SOS at once | separate alerts and keys; each has its own receipts and push id | verified (test run): `sos_receipts_3574` (second SOS in the same ride) |
| SOS + crash alarm together | a crash raise upgrades the pending manual SOS (same clientId, never downgraded) | reviewed |
| Lock-screen notification action, BLE helmet button | `BackgroundService` button -> `_onNotificationButton` -> same raise path | reviewed; **device** |
| Power button | not possible on Android (apps cannot read it); documented, Android's own Emergency SOS recommended | gap (platform) |

### Cancelling and closing
| Scenario | Code path | Status |
|---|---|---|
| False alarm before texts went (inside the grace) | `noteMySosClosed` -> `_closeTexts`: queued texts cancelled, no "safe now" | verified (test run): `emergency_texts_357` |
| False alarm after texts went | "safe now" to the same contacts, retried | verified (test run): `emergency_texts_357` |
| Cancel while the SOS still shows "sending" (D3) | remembered; closed when the server shows it | fixed + test |
| Resolved by the rider / host / admin / system | `resolveSosAlert` kept until ALERT_RESOLVED; gateway `resolveSos`; my contacts hear "safe now" when someone else closes my SOS | verified (test run): gateway `safety_sos`, `trip_end_alert_resolve_364` |
| Ride ends with an open SOS | host blocked (409 OPEN_EMERGENCY); system / admin end closes with RIDE_ENDED | verified (test run): `trip_end_alert_resolve_364` |

### Emergency texts (the phone's own SIM, no third-party product)
| Scenario | Code path | Status |
|---|---|---|
| Permission denied / no telephony | messages app with the text filled in; recorded as untexted so no stray "safe now" | verified (test run): `emergency_texts_357` |
| Retries in a dead zone (8 tries, about 2 h), failure codes | native queue + `EmergencyTextPolicy.retryDelaysMs` | verified (test run): `emergency_texts_357`; airplane-mode timing **device** step 6 |
| Multi-part texts, non-ASCII names | `SmsText.parts`, `EmergencyTexts.clean` | verified (test run): `sms_fallback_test` (14), `emergency_texts_357` |
| Dual SIM / no SIM / SIM without credit | native `SmsManager` default subscription; failure code shown on the sheet | **device** step 6 |
| Position in the text is old (D4) | "Position from HH:MM." | fixed + test |
| Position age unknown | when the SOS carries the ride's last shared position instead of this phone's last GPS fix, the age is not known and nothing is claimed | gap (small): needs the fix time carried in the pending SOS |
| Medical ID | never in a text or a push; sent to the group inside the ALERT only while it is open | verified (test run): `sos_push_medical_362` |
| Battery 5 % text, missed check-in text | their own incident kinds (`B`, `C`); skipped while an SOS is open; never close an SOS | verified (test run): `emergency_texts_357`, `safety_realworld_364` |
| Server SMS provider | not configured on purpose: the phone sends. `/api/health` shows `serverSms: phone_only` | verified (test run): `server_reliability_3573` |

### How the other riders are alarmed
| Scenario | Code path | Status |
|---|---|---|
| App open or in the background with a live link | socket ALERT -> `AlertService`: SOS channel (alarm sound, bypasses Do Not Disturb), insistent, full-screen where allowed, spoken, music paused | reviewed; **device** step 1 |
| Socket and push for the same alert | one alarm: push copy removed when the app shows it (D7); push de-dup per rider and event on both servers | fixed + test; `server_reliability_3573` |
| Socket only looks open (D1) | fallback push at 8 s, re-alert at 45 s | fixed + test |
| App not running (killed, Doze) | high-priority FCM data message -> native notification on the SOS channel, now insistent (D5). No Dart code runs, so there is no in-app alarm until the rider opens it | **device** step 2 |
| Full-screen on the lock screen (Android 14) | `USE_FULL_SCREEN_INTENT` is declared; the phone check has an "Alarm on lock screen" row; without it Android shows a heads-up instead. The push notification of a closed app does not take the full screen (kept as a sounding notification) | reviewed; **device** step 2 |
| Do Not Disturb / CoRoute Focus mode | SOS channel uses the alarm stream and bypasses DND; Focus mode allows alarms | **device** step 3 |
| Quiet hours, muted categories, push switch | GROUP_SOS is on the urgent path: skips preferences, quiet hours, throttle and the admin switch | verified (test run): `sos_push_medical_362`, `push_everything_364` |
| A new SOS is never dropped as a repeat | push id per alert; `AlertRepeatGate` always rings for the SOS channel | verified (test run): `alert_logic_speed_364` |
| Who knows / who is coming | receipts ("reached N of M") + existing answers (I'm going / I'm with them) + responder lifecycle | fixed + test (receipts); answers verified (test run) `safety_sos` |
| Nobody acknowledges | re-alert push at 45 s; the rider's sheet says to call 112 / the contact; the contacts were texted at the start anyway | fixed + test |
| Safety channel muted by the rider (D6) | phone check row | fixed + test (logic) |
| Text of the alarm | first name + ride name only on the lock screen (never a place or medical data); distance and actions in the app | verified (test run): `sos_push_medical_362` |
| One rider flooding the group | at most 6 SOS pushes per rider per 10 min (v3.62); the socket alarm and texts are never limited; the fallback respects the cap | verified (test run): `sos_receipts_3574` |

## 3. What is still open (honest list)

1. **Closed app = notification, not the full alarm.** With the app killed the rider gets a repeating alarm
   notification, not the full-screen in-app alarm, and their phone cannot confirm (so it is counted as
   "not confirmed"). Running the alarm natively without Flutter needs a native alarm service; not built.
2. **Receipts live in memory on one server.** A gateway restart inside the first 45 s of an SOS loses the
   fallback timers (the ALERT, first push and texts are not affected).
3. **"No rider has confirmed" is shown, not spoken,** and no extra text goes to the contacts for it (they were
   already texted at the start).
4. **Position age** is only known for this phone's own GPS fix (see the texts table).
5. **iOS** is not covered by this audit (no critical-alert entitlement; time-sensitive only).
6. **Another fork's compile error** at the time of writing: `test/permission_revocation_safety_test.dart:51`
   (`FakeConvoyService.onLocationRevoked` no longer matches `ConvoyService.onLocationRevoked({String reason})`).
   Not from this audit; it must be fixed before `flutter test`.

## 4. Files

Gateway: `src/sos_receipts.js` (new), `src/ws.js` (feature `seen1`, message `SOS_SEEN`), `src/app.js` (wiring),
`deploy/.env.example` (`SOS_SEEN_FALLBACK_MS`, `SOS_UNSEEN_REALERT_MS`), `test/sos_receipts_3574.test.js` (new).

App: new `lib/domain/safety/cancelled_sos.dart`, `lib/domain/safety/sos_receipt_note.dart`,
`lib/domain/notify/sos_push_twin.dart`, `lib/domain/notify/safety_channel_check.dart`,
`test/safety_audit_sos_3574_test.dart`; edited `lib/data/services/convoy_service.dart`,
`realtime_service.dart`, `alert_service.dart`, `safety_service.dart`, `device_diagnostic_service.dart`,
`lib/data/models/safety_wire.dart`, `device_diagnostic_report.dart`, `lib/domain/safety/sms_plan.dart`,
`emergency_texts.dart`, `lib/presentation/widgets/emergency_sos_sheet.dart`, `push_router_host.dart`,
`lib/presentation/diagnostics/pre_ride_phone_check_screen.dart`.

Native (NOT compiled here, release agent must build): `CoRouteMessagingService.kt`, 3 lines in
`showNotification` (insistent flag for GROUP_SOS).

Checks run here: `dart analyze lib test` clean for every file of this audit; pure tests
`safety_audit_sos_3574` 11/11, `emergency_texts_357` 22/22, `safety_realworld_364` 12/12, `sms_fallback` 14/14,
(stub runner) `alert_logic_speed_364` 9/9, `group_safety_355` 19/19; gateway `sos_receipts_3574` 4/4 and the
SOS / push / reliability suites listed above. NOT run: `flutter test` (widget tests: `sos_queue_test`,
`convoy_network_test`, `incident_ui_test`, `sos_sms_text_356_test`, alert service tests), and the full gateway
suite (the parent runs it).

## 5. Device test protocol (3 phones A, B, C in one ride; a consenting test contact)

1. **Alarm, app open / background.** B raises SOS. A (app open) and C (screen off, app in background): alarm
   sound repeats until looked at, spoken line, music pauses. B's sheet: "Alarm reached all 2 riders."
2. **App killed.** Force-stop CoRoute on C (or swipe away on a phone that kills it). B raises SOS. C gets the
   "SOS alerts" notification on the lock screen and it keeps sounding until C opens the shade. B's sheet shows
   "Alarm reached 1 of 2 riders". C opens the app: the in-app alarm takes over and only one SOS notification
   remains. B closes the SOS: C's notification changes to "SOS is closed".
3. **Do Not Disturb / Focus.** Phone DND on, then CoRoute Focus mode on, on A: the SOS still sounds.
4. **Cancel while sending (D3).** B: airplane mode, raise SOS, wait 15 s (texts go from the SIM if allowed),
   airplane mode off and within 2 s tap "False alarm". A and C must not keep an open SOS: if the alarm shows,
   it closes by itself within seconds. Repeat with the cancel pressed while still offline, then go online.
5. **No ride.** From Home hold SOS, "Send SOS to <contact>": the contact gets the text after the 10 s grace;
   "False alarm" inside 10 s sends nothing.
6. **Texts.** In a ride, airplane mode, raise SOS, force-stop the app, wait 20 min, airplane mode off: the text
   goes within seconds. Check the text says "Position from HH:MM." when GPS was off for 5 min before the SOS
   (turn Location off, wait, raise). Dual-SIM phone and a SIM without credit: the sheet shows the failure and
   offers the messages app.
7. **Muted channel.** Android settings > CoRoute > Notifications > turn "SOS alerts" off. Pre-ride phone
   check shows "SOS alert sound: ... turned off" in red with Open settings. Turn it on: the row is green.
8. **Nobody answers.** A and C in airplane mode. B raises SOS on mobile data: after 45 s B's sheet shows
   "No rider has confirmed yet. Call 112 or your emergency contact now." A and C back online: they get the
   alarm (push or socket) and B's count goes up.
9. **Old app.** A stays on the previous build: it gets the alarm exactly as before and is not pushed twice.
