package space.devmonks.coroute_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * v3.57.4 "keep the ride alive when CoRoute is swiped away" (docs/safety_audit_survivability_v3574.md).
 *
 * Before: the app's Flutter engine belonged to MainActivity. Swiping CoRoute out of Recents (or the phone's
 * "Close all") destroyed the engine: GPS, the group link, crash detection and emergency texts stopped while the
 * ride notification of the foreground service stayed up.
 *
 * Now: ONE engine per process, owned here. MainActivity attaches to it (provideFlutterEngine) and
 *  - while a ride is live ([rideLive], set from Dart over "coroute/ride_keepalive") the engine is NOT destroyed
 *    with the activity: the Dart code keeps running without a screen, inside the process that the foreground
 *    service keeps alive;
 *  - with no live ride the engine is destroyed with the activity exactly as before.
 *
 * Channels that need no Activity (sensors, emergency texts, speech, call state, voice codec, rescue beacon,
 * offline link, the ride notification) are created ONCE per engine here, so they keep working without a
 * screen. Channels that need the Activity stay in MainActivity and come and go with it.
 */
object RideKeepAlive {
    const val CHANNEL = "coroute/ride_keepalive"

    /** How long after "ride over" a screenless engine is kept (Dart finishes saving the ride). */
    private const val DESTROY_AFTER_MS = 30_000L

    @Volatile var engine: FlutterEngine? = null
        private set

    /** A ride is live: the engine outlives the activity. Main thread only. */
    var rideLive: Boolean = false
        private set

    /** True while Dart wants the cockpit shown over the keyguard for the active ride. */
    @Volatile var lockScreenCockpitWanted: Boolean = false

    /** The activity currently attached to the engine (weak), or none. */
    private var activityRef: WeakReference<Activity>? = null
    val activity: Activity? get() = activityRef?.get()

    private val main = Handler(Looper.getMainLooper())
    private val destroyLater = Runnable { destroyIfIdle() }
    private var appContext: Context? = null

    private fun stopForegroundServiceIfIdle(context: Context?) {
        if (rideLive || context == null) return
        try {
            val cls = Class.forName("com.pravera.flutter_foreground_task.service.ForegroundService")
            context.stopService(Intent(context, cls))
        } catch (_: Exception) {}
    }

    // Process-wide channel objects (one set per engine).
    private var accel: AccelStream? = null
    private var sms: SmsChannel? = null
    private var tts: TtsChannel? = null
    private var phoneCall: PhoneCallChannel? = null
    private var voiceCodec: VoiceCodecChannel? = null
    private var speech: SpeechChannel? = null
    private var rescue: RescueBeaconChannel? = null
    private var mesh: MeshBleChannel? = null
    private var directVoice: DirectVoiceChannel? = null
    var rideNotification: RideNotification? = null
        private set

    /**
     * The process's engine; created (and the Dart entrypoint started) on first use.
     * @return the engine and whether it was created by this call (a cold start for Dart).
     */
    fun engineFor(context: Context): Pair<FlutterEngine, Boolean> {
        val app = context.applicationContext
        appContext = app
        engine?.let { return Pair(it, false) }
        // FlutterEngine(context) registers the generated plugins itself (FlutterActivity does not do it
        // for an engine the host provides).
        val e = FlutterEngine(app)
        registerProcessChannels(e, app)
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = e
        return Pair(e, true)
    }

    fun onActivityAttached(a: Activity) {
        activityRef = WeakReference(a)
        main.removeCallbacks(destroyLater)
    }

    /**
     * The activity is going away. @return true when the engine must be destroyed with it (no live ride);
     * the process-wide channels are then released here and MainActivity lets FlutterActivity destroy the engine.
     */
    fun onActivityDetached(a: Activity): Boolean {
        val current = activityRef?.get()
        // Another instance of the screen already took the engine over: this one leaves it alone.
        if (current != null && current !== a) return false
        activityRef = null
        if (rideLive) return false
        releaseProcessChannels()
        stopForegroundServiceIfIdle(a.applicationContext ?: appContext)
        engine = null
        return true
    }

    private fun setRideLive(on: Boolean) {
        rideLive = on
        if (!on) lockScreenCockpitWanted = false
        main.removeCallbacks(destroyLater)
        // The ride ended while no screen is attached: nothing needs the engine any more.
        if (!on && activityRef?.get() == null) {
            stopForegroundServiceIfIdle(appContext)
            main.postDelayed(destroyLater, DESTROY_AFTER_MS)
        }
    }

    private fun destroyIfIdle() {
        if (rideLive || activityRef?.get() != null) return
        stopForegroundServiceIfIdle(appContext)
        val e = engine ?: return
        releaseProcessChannels()
        engine = null
        try {
            e.destroy()
        } catch (_: Exception) {
            // already gone
        }
    }

    private fun registerProcessChannels(e: FlutterEngine, app: Context) {
        val messenger = e.dartExecutor.binaryMessenger

        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "set" -> {
                    setRideLive(call.argument<Boolean>("on") == true)
                    result.success(true)
                }
                "state" -> result.success(mapOf("rideLive" to rideLive, "screen" to (activityRef?.get() != null)))
                else -> result.notImplemented()
            }
        }

        // Accelerometer buckets for crash detection (listened to by Dart only during a ride).
        val a = AccelStream(app)
        accel = a
        EventChannel(messenger, "coroute/accel").setStreamHandler(a)

        // Emergency texts. The activity (when there is one) lets the SOS composer ask to unlock first.
        val s = SmsChannel(app) { activityRef?.get() }
        sms = s
        val smsMethods = MethodChannel(messenger, "coroute/sms")
        smsMethods.setMethodCallHandler(s)
        s.events = smsMethods

        // The big ride notification (buttons work without a screen: they reach Dart or open the app).
        val rideChannel = MethodChannel(messenger, "coroute/ride_notification")
        val ride = RideNotification(app, rideChannel) { activityRef?.get() }
        ride.register()
        rideNotification = ride
        rideChannel.setMethodCallHandler(ride)

        val t = TtsChannel(app)
        tts = t
        val ttsMethods = MethodChannel(messenger, "coroute/tts")
        ttsMethods.setMethodCallHandler(t)
        t.events = ttsMethods

        val pc = PhoneCallChannel(app)
        phoneCall = pc
        MethodChannel(messenger, "coroute/phone_call").setMethodCallHandler(pc)
        EventChannel(messenger, "coroute/phone_call_events").setStreamHandler(pc)

        val codec = VoiceCodecChannel()
        voiceCodec = codec
        MethodChannel(messenger, "coroute/voice_codec").setMethodCallHandler(codec)

        val sp = SpeechChannel(app)
        speech = sp
        val speechMethods = MethodChannel(messenger, "coroute/speech")
        speechMethods.setMethodCallHandler(sp)
        sp.events = speechMethods

        val rescueMethods = MethodChannel(messenger, "coroute/rescue")
        val r = RescueBeaconChannel(app, rescueMethods)
        rescue = r
        rescueMethods.setMethodCallHandler(r)

        val m = MeshBleChannel(app)
        mesh = m
        MethodChannel(messenger, "coroute/mesh_ble").setMethodCallHandler(m)
        EventChannel(messenger, "coroute/mesh_ble_events").setStreamHandler(m)

        val dv = DirectVoiceChannel(app)
        directVoice = dv
        MethodChannel(messenger, "coroute/direct_voice").setMethodCallHandler(dv)
        EventChannel(messenger, "coroute/direct_voice_events").setStreamHandler(dv)

        MethodChannel(messenger, "coroute/image").setMethodCallHandler(ImageEncodeChannel())
    }

    /** Sensors off, radios off, speech released: nothing outlives the engine. */
    private fun releaseProcessChannels() {
        accel?.stop(); accel = null
        sms?.dispose(); sms = null
        rideNotification?.dispose(); rideNotification = null
        tts?.events = null
        tts?.dispose(); tts = null
        phoneCall?.dispose(); phoneCall = null
        voiceCodec?.dispose(); voiceCodec = null
        speech?.dispose(); speech = null
        rescue?.dispose(); rescue = null
        mesh?.dispose(); mesh = null
        directVoice?.dispose(); directVoice = null
    }
}
