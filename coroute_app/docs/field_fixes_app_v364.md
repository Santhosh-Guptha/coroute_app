# Field issues 21 Nov 2026: app-side causes and fixes (background, 4G, intercom, expenses)

Server-side causes (SODA 429, Caddy health on /api/health -> "no upstreams" 502 flaps, push dedup per node,
push tokens kept after logout) are handled separately (gateway). Alert logic (group stop, pause/resume, offline vs
stopped, speed smoothing) is handled separately too. This file covers the app side only.

## 1. Background tracking stops (worst on Samsung)

Where it comes from
1. **Swiping CoRoute away from Recents (or Samsung "Close all") ends tracking even though the ride notification
   stays.** All ride work (GPS stream, socket, crash detection sensors, emergency texts channel) runs in the
   MAIN Flutter isolate. The foreground service (flutter_foreground_task) only keeps the process and the
   notification; its task handler does nothing (`background_service.dart`, `_CoRouteTaskHandler`).
   `MainActivity` (android/.../MainActivity.kt:15) uses the default FlutterActivity engine, which is destroyed
   with the activity, and `cleanUpFlutterEngine` (MainActivity.kt:163) also stops the accelerometer stream,
   SMS channel, TTS, mesh and rescue channels. Result: position and crash detection stop until the rider opens
   the app again. Samsung users clear Recents often; One UI's "Sleeping apps" kills the process outright.
   -> Fix below needs native work and a device test: **"Keep the ride alive when swiped away" patch (section 5)**.
2. **A refused foreground-service start was silent and never retried** (`BackgroundService.start`,
   background_service.dart:185): Android 12+ refuses a location FGS start from the background (e.g. a ride
   restored while the app was opened from a push in the background). The ride then ran only while on screen.
   -> FIXED: logged (`fgs_start_failed` / `fgs_start_error`) and retried automatically the next time the app
   comes to the front (`_ResumeRetry`); `fgs_started` / `fgs_retry` logged.
3. **The microphone-type restart could leave the ride with no service at all** (`ensureMicrophoneType`: it
   stopped the service, then a failed restart left nothing). -> FIXED: falls back to a location-only service at
   once; `fgs_mic_restart_failed` logged.
4. Samsung battery rules (Sleeping / Deep sleeping apps, "Put unused apps to sleep", Recents lock) were only
   partly in the guide. -> FIXED: Samsung steps now include Never sleeping apps, turning off "Put unused apps to
   sleep", "Keep open" in Recents, and "don't swipe CoRoute away during a ride" (also in the generic/Motorola
   lists) (`oem_battery_guide.dart`). The guide already opens from the pre-ride checklist row and from the
   "Your phone closed CoRoute" card (closed_during_ride_card.dart).
5. Already fine: FGS types `location|microphone` (mic only when granted and in front), channel importance LOW
   (fine for FGS), wake + Wi-Fi locks, `autoRunOnMyPackageReplaced`, a restored ride restarts tracking and the
   service on next open (`ConvoyService._activate`), RideKillDetector logs `closed_during_ride` gaps.

## 2. "On 4G the app is not working properly"

Where it comes from
1. Mostly the server: during the ride the proxy answered "no upstreams available" (502) in bursts while the
   gateway struggled with SODA 429s; every app call failed at those moments (fixed on the gateway side).
2. App: a failed read was shown at once, never repeated (`ApiClient._send`). -> FIXED: a GET is repeated once
   after 600-1500 ms (jittered) on timeout, network error, or a proxy 502/503/504/429 that is not the gateway's
   own JSON answer (`lib/domain/net/http_retry_policy.dart`). Writes are never repeated blindly. The gateway's
   deliberate 503 SERVER_BUSY JSON is shown as before. Disabled under `flutter test` (fake timers).
3. App: after a Wi-Fi <-> 4G switch the live socket can be a dead connection that still looks open; it was
   noticed only by the 50 s keep-alive. -> FIXED: when an HTTP call fails on the network, `RealtimeService
   .probeLinkNow()` sends a PING; no frame back within 8 s -> reconnect at once (`probe_dead_link` logged).
   Wired in main.dart (`api.onNetworkTrouble = rt.probeLinkNow`).
4. Slow-link mode and the reconnect backoff already exist (perf round); `api_retry`, `api_timeout`,
   `api_offline` now carry the attempt number for the daily report.

## 3. Intercom works when everyone has stopped, not while riding

Where it comes from
1. **Jitter buffer too shallow for 4G at speed.** Each incoming stream got a buffer capped at 120 ms
   (`VoiceJitterBuffer`, voice_jitter.dart:50). On the move (cell handovers, radio sleep, bursts) arrival gaps of
   200-400 ms are normal, so frames arrived after their play time and were concealed or dropped: choppy or
   silent voice while moving, fine when parked. -> FIXED: `JitterProfile` (lib/domain/audio/jitter_profile.dart)
   remembers the loss of recent streams; the next stream's buffer may grow to 240 ms (3-10 % loss) or 400 ms
   (10 %+ loss), recovering slowly. `rx_stream` diag line now includes `maxDelayMs`.
2. **Hands-free (VOX) stays shut in the wind.** The gate opens only on voiced speech at least 6 dB over the
   learned noise floor (voice_cleanup.dart:336). At riding speed wind raises the floor and clips the mic, so
   speech rarely passes and nothing is sent; when stopped it works. Push-to-talk uses a soft gate and still
   sends. -> FIXED (safe step): `WindyHandsFreeDetector` notices a windy hands-free mic (35 %+ wind blocks over
   10 s) and the talk button suggests once: "Too windy for hands-free. Hold the talk button (or your helmet
   button) to talk." (`windy_hands_free` logged). A gentler gate for wind needs real recordings to tune: next step.
3. Audio focus: intercom playback uses AudioTrack via flutter_pcm_sound with no focus request, so our turn
   voice / alerts duck around it but do not stop it (no change needed). Background capture needs the FGS
   microphone type (already handled, see 1.3).
4. Next data to confirm: the RIDE_SUMMARY `icMovLost` / `icStopLost` counters from ride-end diagnostics.

## 4. Split expenses screen

Changes (`lib/presentation/expenses/expenses_screen.dart`, maths in `lib/domain/expenses/expense_split.dart`)
- One summary card on top: "You owe / You get back / All square" big and coloured, plus Spent on this ride,
  Your share, You paid.
- "Everyone": each rider's balance with their picture (PersonAvatar, opens the profile), sorted from most owed.
- Expenses list: an icon per kind (fuel, food, toll, stay, parking, repair), "your share" on each row, a real
  empty state.
- Add/edit: split Equally, by Amounts, or by **Shares** (e.g. 2 : 1 : 1, steppers 0-9) - sent to the gateway as
  custom amounts with every paisa given out (`weightedShares`, largest remainder). No gateway change.
- "Paid back" button renamed "Mark settled". No currency symbol or payment words (Play payments scan); the
  "CoRoute does not send or collect money" line stays.

## 5. Patch to apply and device-test: keep the ride alive when CoRoute is swiped away

Not applied in this round because it changes app start-up natively and cannot be compiled here. Apply on a
branch, build, and run the device tests below before release.

MainActivity.kt:
```kotlin
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

companion object { const val ENGINE_ID = "coroute_main" }

// One engine for the whole process: swiping the app away closes the screen, not the ride.
override fun provideFlutterEngine(context: Context): FlutterEngine? {
    FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
    val engine = FlutterEngine(context.applicationContext)
    engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
    return engine
}
override fun shouldDestroyEngineWithHost(): Boolean = false
```
and in `configureFlutterEngine` / `cleanUpFlutterEngine`:
- Channels built on `applicationContext` (AccelStream, SmsChannel, TtsChannel, PhoneCallChannel, VoiceCodec,
  RescueBeacon, MeshBle, AmbientLight) become process-wide singletons created once (companion object), set
  again on each attach (same instance, so an EventChannel keeps its Dart listener), and are NOT disposed in
  `cleanUpFlutterEngine` while the engine lives (crash detection and emergency texts keep running headless).
- Activity-bound channels (SafetyChannel(this), RideNotification(this), PushChannel(this), AppSecurity,
  RideWindow, FocusMode, NavHandoff, InAppReview) are disposed on detach as today and re-created on attach;
  Dart callers already catch MissingPluginException while headless.
- SmsChannel already holds the activity weakly; keep that.
Device tests: live ride on Samsung (One UI 6/7) and one Xiaomi -> swipe CoRoute away -> second phone keeps
seeing positions every 1-2 s for 10 min; shake test (developer test alarm) still opens the alarm; reopen the app
-> same ride, no duplicate socket (gateway shows one session), no duplicate notification; end ride -> service
stops; cold start without a ride unchanged.

## What the release agent must run
- `flutter analyze` (or `dart analyze lib test`) - nothing here was analyzed (no Dart SDK in the cloud).
- `tool/pure_dart_test/run.sh test/rider_field_fixes_364_test.dart`.
- `flutter test` for: trip_planning_lite_363_test, crash_alarm_screen_test (OEM guide steps), intercom tests
  (voice_jitter_r8_test and intercom service tests), api client / failover tests (retries are off under
  FLUTTER_TEST), realtime tests.
- Play payments scan.

## Device QA
- Samsung: Settings > Battery > Background usage limits: CoRoute in Sleeping apps -> start a ride -> the
  pre-ride checklist shows the battery row; the guide lists Never sleeping apps / Keep open steps; Open settings
  opens the Samsung battery page.
- Start a ride from a push while the app is in the background (Android 12+): if the service is refused, the log
  shows `fgs_start_failed`, and bringing the app to the front starts it (`fgs_retry ok=true`).
- 4G: during a ride switch Wi-Fi off/on: the socket reconnects within ~10 s (`probe_dead_link` then connect);
  airplane-mode blips during reads recover without an error toast.
- Intercom at 40-60 km/h on 4G: speech stays intelligible (rx_stream maxDelayMs grows to 240/400 when lossy);
  hands-free in wind shows the push-to-talk hint once.
- Expenses: add Fuel 1,000 split by shares 2:1:1 -> 500 / 250 / 250; summary shows You get back; Mark settled
  moves the row to Paid back; pictures open profiles.
