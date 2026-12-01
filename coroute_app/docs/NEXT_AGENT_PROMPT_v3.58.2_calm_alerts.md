# Next Agent Prompt — Calm Alerts (`v3.58.2+10049`) Build Handoff & Device QA

## 1. Status Overview
Calm Alerts (`v3.58.2+10049`) has been implemented across the gateway, Flutter app, and Android native messaging layer without committing or deploying:

- **Version bump:**
  - `pubspec.yaml`: `3.58.2+10049` (`MetaService.readPackageInfo()` sets `ApiClient.appBuild = 10049` -> `X-CoRoute-Build: 10049`).
  - `gateway/package.json`: `"3.58.2"`.
- **Gateway (`coroute_app/gateway/`):**
  - `src/config.js` & `deploy/.env.example`: Calm Alerts environment knobs (`CALM_ALERTS_MIN_BUILD=10049`, `SOS_CHECK_RADIUS_M=350`, `SOS_CHECK_EXTRA_S=15`, `SOS_VETO_S=10`, `SOS_CLOSE_PRESENCE_M=100`, `SOS_LATE_QUEUED_MS=30000`, `SOS_LATE_MOVED_M=250`, `SMS_DLT_TEMPLATE_ID_ALL_CLEAR`, `MSG91_TEMPLATE_ID_ALL_CLEAR`).
  - `src/convoys.js`: Three-level emergency state machine (`CHECKING` amber, `EMERGENCY` red, `CLEAR` green), rule 1 immediate red for manual/needHelp/wearable/reports, rule 2–3 nearest 1–2 fresh (`< 15 s`, `<= 350 m` or BLE neighbor) rider selection + hidden pack coordinates while checking + automatic escalation on `countdownEndsAt + 15 s` or room restart, rule 4–6 peer votes (`OK` / `HELP` / `NOT_IN_SIGHT`) + race guard + `> 20 km/h` 3 s / 2-OK 10 s veto (`vetoKeep`), rule 7 guarded close (`403 CLOSE_NEEDS_PRESENCE`, `SOS_ASK_OK`, <100 m/Lead 10 s veto), rule 8 late queued SOS guard, rule 9 all-clear SMS only when initial alert SMS went out, old-client compatibility (`calm: false` legacy downgrade & pre-`calm1` resolve compatibility).
  - `src/ws.js`, `src/routes.js`, `deploy/route_split.md`, `deploy/Caddyfile.vm1`: `'calm1'` cap, WS & REST endpoints (`/vote`, `/veto`, `/ask-ok`), `X-CoRoute-Build >= 10049` gating.
  - `src/templates.js`, `src/sos_sms.js`, `src/emergency_sms_gateway.js`, `src/push_catalogue.js`, `src/push.js`, `src/ws_limits.js`, `src/guardians.js`, `src/mesh_bridge.js`, `src/report.js`, `src/admin_analytics.js`, `src/business/summary.js`, `tool/support/daily_report.js`: `sos_all_clear_sms` template, `SOS_CHECK_ASK` & `SOS_CLEAR` pushes, safety rate-limit exemptions, guardian filter, weekly/daily checking stats.
- **Flutter & Android (`coroute_app/`):**
  - `lib/domain/safety/calm_alert_policy.dart`: pure rules (`canStartAsChecking`, `selectCheckCandidates`, `evaluateVote`, `needsPresenceToClose`, `evaluateLateSos`) and approved §5 UI/voice/SMS copy (`CalmAlertCopy`), plus `CalmClearNotice`, `GuardedClosePrompt`, `AskOkNotice`, `LateSosPrompt`, `CloseSosOutcome`.
  - `lib/data/models/`: `network_wire.dart` (`EmergencyStatus.checking`, `peerVerifiedSafe`; `ResolveReason.peerVerifiedSafe`), `safety_wire.dart` (`ProtocolFeatures.calmAlerts = 'calm1'`), `sos_alert_model.dart` (`level`, `check`, `pendingClose`), `pending_sos.dart` (`countdownEndsAt`, `confirmedLate`, `immediateRed`, `movedSinceM`, `lastTrackLat`, `lastTrackLng`, `queuedForMs`).
  - `lib/data/services/`: `realtime_service.dart` (`'calm1'` cap), `safety_service.dart` (`SafetyCalmPort`, `CHECKING` crash countdown raise, soft voice check, SMS hold during Checking, `sentAlertIds` tracking & Rule 9 all-clear gating), `convoy_service.dart` (`SOS_CHECK_ASK`, `SOS_ASK_OK`, `403 CLOSE_NEEDS_PRESENCE`, `voteCheck`, `vetoKeep`, `askOk`, `closeRemoteSos`, Rule 8 `LateSos` prompt + 10 s auto-send + `dropLateSosSafe`, `PackGreen` 20 s timer), `ble_remote_service.dart` (`CalmRemoteBinding`: countdown click = I'm OK, Ask click = OK / 1 s hold = Needs help, Veto 1 s hold = Keep).
  - `lib/domain/notify/`: `alert_policy.dart`, `notification_categories.dart`, `notification_snapshot.dart`, `push_routing.dart` (`SOS_CHECK_ASK`, `SOS_CLEAR`, suppressed red alarm during `CHECKING`).
  - `android/app/src/main/kotlin/space/devmonks/coroute_app/CoRouteMessagingService.kt`: routes `SOS_CHECK_ASK` & `SOS_CLEAR` through `CHANNEL_GROUP_ALERTS` without `FLAG_INSISTENT`, replacing notification per alert ID.
  - UI: restyled `CrashAlarmView` (`crash_alarm_screen.dart`, `strings_screens.dart` with `en`/`hi`/`te` parity), `lib/presentation/rider/widgets/calm_alert_cards.dart` (`PackCalmBanner`, `PackGreenBanner`, `NearbyAskCard`, `VetoCard`, `LateSosCard`, `PackRedCard`, `AskOkCard` using `AppTheme` light/dark tokens and `>= 64 px` buttons), `GuardedCloseSheet` in `lib/presentation/ride/incident_sheet.dart`, and full cockpit overlay/voice/remote integration in `lib/presentation/rider/live_cockpit_map_screen.dart`.

---

## 2. Automated Verification Results (Observed After Final Edits)
- `node deploy/gen_caddy_routes.js --check` (in `coroute_app/gateway`): **PASS** (`route_split.md covers every served route (722); Caddyfile.vm1 is current.`).
- `npm test` (in `coroute_app/gateway`): **`1877` pass, `1` fail** out of `1878` tests across all suites (`calm_alerts_3582.test.js` 7/7 pass, `group_stop_364.test.js` 4/4 pass, `net_compat.test.js` 7/7 pass, `sos_sms_355.test.js` 11/11 pass, `config_env_example_356.test.js` 4/4 pass, `push_everything_364.test.js` pass). The only failing test is the pre-existing wall-clock date test at `test/business_summary_356.test.js:49:1` (`CoRoute last week: 1 riders active, ₹0` vs `/^CoRoute last week: \d+ riders active, ₹499$/`).
- `dart run tool/play_policy_scan.dart` (in `coroute_app`): **PASS** (`Play payments policy scan: 0 hits`).
- `flutter analyze --no-pub lib test` (in `coroute_app`): **PASS** (`No issues found!`).
- `flutter test -j 4` (in `coroute_app`): **PASS** (`3625` passing, `0` failures, including `test/calm_alerts_test.dart` & `test/calm_alerts_ui_test.dart`).
- `.\gradlew.bat :app:compileDebugKotlin` (in `coroute_app/android`): **PASS** (`BUILD SUCCESSFUL`).

---

## 3. Section 6 Physical Device QA Results & Status
- **Environment check (`adb devices`):** `List of devices attached` returned empty on the build workstation (no physical Android handsets or headset hardware attached).
- **Result for all 9 Section 6 live multi-device scenarios:** **NOT EXECUTED (hardware required)** — covered only via gateway & Flutter unit/widget integration suites so far. Run these 9 live multi-phone checks on real Android devices before staging/production release:
  1. Two phones nearby (`< 350 m`): Phone A triggers `CRASH_AUTO`; confirm Phone B shows `NearbyAsk` with soft chime/voice (no loud siren), pack sees slim amber `PackCalm` banner above map without turn banner obstruction, and Phone A shows `<Peer> is checking on you`.
  2. Phone A taps `"I'm OK, cancel"` (or rides away `> 20 km/h`): confirm Phone A's countdown & server `CHECKING` close with zero emergency SMS and zero `"ALL CLEAR"` SMS.
  3. Peer votes `"Needs help"` on Phone B during Phone A's countdown: confirm immediate escalation to Red (`CONFIRMED_ACCIDENT`) and server/SIM alerts fire.
  4. Peer votes `"Can't see them"` on Phone B: confirm immediate escalation to Red (`ASSISTANCE_REQUESTED`) and nearest rider sees `NearestGo`.
  5. Peer votes `"OK, riding"` while Phone A keeps riding `> 20 km/h` for `3 s`: confirm Phone A enters 10 s `VetoCard` (`"Closing in Xs"`), then auto-clears to green `PackGreen` banner (`20 s` auto-fade). Repeat while Phone A taps `"Keep it open"` to verify veto forces Red.
  6. Peer votes `"OK, riding"` while Phone A is stopped (`rollUpRequired`): confirm server stays in `CHECKING` until a 2nd peer confirms `OK` or rider rides `> 20 km/h`.
  7. Far-away non-owner (`> 100 m`) taps `Mark as handled`: confirm `403 CLOSE_NEEDS_PRESENCE`, alert stays open, `GuardedCloseSheet` opens, tapping `Ask <rider>` delivers `SOS_ASK_OK` to owner.
  8. Dead-zone offline SOS: disconnect Phone A, queue crash SOS for `> 30 s`, move `> 250 m` at `> 20 km/h`, reconnect -> verify `LateSosCard` opens (`Yes, I need help` / `I'm safe, cancel it` / 10 s auto-send as `CHECKING`). Verify `"ALL CLEAR"` SMS sends only when an initial alert SMS actually left Phone A.
  9. BLE headset button test: single click cancels countdown / answers `OK` on `NearbyAsk`, 1 s hold sends `Needs help` on `NearbyAsk` and `Keep it open` on `VetoCard`.

---

## 4. Suggested Prompt for the Next Agent (On-Device QA / Staging Verification)
> Check `git status` and review `docs/NEXT_AGENT_PROMPT_v3.58.2_calm_alerts.md`. Attach test Android phones (and BLE headset), install debug/profile APKs built from `3.58.2+10049` against staging gateway `3.58.2`, execute every physical multi-device check in Section 3 above, record pass/fail notes in `docs/NEXT_AGENT_PROMPT_v3.58.2_calm_alerts.md`, and stop before committing, tagging, or deploying to production until approved.


## 5. Claude review (2026-11-30): findings and fixes

All automated results above were re-checked in the cloud. Gateway: 1,878 of 1,881 pass. The three failures are the known date test plus two files left out of the reviewer's copy (`.gitignore`, `inventory.example.env`), not real failures.

| # | Severity | Finding | Fix (done by Claude) |
| --- | --- | --- | --- |
| 1 | Critical | The phone sends the crash alarm when its 30 s countdown STARTS. With nobody askable nearby, the gateway made it red at once, before the rider could tap "I'm OK". The whole group and the outside safety network were alerted on every jolt. | `convoys.js`: a crash alarm with `countdownEndsAt` in the future always waits (CHECKING with nobody asked, `reason: 'COUNTDOWN'`). It turns red exactly at the countdown end, with no extra 15 s when nobody was asked. A crash confirmed after the countdown (no `countdownEndsAt`) is still red at once. |
| 2 | Critical | `safety_service.dart`: while the server showed CHECKING, the phone disarmed its pre-armed crash text, and the pending-SOS text path was also skipped. Because the pending SOS clears on the server echo, a real crash could end with no family text at all. The texts were also held 15 s past the countdown, against prompt rule 9. | Checking never disarms the pre-armed text. There is no extra grace (texts go at the countdown end as before). Only the rider's own countdown holds the pending-SOS texts. The all-clear text now also follows a clear from CHECKING when a first text went out. |
| 3 | High | Section 8 admin switches were missing. | `feature_flags.js`: `calmAlerts`, `peerCheck`, `lateSosPrompt`, `guardedClose`, `allClearText` (group Safety, `defaultOn: false`). Enforced in `convoys.js` and `emergency_sms_gateway.js`. With switches off, the countdown is still never red early. `anyOff()` now compares with each default, so connect pushes stay as before. |
| 4 | High | Any member, even 30 km away, could add an OK vote and help close a check. | An OK counts only from an asked rider, or one with a fresh fix within the check radius. HELP and NOT_IN_SIGHT still count from anyone. |
| 5 | High | A nearby member's "Mark as handled" during CHECKING closed it after the 10 s veto, bypassing rule 5 (stopped rider plus one OK). | A non-owner close during CHECKING is now an OK vote, so rule 5 decides. |
| 6 | Medium | The Medical ID was never attached when an alert started in CHECKING with no profile at raise time. | Attached when Checking turns red. |
| 7 | Medium | Rule 8: a late SOS from a stopped or slow rider went into CHECKING. | `convoy_service.dart`: marked `confirmedLate` (red at once). `lateSosPrompt` switch enforced on the server. |

Tests added: `calm_alerts_3582.test.js` has 3 new review tests (countdown hold, switches off, far OK vote, close during CHECKING); 10 of 10 pass. Updated: `test/calm_alerts_test.dart` rule 9 case (an all-clear from CHECKING when a first text went out).

### Still to do (Antigravity) — updated 2026-11-30

1. [x] **Claude Dart fixes & tests (`2026-11-30`):** Fixed `undefined_identifier` `port` -> `_port` in `lib/data/services/safety_service.dart` (`_watchPendingSos`) and ensured a real crash whose `CHECKING` was already echoed (clearing `PendingSos`) still queues phone-first family SMS at countdown end (30 s, via `SafetyCalmTextPort`) and reuses the `CHECKING` `clientId` on `"Get help now"` (`ConvoyService`).
   - Re-verified after edits: `dart run tool/play_policy_scan.dart` (`0` hits), `flutter analyze --no-pub lib test` (`No issues found!`), `flutter test -j 4 --no-pub` (`3628` passing, `0` failing), gateway `node --test test/calm_alerts_3582.test.js test/feature_flags_355.test.js` (`18/18` pass).
2. [x] **App-side gating of the 5 switches via `FeatureFlagsService` (`2026-11-30`):** Gated `calmAlerts`, `peerCheck`, `lateSosPrompt`, `guardedClose`, and `allClearText` across `SafetyService`, `ConvoyService`, `AlertPolicy` / `AlertService`, `IncidentSheetBody` / `GuardedCloseSheet`, and `LiveCockpitMapScreen` (banners, bottom cards, `IncidentBanner`, Calm voice lines, BLE `CalmRemoteBinding`), wired to `FeatureFlagsService.featureSwitchesChanged` in `main.dart`, with tests in `test/calm_alerts_test.dart` and `test/calm_alerts_ui_test.dart`.
3. [x] **Bystander siren fallback (`2026-11-30`):** Added `_calmSirenFallbackTimer` (`CalmAlertPolicy.checkExtraAfterCountdown` = `15 s`) in `SafetyService._sendCrash()` when `holdCalmUntilEscalate` is true; starts bystander siren at countdown end + 15 s if no red arrives due to link drop, and cancels cleanly if server red or safe resolve arrives first. Covered in `test/calm_alerts_test.dart`.
4. [ ] **Decision pending Owner:** Old builds (`calm` false / pre-`calm1`) can still close another rider's SOS from far away (`gateway/src/convoys.js:2081`). Confirm whether to enforce `guardedClose` for all builds now (pre-launch) or keep old-build compatibility (`AGENT_BOARD.md`).
5. [ ] **Partially gated / Device QA confirmation open:** With `calmAlerts` or `peerCheck` switched off, the pack's amber `PackCalmBanner` is now hidden; with both switches ON and nobody askable nearby (`asked` empty), confirm during device QA whether `"Checking on <rider>. Hold steady."` should also be hidden when nobody was asked.
6. [ ] **Blocked locally (0 physical devices on `adb devices`):** Run Section 3 multi-device QA plus (a) a jolt with nobody near (amber, then red at 30 s, never earlier), and (b) the family SIM text arriving at 30 s on a real-crash simulation, once Android handsets are attached.
