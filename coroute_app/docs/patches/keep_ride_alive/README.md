# Patch: keep the ride alive when CoRoute is swiped away (v3.57.4)

NOT applied to android/ (Kotlin cannot be compiled in the cloud workspace). Apply on a branch, build, and run
the device tests below before merging. The Dart side is already in the app and is inert without this patch
(`RideKeepAlive.set` gets a MissingPluginException and `engineKept` stays false).

## What it changes
| File | Change |
|---|---|
| `RideKeepAlive.kt` (new) | Copy to `android/app/src/main/kotlin/space/devmonks/coroute_app/`. Owns the process's single FlutterEngine, the "ride is live" flag (`coroute/ride_keepalive`: `set {on}`, `state`), and every channel that works without a screen. |
| `MainActivity.kt` | Replace the class with this version: `provideFlutterEngine` + `shouldDestroyEngineWithHost`, only Activity-bound channels created/released per attach, launch intents delivered at once when joining a running engine. |
| `RideNotification.kt.diff` | 3 small edits: constructor takes `(context, channel, activity provider)`; the lock-screen window call only when a screen is attached. |

## Why each decision
- One engine, created by `RideKeepAlive.engineFor` with the application context. `FlutterEngine(context)` registers
  the generated plugins once; `FlutterActivity.configureFlutterEngine` does not register again for a host-provided engine.
- The engine is kept ONLY while Dart says a ride is live. No ride: destroyed with the activity as today (no
  background battery cost, no behaviour change for normal use). Ride ended with no screen: destroyed 30 s later.
- Process-wide channels are registered once per engine and never re-registered (re-setting an EventChannel
  handler would orphan the active Dart listener's sink: the accelerometer could then never be stopped).
- Activity-bound channels (safety helpers, push, app lock, lock-screen cockpit, Focus mode, review, nav hand-off,
  share-in, light sensor) are released on detach; Dart already treats a missing channel as "not available".
- Two activity instances (rare: singleTop + another task): the engine is only released by the instance that
  still owns it.
- Dart: `AppLifecycleState.detached` now also means "screen closed, ride still running". ConvoyService skips the
  BYE when `RideKeepAlive.engineKept`; the gateway also withdraws a BYE when positions keep arriving (v3.57.4).

## Things to verify while building
1. `GeneratedPluginRegistrant` is NOT called twice (logcat: no "plugin already registered" warnings).
2. `geolocator` keeps delivering after the activity is gone (it binds its own service with the app context;
   our foreground service of type location is running). If it stops: pass `ForegroundNotificationConfig` is NOT
   wanted (second notification); instead confirm the stream handler survives `onDetachedFromActivity`.
3. `flutter_foreground_task` notification buttons (SOS / Leave) still launch the app into the SAME engine.
4. `app_links` invite links while the engine is headless open the app on the right screen.
5. Memory: engine + Dart heap stay (expected ~120-180 MB RSS during a ride); freed 30 s after the ride ends.

## Device test plan (Samsung One UI 6/7, Xiaomi HyperOS, Pixel; two phones A and B in one ride)
| # | Step | Expected |
|---|---|---|
| 1 | A in a live ride, swipe CoRoute out of Recents | B keeps seeing A move every 1-2 s for 15 min; A's ride notification keeps updating |
| 2 | With A's screen closed: developer test alarm / drop test rig | Crash alarm rings and shows over the lock screen; "I'm OK" works |
| 3 | With A's screen closed, airplane mode 2 min, then back | A reconnects by itself; B sees the gap filled |
| 4 | Reopen CoRoute on A | Same ride, cockpit at once (no splash/login), ONE socket on the gateway (admin > sessions), one notification |
| 5 | A taps SOS on the ride notification while the screen is closed | App opens on the hold-to-send screen |
| 6 | Host ends the ride while A's screen is closed | A's service and notification stop within seconds; 30 s later the process has no engine (`adb shell dumpsys meminfo space.devmonks.coroute_app` drops) |
| 7 | No ride: swipe away | Process/engine go away as before; cold start unchanged; launch from a push opens the right screen |
| 8 | Samsung "Close all" during a ride | Same as 1 (process survives through the foreground service). If Samsung force-kills the process ("Deep sleeping apps"): the tracking watchdog cannot run either; the group sees "No signal"; on next open the "Your phone closed CoRoute" card shows |
| 9 | Without the patch (control) on the same phones | 60-75 s after swiping away: ride notification says "CoRoute stopped tracking this ride" and the phone rings once (tracking watchdog); B's lead sees "CoRoute was closed on A's phone" |
| 10 | Sign out while the screen is closed is impossible; sign out with screen open during a ride | Ride left, engine released as in 6 |
