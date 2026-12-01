package space.devmonks.coroute_app

import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Channels that need this Activity (created on attach, released on detach). Everything that works without
    // a screen lives in RideKeepAlive (one set per engine).
    private var ambient: AmbientLightStream? = null
    private var pushChannel: PushChannel? = null
    private var appSecurity: AppSecurityChannel? = null
    private var rideWindow: RideWindowChannel? = null
    private var focusMode: FocusModeChannel? = null // v3.64 Focus mode (FocusModeChannel.kt)

    /** True when this activity started the Dart code (cold start); false when it joined a running engine. */
    private var startedDart = true

    // v3.57.4: one engine for the process (RideKeepAlive.kt). During a live ride it outlives this activity,
    // so swiping CoRoute away closes the screen, not the ride.
    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val (engine, created) = RideKeepAlive.engineFor(context)
        startedDart = created
        return engine
    }

    /** Decided in cleanUpFlutterEngine (which FlutterActivity calls first on detach). */
    private var destroyEngineOnDetach: Boolean? = null

    override fun shouldDestroyEngineWithHost(): Boolean = destroyEngineOnDetach ?: !RideKeepAlive.rideLive

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RideKeepAlive.onActivityAttached(this)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val light = AmbientLightStream(applicationContext)
        ambient = light
        EventChannel(messenger, "coroute/ambient_light").setStreamHandler(light)

        // Device helpers for the lock-screen alarm and the brand battery guide.
        MethodChannel(messenger, "coroute/safety").setMethodCallHandler(SafetyChannel(this))

        // 3.55 push notifications (FCM): token, foreground messages, tapped notifications.
        val pushMethods = MethodChannel(messenger, "coroute/push")
        val push = PushChannel(this, pushMethods)
        push.register()
        pushChannel = push
        pushMethods.setMethodCallHandler(push)

        // 3.55 "Rate CoRoute": Google Play in-app review card (InAppReviewChannel.kt).
        MethodChannel(messenger, "coroute/in_app_review").setMethodCallHandler(InAppReviewChannel(this))

        // 3.56 "Share to CoRoute": text shared from a maps app (ShareInActivity.kt).
        ShareIn.register(MethodChannel(messenger, "coroute/share_in"))

        // 3.55 "Navigate in Google Maps / Mappls": installed check and package-targeted links.
        MethodChannel(messenger, "coroute/nav_handoff").setMethodCallHandler(NavHandoffChannel(this))

        // Round 4: FLAG_SECURE on sensitive screens, fingerprint / screen-lock app lock, Medical ID (AppSecurityChannel.kt).
        val security = AppSecurityChannel(this)
        appSecurity = security
        MethodChannel(messenger, "coroute/app_security").setMethodCallHandler(security)

        // Cockpit on the lock screen while riding + the ride screen's heat check (RideWindowChannel.kt).
        val rideWindowMethods = MethodChannel(messenger, "coroute/ride_window")
        val rideWin = RideWindowChannel(this, rideWindowMethods)
        rideWin.register()
        rideWindow = rideWin
        rideWindowMethods.setMethodCallHandler(rideWin)

        // v3.64 Focus mode: other apps' notifications silent during the ride (manual switch).
        val focus = FocusModeChannel(this)
        focusMode = focus
        MethodChannel(messenger, "coroute/focus_mode").setMethodCallHandler(focus)
        // v3.57.7 trips in the phone calendar (CalendarChannel.kt): CoRoute's own events only.
        MethodChannel(messenger, "coroute/calendar").setMethodCallHandler(CalendarChannel(this))
    }

    // The screen-lock confirmation of the app lock on Android 6-8 (AppSecurityChannel); everything else as before.
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (appSecurity?.onActivityResult(requestCode, resultCode) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // 3.55 diagnostics log: native crashes go to files/diag (merged into the app log next start).
        CrashLog.install(applicationContext)
        super.onCreate(savedInstanceState)
        if (!startedDart && RideKeepAlive.rideLive && RideKeepAlive.lockScreenCockpitWanted) {
            LockWindow.setCockpit(this, true)
        }
        // Cold start: the launch intent is kept until Dart asks (takeLaunchAction / takeLaunchMessage /
        // takeSharedText). Joining a running engine (the ride was kept alive): Dart is already listening,
        // so the intent is delivered at once (a kept one would never be asked for).
        if (savedInstanceState == null) {
            RideKeepAlive.rideNotification?.handleActivityIntent(intent, coldStart = startedDart)
            pushChannel?.handleActivityIntent(intent, coldStart = startedDart)
            ShareIn.handleActivityIntent(intent, coldStart = startedDart)
        }
        rideWindow?.checkKeyguard()
    }

    override fun onResume() {
        super.onResume()
        PushChannel.foreground = true
        CrashLog.startStallWatch() // 3.55: main-thread stalls of 5 s+ while in front (ANR-like)
        rideWindow?.noteResumed() // locked cockpit: refresh keyguard state and wake window
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        rideWindow?.checkKeyguard() // the system unlock sheet comes and goes over the window
    }

    override fun onPause() {
        PushChannel.foreground = false
        CrashLog.stopStallWatch()
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        RideKeepAlive.rideNotification?.handleActivityIntent(intent, coldStart = false)
        pushChannel?.handleActivityIntent(intent, coldStart = false)
        ShareIn.handleActivityIntent(intent, coldStart = false)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // The light sensor never outlives the screen.
        ambient?.onCancel(null)
        ambient = null
        EventChannel(messenger, "coroute/ambient_light").setStreamHandler(null)
        // v3.64: Focus mode never outlives the screen (the rider's Do Not Disturb state is put back).
        focusMode?.dispose()
        focusMode = null
        MethodChannel(messenger, "coroute/focus_mode").setMethodCallHandler(null)
        MethodChannel(messenger, "coroute/calendar").setMethodCallHandler(null)
        MethodChannel(messenger, "coroute/safety").setMethodCallHandler(null)
        pushChannel?.dispose()
        pushChannel = null
        MethodChannel(messenger, "coroute/push").setMethodCallHandler(null)
        MethodChannel(messenger, "coroute/nav_handoff").setMethodCallHandler(null)
        MethodChannel(messenger, "coroute/in_app_review").setMethodCallHandler(null)
        appSecurity?.dispose()
        appSecurity = null
        MethodChannel(messenger, "coroute/app_security").setMethodCallHandler(null)
        rideWindow?.dispose() // also takes the window off the keyguard
        rideWindow = null
        MethodChannel(messenger, "coroute/ride_window").setMethodCallHandler(null)
        ShareIn.channel?.let { ShareIn.dispose(it) }
        // No live ride: the engine goes with this activity (shouldDestroyEngineWithHost), and with it the
        // sensors, radios, speech and the ride notification (RideKeepAlive releases them). A live ride:
        // they all keep running without a screen.
        destroyEngineOnDetach = RideKeepAlive.onActivityDetached(this)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

/**
 * Ambient light in lux, for the "Light sensor" theme option. The sensor is
 * registered only while the app listens (CoRoute on screen with that option
 * chosen) and reports at most once a second, batched, to keep the phone asleep.
 */
private class AmbientLightStream(context: Context) : EventChannel.StreamHandler, SensorEventListener {
    private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val light = sensors.getDefaultSensor(Sensor.TYPE_LIGHT)
        if (light == null) {
            events.error("NO_SENSOR", "This phone has no light sensor.", null)
            return
        }
        sink = events
        sensors.registerListener(this, light, 1_000_000, 5_000_000)
    }

    override fun onCancel(arguments: Any?) {
        sensors.unregisterListener(this)
        sink = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        sink?.success(event.values[0].toDouble())
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
}
