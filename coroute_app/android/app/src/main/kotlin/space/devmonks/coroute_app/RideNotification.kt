package space.devmonks.coroute_app

import android.annotation.TargetApi
import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * The big ride notification (MethodChannel "coroute/ride_notification", 3.15).
 *
 * During a ride the app replaces the foreground service notification of
 * flutter_foreground_task IN PLACE: same notification id (the service id the app
 * passes to startService, 1001) and same channel ("coroute_convoy", created by the
 * plugin from the app's AndroidNotificationOptions). Android then shows one ongoing
 * notification and the service is unaffected.
 *
 * Methods: show {args} -> Boolean, supported -> Boolean (Android 7+),
 * takeLaunchAction -> {action, ref}?, ensure -> Boolean (post ours again when the
 * plugin replaced it), cancel -> null. Callback to Dart: onAction {action, ref}.
 *
 * Buttons: SOS opens the app's hold-to-send screen over the lock screen (through
 * [RideSosActivity]); it never sends anything by itself. Wait for me and I Can Help
 * are broadcasts to a receiver registered at run time (not exported), so they work
 * from the lock screen without unlocking. Open map and Navigate open the app.
 *
 * Built with the framework Notification.Builder (Android 7+ only), so no AndroidX
 * dependency is needed. Nothing here logs notification text.
 */
class RideNotification(
    context: Context,
    private val channel: MethodChannel,
    private val activity: () -> Activity? = { null },
) : MethodChannel.MethodCallHandler {

    companion object {
        const val ACTION_ACTIVITY = "space.devmonks.coroute_app.RIDE_ACTION"
        const val ACTION_BROADCAST = "space.devmonks.coroute_app.RIDE_BROADCAST"
        const val EXTRA_ACTION = "action"
        const val EXTRA_REF = "ref"
        const val EXTRA_TOKEN = "coroute_token"
        const val EXTRA_RICH = "coroute_rich"

        const val SOS = "SOS"
        const val WAIT = "WAIT"
        const val MAP = "MAP"
        const val NAV_EMERGENCY = "NAV_EMERGENCY"
        const val ASSIST_ACCEPT = "ASSIST_ACCEPT"
        const val TALK = "TALK"
        const val END = "END"

        /** 3.55: glove-safe toggles that work from the lock screen (broadcasts, no unlock). */
        const val TALK_TOGGLE = "TALK_TOGGLE"
        const val MUTE_TOGGLE = "MUTE_TOGGLE"

        private val ACTIVITY_ACTIONS = setOf(SOS, MAP, NAV_EMERGENCY, WAIT, ASSIST_ACCEPT, "FUEL", TALK, END)
        private val BROADCAST_ACTIONS = setOf(WAIT, ASSIST_ACCEPT, "VIEW_GROUP", "VIEW_FUEL", TALK_TOGGLE, MUTE_TOGGLE)

        private const val RC_CONTENT = 7101
        private const val RC_SOS = 7102
        private const val RC_WAIT = 7103
        private const val RC_MAP = 7104
        private const val RC_NAV = 7105
        private const val RC_ASSIST = 7106
        private const val RC_TALK = 7110
        private const val RC_END = 7111
        private const val RC_MEDICAL = 7112
        private const val RC_URGENT_CONTENT = 7113
        private const val RC_TALK_TOGGLE = 7114
        private const val RC_MUTE_TOGGLE = 7115
        private const val RC_URGENT_FULL = 7200

        /**
         * Notification.EXTRA_REQUEST_PROMOTED_ONGOING (API 36), written as its value so the request is the same
         * whatever the compile SDK. Android 16 promotes the notification to a Live Update when it qualifies.
         */
        private const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

        /** The status bar chip of a Live Update shows about this many characters. */
        private const val LIVE_CHIP_MAX = 7

        private const val DEFAULT_ID = 1001
        private const val DEFAULT_CHANNEL = "coroute_convoy"
        private const val MAX_TEXT = 200

        /**
         * Secret of this process. Only intents built here carry it, so another app cannot
         * fake a button press (the activity is exported for the launcher and invite links).
         */
        val processToken: String = UUID.randomUUID().toString()

    }

    private val app: Context = context.applicationContext
    private var receiverRegistered = false

    /** The button that launched the activity before Dart was listening (taken once). */
    @Volatile
    private var pendingLaunch: Map<String, String>? = null

    private var lastNotification: Notification? = null
    private var lastId = DEFAULT_ID
    private var layoutsVerified = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != ACTION_BROADCAST) return
            if (intent.getStringExtra(EXTRA_TOKEN) != processToken) return
            val action = intent.getStringExtra(EXTRA_ACTION) ?: return
            if (action !in BROADCAST_ACTIONS) return
            deliver(action, intent.getStringExtra(EXTRA_REF) ?: "", fromBroadcast = true)
        }
    }

    fun register() {
        if (receiverRegistered) return
        val filter = IntentFilter(ACTION_BROADCAST)
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                app.registerReceiver(receiver, filter)
            }
            receiverRegistered = true
        } catch (e: Exception) {
            receiverRegistered = false
        }
    }

    fun dispose() {
        if (receiverRegistered) {
            try {
                app.unregisterReceiver(receiver)
            } catch (e: Exception) {
                // already gone
            }
            receiverRegistered = false
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "supported" -> result.success(Build.VERSION.SDK_INT >= 24)
            "show" -> {
                val args = call.arguments as? Map<*, *>
                result.success(if (args == null) false else show(args))
            }
            "ensure" -> result.success(ensure())
            "showUrgent" -> {
                val args = call.arguments as? Map<*, *>
                result.success(if (args == null) false else showUrgent(args))
            }
            "canFullScreen" -> result.success(canFullScreen())
            "takeLaunchAction" -> {
                val p = pendingLaunch
                pendingLaunch = null
                result.success(p)
            }
            "cancel" -> {
                // The service owns the notification and removes it when it stops.
                lastNotification = null
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------ intents from the buttons

    /**
     * Called by MainActivity for its launch intent ([coldStart] true: only kept for
     * takeLaunchAction) and for every onNewIntent (sent to Dart at once).
     * Returns true when the intent was a ride notification button.
     */
    fun handleActivityIntent(intent: Intent?, coldStart: Boolean): Boolean {
        if (intent == null || intent.action != ACTION_ACTIVITY) return false
        val action = intent.getStringExtra(EXTRA_ACTION) ?: return false
        if (action !in ACTIVITY_ACTIONS) return false
        val ref = intent.getStringExtra(EXTRA_REF) ?: ""
        // Only intents built by this process (the activity is exported for the launcher and links).
        if (intent.getStringExtra(EXTRA_TOKEN) != processToken) return false
        if (action == SOS) {
            // From our own lock-screen trampoline: show over the lock screen for this launch.
            // The hold screen calls alarmWindow(false) when it closes.
            showOverLockScreen()
        } else if (action != END && RideKeepAlive.rideLive && RideKeepAlive.lockScreenCockpitWanted) {
            activity()?.let { LockWindow.setCockpit(it, true) }
        }
        // Consumed: a later recreation of the activity must not replay it.
        intent.removeExtra(EXTRA_ACTION)
        if (coldStart) {
            pendingLaunch = mapOf("action" to action, "ref" to ref)
        } else {
            deliver(action, ref, fromBroadcast = false)
        }
        return true
    }

    /** Over the lock screen and screen on for this SOS launch ([LockWindow] alarm; the hold screen clears it). */
    private fun showOverLockScreen() {
        activity()?.let { LockWindow.setAlarm(it, true, keepScreenOn = false) }
    }

    /** Sends the press to Dart; if nobody answers, keeps it (activity) or opens the app (broadcast). */
    private fun deliver(action: String, ref: String, fromBroadcast: Boolean) {
        val args = mapOf("action" to action, "ref" to ref)
        try {
            channel.invokeMethod("onAction", args, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result != true) fallback(action, ref, fromBroadcast)
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    fallback(action, ref, fromBroadcast)
                }

                override fun notImplemented() {
                    fallback(action, ref, fromBroadcast)
                }
            })
        } catch (e: Exception) {
            fallback(action, ref, fromBroadcast)
        }
    }

    private fun fallback(action: String, ref: String, fromBroadcast: Boolean) {
        // A toggle nobody handled now must never replay later (it could open the mic at the next start).
        if (action == TALK_TOGGLE || action == MUTE_TOGGLE) return
        pendingLaunch = mapOf("action" to action, "ref" to ref)
        if (!fromBroadcast) return
        // No Dart listening: open the app with the same action (may be refused by
        // Android 12+ for a broadcast started from a notification; the press is then kept).
        try {
            val i = Intent(app, MainActivity::class.java)
                .setAction(ACTION_ACTIVITY)
                .putExtra(EXTRA_ACTION, action)
                .putExtra(EXTRA_REF, ref)
                .putExtra(EXTRA_TOKEN, processToken)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            app.startActivity(i)
        } catch (e: Exception) {
            // kept in pendingLaunch for the next takeLaunchAction
        }
    }

    private fun immutable(): Int = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    private fun activityIntent(action: String, ref: String, requestCode: Int): PendingIntent {
        val overKeyguard = RideKeepAlive.rideLive && RideKeepAlive.lockScreenCockpitWanted && action != END
        val target = if (overKeyguard) RideCockpitActivity::class.java else MainActivity::class.java
        val i = Intent(app, target)
            .setAction(ACTION_ACTIVITY)
            .putExtra(EXTRA_ACTION, action)
            .putExtra(EXTRA_REF, ref)
            .putExtra(EXTRA_TOKEN, processToken)
        if (!overKeyguard) {
            i.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        return PendingIntent.getActivity(app, requestCode, i, immutable())
    }

    private fun sosIntent(): PendingIntent {
        val i = Intent(app, RideSosActivity::class.java).putExtra(EXTRA_TOKEN, processToken)
        return PendingIntent.getActivity(app, RC_SOS, i, immutable())
    }

    /** The Medical ID card over the lock screen (MedicalIdActivity is showWhenLocked; no unlock). */
    private fun medicalIntent(): PendingIntent {
        val i = Intent(app, MedicalIdActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return PendingIntent.getActivity(app, RC_MEDICAL, i, immutable())
    }

    private fun broadcastIntent(action: String, ref: String, requestCode: Int): PendingIntent {
        val i = Intent(ACTION_BROADCAST)
            .setPackage(app.packageName)
            .putExtra(EXTRA_ACTION, action)
            .putExtra(EXTRA_REF, ref)
            .putExtra(EXTRA_TOKEN, processToken)
        return PendingIntent.getBroadcast(app, requestCode, i, immutable())
    }

    // ------------------------------------------------------------ the notification

    private fun manager(): NotificationManager? = app.getSystemService(NotificationManager::class.java)

    /** The service's notification (plain or ours) is up: never create one when the service is gone. */
    private fun isActive(nm: NotificationManager, id: Int): Boolean = try {
        nm.activeNotifications.any { it.id == id }
    } catch (e: Exception) {
        false
    }

    private fun show(args: Map<*, *>): Boolean {
        if (Build.VERSION.SDK_INT < 24) return false
        val nm = manager() ?: return false
        return try {
            if (!nm.areNotificationsEnabled()) return false
            val id = (args["notificationId"] as? Number)?.toInt() ?: DEFAULT_ID
            val channelId = (args["channelId"] as? String)?.takeIf { it.isNotEmpty() } ?: DEFAULT_CHANNEL
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) return false
            if (!isActive(nm, id)) return false
            val n = build(args, channelId) ?: return false
            nm.notify(id, n)
            lastNotification = n
            lastId = id
            true
        } catch (e: Exception) {
            // SecurityException (notifications not allowed), RemoteViews errors, anything else:
            // Dart falls back to the plain notification.
            false
        }
    }

    /** Puts ours back when the plugin re-posted its plain notification. True when ours shows. */
    private fun ensure(): Boolean {
        if (Build.VERSION.SDK_INT < 24) return false
        val n = lastNotification ?: return false
        val nm = manager() ?: return false
        return try {
            val active = nm.activeNotifications.firstOrNull { it.id == lastId } ?: return false
            if (active.notification.extras.getBoolean(EXTRA_RICH, false)) return true
            nm.notify(lastId, n)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun str(args: Map<*, *>, key: String): String = ((args[key] as? String) ?: "").take(MAX_TEXT)
    private fun bool(args: Map<*, *>, key: String, default: Boolean): Boolean = (args[key] as? Boolean) ?: default

    private fun color(resId: Int): Int = app.getColor(resId)

    @Suppress("DEPRECATION")
    private fun builder(channelId: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(app, channelId)
        } else {
            Notification.Builder(app).setPriority(Notification.PRIORITY_LOW)
        }

    @TargetApi(24)
    private fun build(args: Map<*, *>, channelId: String): Notification? {
        if (Build.VERSION.SDK_INT < 24) return null
        val mode = str(args, "mode")
        val tone = str(args, "tone")
        val title = str(args, "title")
        val subtitle = str(args, "subtitle")
        val header = str(args, "header")
        val status = str(args, "status")
        val statusPositive = bool(args, "statusPositive", false)
        val context = str(args, "context")
        val contextLabel = str(args, "contextLabel")
        val contextRef = str(args, "contextRef")
        val lockScreenPublic = bool(args, "lockScreenPublic", true)
        val showSos = bool(args, "showSos", true)
        val showWait = bool(args, "showWait", true)
        val showTalk = bool(args, "showTalk", false)
        val showEnd = bool(args, "showEnd", false)
        val talkLabel = str(args, "talkLabel").ifEmpty { "Talk" }
        // 3.55: Talk as a hands-free on/off toggle (broadcast) instead of opening the app; Mute / Unmute.
        val talkToggle = bool(args, "talkToggle", false)
        val showMute = bool(args, "showMute", false)
        val muteLabel = str(args, "muteLabel").ifEmpty { "Mute" }
        val endLabel = str(args, "endLabel").ifEmpty { "Leave" }
        val medicalBadge = str(args, "medicalBadge")
        val emergency = mode == "GROUP_EMERGENCY" || mode == "ASSIST"

        val toneColor = when (tone) {
            "CRITICAL" -> color(R.color.ride_notif_critical)
            "WARNING" -> color(R.color.ride_notif_warning)
            "POSITIVE" -> color(R.color.ride_notif_positive)
            else -> null
        }

        // A restrained, theme-aware surface: no flashing, animated gradients or extra updates.
        // System notification chrome stays native; OEMs may choose their own outer colours.
        val surface = when (tone) {
            "CRITICAL" -> R.drawable.ride_notif_surface_critical
            "WARNING" -> R.drawable.ride_notif_surface_warning
            "POSITIVE" -> R.drawable.ride_notif_surface_positive
            else -> R.drawable.ride_notif_surface_normal
        }

        // Collapsed: two lines.
        val collapsed = RemoteViews(app.packageName, R.layout.ride_notif_collapsed)
        collapsed.setInt(R.id.ride_notif_collapsed_surface, "setBackgroundResource", surface)
        collapsed.setTextViewText(R.id.ride_notif_c_title, title)
        collapsed.setTextViewText(R.id.ride_notif_c_subtitle, subtitle)
        if (toneColor != null && tone != "POSITIVE") collapsed.setTextColor(R.id.ride_notif_c_title, toneColor)

        // Expanded: title, convoy line, ladder, status, buttons.
        val expanded = RemoteViews(app.packageName, R.layout.ride_notif_expanded)
        expanded.setInt(R.id.ride_notif_expanded_surface, "setBackgroundResource", surface)
        expanded.setTextViewText(R.id.ride_notif_title, title)
        if (toneColor != null && tone != "POSITIVE") expanded.setTextColor(R.id.ride_notif_title, toneColor)
        setOptionalText(expanded, R.id.ride_notif_header, header)
        setOptionalText(expanded, R.id.ride_notif_status, status)
        if (statusPositive && status.isNotEmpty()) expanded.setTextColor(R.id.ride_notif_status, color(R.color.ride_notif_positive))

        // Bind the Convoy Horizontal Bead Chain (Ahead -> YOU -> Behind 1 -> Behind 2)
        val aheadRaw = (args["ahead"] as? List<*>)?.filterIsInstance<Map<*, *>>()
        val behindRaw = (args["behind"] as? List<*>)?.filterIsInstance<Map<*, *>>()
        val rows = (args["rows"] as? List<*>)?.filterIsInstance<Map<*, *>>()

        val aheadList = if (!aheadRaw.isNullOrEmpty()) {
            aheadRaw
        } else {
            rows?.filter { it["ahead"] == true } ?: emptyList()
        }

        val behindList = if (!behindRaw.isNullOrEmpty()) {
            behindRaw
        } else {
            rows?.filter { it["ahead"] != true } ?: emptyList()
        }

        // Ahead Node & Connector
        val aheadRider = aheadList.firstOrNull()
        if (aheadRider != null) {
            expanded.setViewVisibility(R.id.node_ahead, View.VISIBLE)
            expanded.setViewVisibility(R.id.conn_ahead, View.VISIBLE)
            val name = str(aheadRider, "name").ifEmpty { "Ahead" }
            expanded.setTextViewText(R.id.node_ahead_name, name)
            val dist = str(aheadRider, "distDetail").ifEmpty { str(aheadRider, "detail") }
            expanded.setTextViewText(R.id.conn_ahead_dist, dist)
            val flag = str(aheadRider, "flag")
            expanded.setTextViewText(R.id.node_ahead_tag, if (flag.isNotEmpty()) flag else "▲ Ahead")
            val isWarn = flag.contains("Stopped", ignoreCase = true) || flag.contains("signal", ignoreCase = true)
            expanded.setImageViewResource(R.id.node_ahead_icon, if (isWarn) R.drawable.ic_ride_node_warning else R.drawable.ic_ride_node_peer)
        } else {
            expanded.setViewVisibility(R.id.node_ahead, View.GONE)
            expanded.setViewVisibility(R.id.conn_ahead, View.GONE)
        }

        // Central YOU Node
        expanded.setViewVisibility(R.id.node_you, View.VISIBLE)
        expanded.setTextViewText(R.id.node_you_name, "YOU")
        val packPos = aheadList.size + 1
        expanded.setTextViewText(R.id.node_you_tag, "Pack #$packPos")

        // Behind Rider 1
        val behind1 = behindList.getOrNull(0)
        if (behind1 != null) {
            expanded.setViewVisibility(R.id.conn_behind1, View.VISIBLE)
            expanded.setViewVisibility(R.id.node_behind1, View.VISIBLE)
            val name = str(behind1, "name").ifEmpty { "Behind" }
            expanded.setTextViewText(R.id.node_behind1_name, name)
            val dist = str(behind1, "distDetail").ifEmpty { str(behind1, "detail") }
            expanded.setTextViewText(R.id.conn_behind1_dist, dist)
            val flag = str(behind1, "flag")
            val isWarn = flag.contains("Stopped", ignoreCase = true) || flag.contains("signal", ignoreCase = true)
            expanded.setTextViewText(R.id.node_behind1_tag, if (flag.isNotEmpty()) flag else "▼ Behind")
            expanded.setTextColor(R.id.node_behind1_tag, if (isWarn) 0xFFFF9100.toInt() else 0xFF00B0FF.toInt())
            expanded.setImageViewResource(R.id.node_behind1_icon, if (isWarn) R.drawable.ic_ride_node_warning else R.drawable.ic_ride_node_behind)
        } else {
            expanded.setViewVisibility(R.id.conn_behind1, View.GONE)
            expanded.setViewVisibility(R.id.node_behind1, View.GONE)
        }

        // Behind Rider 2 / Sweeper
        val behind2 = behindList.getOrNull(1)
        if (behind2 != null) {
            expanded.setViewVisibility(R.id.conn_behind2, View.VISIBLE)
            expanded.setViewVisibility(R.id.node_behind2, View.VISIBLE)
            val name = str(behind2, "name").ifEmpty { "Sweeper" }
            expanded.setTextViewText(R.id.node_behind2_name, name)
            val dist = str(behind2, "distDetail").ifEmpty { str(behind2, "detail") }
            expanded.setTextViewText(R.id.conn_behind2_dist, dist)
            val flag = str(behind2, "flag")
            val isWarn = flag.contains("Stopped", ignoreCase = true) || flag.contains("signal", ignoreCase = true)
            expanded.setTextViewText(R.id.node_behind2_tag, if (flag.isNotEmpty()) flag else "▼ Sweeper")
            expanded.setTextColor(R.id.node_behind2_tag, if (isWarn) 0xFFFF9100.toInt() else 0xFF00B0FF.toInt())
            expanded.setImageViewResource(R.id.node_behind2_icon, if (isWarn) R.drawable.ic_ride_node_warning else R.drawable.ic_ride_node_behind)
        } else {
            expanded.setViewVisibility(R.id.conn_behind2, View.GONE)
            expanded.setViewVisibility(R.id.node_behind2, View.GONE)
        }

        // Telemetry Subtitle
        val telemetry = str(args, "telemetry")
        if (telemetry.isNotEmpty()) {
            expanded.setViewVisibility(R.id.ride_notif_telemetry, View.VISIBLE)
            expanded.setTextViewText(R.id.ride_notif_telemetry, telemetry)
        } else {
            val total = aheadList.size + behindList.size + 1
            if (total > 1) {
                expanded.setViewVisibility(R.id.ride_notif_telemetry, View.VISIBLE)
                expanded.setTextViewText(R.id.ride_notif_telemetry, "Pack #$packPos • $total riders")
            } else {
                expanded.setViewVisibility(R.id.ride_notif_telemetry, View.GONE)
            }
        }

        val smartView = str(args, "view")
        val smart = mode == "RIDE" && smartView.isNotEmpty()
        expanded.setViewVisibility(R.id.ride_notif_smart, if (smart) View.VISIBLE else View.GONE)
        if (smart) {
            expanded.setViewVisibility(R.id.ride_notif_bead_wire, View.GONE)
            expanded.setTextViewText(R.id.ride_notif_route_line, str(args, "routeLine"))
            expanded.setTextViewText(R.id.ride_notif_route_detail, str(args, "routeDetail"))
            expanded.setContentDescription(R.id.ride_notif_route_line, str(args, "routeLine") + ". " + str(args, "routeDetail"))
            expanded.setTextViewText(R.id.ride_notif_view_group, if (smartView == "GROUP") "Group •" else "Group")
            expanded.setTextViewText(R.id.ride_notif_view_fuel, if (smartView == "FUEL") "Fuel •" else "Fuel")
            expanded.setOnClickPendingIntent(R.id.ride_notif_view_group, broadcastIntent("VIEW_GROUP", "", 7107))
            expanded.setOnClickPendingIntent(R.id.ride_notif_view_fuel, broadcastIntent("VIEW_FUEL", "", 7108))
            val details = if (smartView == "FUEL") activityIntent("FUEL", str(args, "fuelRef"), 7109) else activityIntent(MAP, "", RC_MAP)
            expanded.setOnClickPendingIntent(R.id.ride_notif_route_line, details)
            expanded.setOnClickPendingIntent(R.id.ride_notif_route_detail, details)
        } else {
            expanded.setViewVisibility(R.id.ride_notif_bead_wire, View.VISIBLE)
        }

        // Agent 4: [ SOS (big, red) ] [ Talk | Wait ] [ End ride | Leave ]. Map only when there is
        // no End button (emergency modes); the notification itself opens the map.
        val sosLabel = str(args, "sosLabel").let { if (it.isEmpty() || it == "SOS") "SOS" else it }
        val waitLabel = str(args, "waitLabel").let { if (it.isEmpty() || it == "Wait for me") "⏸  WAIT" else it }
        val mapLabel = str(args, "mapLabel").let { if (it.isEmpty() || it == "Open map") "📍  MAP" else it }
        setButton(expanded, R.id.ride_notif_btn_sos, showSos, sosLabel, "$sosLabel, opens the hold to send screen", sosIntent())
        if (talkToggle) {
            setButton(expanded, R.id.ride_notif_btn_talk, showTalk, talkLabel, "$talkLabel, turns hands-free talk on or off", broadcastIntent(TALK_TOGGLE, "", RC_TALK_TOGGLE))
        } else {
            setButton(expanded, R.id.ride_notif_btn_talk, showTalk, talkLabel, "$talkLabel, opens hold to talk", activityIntent(TALK, "", RC_TALK))
        }
        setButton(expanded, R.id.ride_notif_btn_mute, showMute, muteLabel, "$muteLabel, group voice", broadcastIntent(MUTE_TOGGLE, "", RC_MUTE_TOGGLE))
        setButton(expanded, R.id.ride_notif_btn_wait, showWait && !showTalk, waitLabel, waitLabel, broadcastIntent(WAIT, "", RC_WAIT))
        setButton(expanded, R.id.ride_notif_btn_map, !showEnd, mapLabel, mapLabel, activityIntent(MAP, "", RC_MAP))
        setButton(expanded, R.id.ride_notif_btn_end, showEnd, endLabel, "$endLabel, asks to confirm in the app", activityIntent(END, "", RC_END))
        setOptionalText(expanded, R.id.ride_notif_medical, medicalBadge)
        if (medicalBadge.isNotEmpty()) expanded.setOnClickPendingIntent(R.id.ride_notif_medical, medicalIntent())
        val contextIntent = when (context) {
            NAV_EMERGENCY -> activityIntent(NAV_EMERGENCY, contextRef, RC_NAV)
            ASSIST_ACCEPT -> if (contextRef.isEmpty()) null else broadcastIntent(ASSIST_ACCEPT, contextRef, RC_ASSIST)
            else -> null
        }
        setButton(expanded, R.id.ride_notif_btn_context, contextIntent != null && contextLabel.isNotEmpty(), contextLabel, contextLabel, contextIntent)

        if (!layoutsVerified) {
            // Inflate once here: a layout error must fail in this call (plain fallback),
            // never as a "bad notification" in the system UI.
            val parent = FrameLayout(app)
            collapsed.apply(app, parent)
            expanded.apply(app, parent)
            layoutsVerified = true
        }

        val content = activityIntent(MAP, "", RC_CONTENT)
        val publicTitle = str(args, "publicTitle").ifEmpty { "CoRoute ride active" }
        val publicText = str(args, "publicText")
        val publicVersion = builder(channelId)
            .setSmallIcon(R.drawable.ic_stat_coroute)
            .setContentTitle(publicTitle)
            .setOngoing(true)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setContentIntent(content)
        // The public text is the minimal emergency line, or (3.16, opt-in) the rider's own
        // medical ID during their own SOS: BigText so the lock screen shows all of it.
        if (publicText.isNotEmpty()) {
            publicVersion.setContentText(publicText)
            publicVersion.setStyle(Notification.BigTextStyle().bigText(publicText))
        }
        if (toneColor != null) publicVersion.setColor(toneColor) else publicVersion.setColor(color(R.color.ride_notif_accent))

        // Android 16 (API 36): a Live Update (promoted ongoing notification, standard template) for a normal ride
        // when Dart sent its content and the rider allows Live Updates for CoRoute; everything else as before.
        if (Build.VERSION.SDK_INT >= 36 && mode == "RIDE") {
            val live = args["live"] as? Map<*, *>
            if (live != null) {
                val promoted = buildLiveUpdate(
                    live, channelId, content, publicVersion.build(), lockScreenPublic, sosLabel,
                    talkToggle && showTalk, talkLabel, showMute, muteLabel,
                )
                if (promoted != null) return promoted
            }
        }

        val extras = Bundle()
        extras.putBoolean(EXTRA_RICH, true)
        val b = builder(channelId)
            .setSmallIcon(R.drawable.ic_stat_coroute)
            .setStyle(Notification.DecoratedCustomViewStyle())
            .setCustomContentView(collapsed)
            .setCustomBigContentView(expanded)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setLocalOnly(true)
            .setCategory(if (emergency) Notification.CATEGORY_STATUS else Notification.CATEGORY_NAVIGATION)
            .setColor(toneColor ?: color(R.color.ride_notif_accent))
            .setContentIntent(content)
            // Plain lines too: for phones that ignore custom layouts, for accessibility and wearables.
            .setContentTitle(title)
            .setContentText(subtitle)
            .setVisibility(if (lockScreenPublic) Notification.VISIBILITY_PUBLIC else Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion.build())
            .addExtras(extras)
        if (Build.VERSION.SDK_INT >= 26) b.setColorized(false)
        if (Build.VERSION.SDK_INT >= 31) b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return b.build()
    }

    /**
     * Android 16 Live Update (docs/features_355/lock_screen_cockpit.md §2b): the ride as a promoted ongoing
     * notification: next turn and distance (or the group status) as the title, a short status bar chip, route
     * progress (Notification.ProgressStyle) and SOS / Talk / Mute / Map actions. Promotion needs: ongoing, a
     * title, no custom views, not colorized, a channel above IMPORTANCE_MIN, POST_PROMOTED_NOTIFICATIONS in the
     * manifest, and NotificationManager.canPostPromotedNotifications() (the rider can turn Live Updates off for
     * CoRoute). The API 36 calls that are new in Android 16 go through reflection, so this compiles with any
     * compile SDK and falls back to BigTextStyle when a call is missing. Null: post the full notification instead.
     */
    @TargetApi(36)
    private fun buildLiveUpdate(
        live: Map<*, *>,
        channelId: String,
        content: PendingIntent,
        publicVersion: Notification,
        lockScreenPublic: Boolean,
        sosLabel: String,
        talk: Boolean,
        talkLabel: String,
        mute: Boolean,
        muteLabel: String,
    ): Notification? {
        val nm = manager() ?: return null
        return try {
            if (!canPostPromoted(nm)) return null
            val ch = nm.getNotificationChannel(channelId) ?: return null
            if (ch.importance <= NotificationManager.IMPORTANCE_MIN) return null
            val title = str(live, "title")
            if (title.isEmpty()) return null
            val text = str(live, "text")
            val chip = str(live, "chip").take(LIVE_CHIP_MAX)
            val progress = (live["progress"] as? Number)?.toInt() ?: -1
            val extras = Bundle()
            extras.putBoolean(EXTRA_RICH, true)
            extras.putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true)
            val icon = Icon.createWithResource(app, app.applicationInfo.icon)
            val b = Notification.Builder(app, channelId)
                .setSmallIcon(R.drawable.ic_stat_coroute)
                .setContentTitle(title)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setLocalOnly(true)
                .setCategory(Notification.CATEGORY_NAVIGATION)
                .setColor(color(R.color.ride_notif_accent))
                .setColorized(false)
                .setContentIntent(content)
                .setVisibility(if (lockScreenPublic) Notification.VISIBILITY_PUBLIC else Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                .addExtras(extras)
            if (text.isNotEmpty()) b.setContentText(text)
            // At most three actions in the standard template: SOS first, always.
            val actions = mutableListOf(Notification.Action.Builder(icon, sosLabel, sosIntent()).build())
            if (talk) actions.add(Notification.Action.Builder(icon, talkLabel, broadcastIntent(TALK_TOGGLE, "", RC_TALK_TOGGLE)).build())
            if (mute) actions.add(Notification.Action.Builder(icon, muteLabel, broadcastIntent(MUTE_TOGGLE, "", RC_MUTE_TOGGLE)).build())
            if (actions.size < 3) actions.add(Notification.Action.Builder(icon, "Map", activityIntent(MAP, "", RC_MAP)).build())
            for (a in actions.take(3)) b.addAction(a)
            val style = if (progress in 0..100) progressStyle(progress) else null
            b.setStyle(style ?: Notification.BigTextStyle().bigText(text.ifEmpty { title }))
            if (chip.isNotEmpty()) setShortCriticalText(b, chip)
            b.build()
        } catch (e: Exception) {
            null
        }
    }

    /** NotificationManager.canPostPromotedNotifications() (API 36); false when missing. */
    private fun canPostPromoted(nm: NotificationManager): Boolean = try {
        NotificationManager::class.java.getMethod("canPostPromotedNotifications").invoke(nm) as? Boolean ?: false
    } catch (e: Throwable) {
        false
    }

    /** Notification.Builder.setShortCriticalText (API 36): the status bar chip text. */
    private fun setShortCriticalText(b: Notification.Builder, text: String) {
        val cls = Notification.Builder::class.java
        try {
            cls.getMethod("setShortCriticalText", String::class.java).invoke(b, text)
        } catch (e: Throwable) {
            try {
                cls.getMethod("setShortCriticalText", CharSequence::class.java).invoke(b, text)
            } catch (e2: Throwable) {
                // no chip: the title still says it
            }
        }
    }

    /** Notification.ProgressStyle (API 36): one segment in the app colour, filled to [percent]. Null when missing. */
    private fun progressStyle(percent: Int): Notification.Style? = try {
        val styleClass = Class.forName("android.app.Notification\$ProgressStyle")
        val segmentClass = Class.forName("android.app.Notification\$ProgressStyle\$Segment")
        val style = styleClass.getConstructor().newInstance()
        val segment = segmentClass.getConstructor(Int::class.javaPrimitiveType).newInstance(100)
        segmentClass.getMethod("setColor", Int::class.javaPrimitiveType).invoke(segment, color(R.color.ride_notif_accent))
        styleClass.getMethod("setProgressSegments", List::class.java).invoke(style, listOf(segment))
        styleClass.getMethod("setStyledByProgress", Boolean::class.javaPrimitiveType).invoke(style, true)
        styleClass.getMethod("setProgress", Int::class.javaPrimitiveType).invoke(style, percent)
        style as? Notification.Style
    } catch (e: Throwable) {
        null
    }

    /** Android 14+ can deny full-screen alerts (Settings > Apps > Special access). */
    private fun canFullScreen(): Boolean {
        if (Build.VERSION.SDK_INT < 34) return true
        val nm = manager() ?: return false
        return try {
            nm.canUseFullScreenIntent()
        } catch (e: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun legacyMaxPriority(b: Notification.Builder) {
        b.setPriority(Notification.PRIORITY_MAX)
        b.setDefaults(Notification.DEFAULT_ALL)
    }

    /**
     * Agent 4: an urgent alert (another rider's SOS) on the existing high-importance channel the
     * app created ([args] channelId), over the lock screen: full-screen [UrgentAlertActivity] when
     * Android allows it, else a heads-up notification (Android 14 without the full-screen
     * permission). Public on the lock screen (the text has names only, never a position),
     * insistent until seen. Same id as the app's own alert, so the app can still cancel it.
     */
    private fun showUrgent(args: Map<*, *>): Boolean {
        if (Build.VERSION.SDK_INT < 24) return false
        val nm = manager() ?: return false
        return try {
            if (!nm.areNotificationsEnabled()) return false
            val id = (args["id"] as? Number)?.toInt() ?: return false
            val channelId = (args["channelId"] as? String)?.takeIf { it.isNotEmpty() } ?: return false
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(channelId) == null) return false
            val title = str(args, "title")
            val body = str(args, "body")
            val wantFull = bool(args, "fullScreen", false)
            val b = builder(channelId)
                .setSmallIcon(R.drawable.ic_stat_coroute)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setCategory(Notification.CATEGORY_ALARM)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setShowWhen(true)
                .setColor(color(R.color.ride_notif_critical))
                .setContentIntent(activityIntent(MAP, "", RC_URGENT_CONTENT))
            if (Build.VERSION.SDK_INT < 26) legacyMaxPriority(b)
            if (wantFull && canFullScreen()) {
                val i = Intent(app, UrgentAlertActivity::class.java)
                    .putExtra(UrgentAlertActivity.EXTRA_TITLE, title)
                    .putExtra(UrgentAlertActivity.EXTRA_BODY, body)
                    .putExtra(UrgentAlertActivity.EXTRA_ID, id)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)
                val full = PendingIntent.getActivity(app, RC_URGENT_FULL + (id and 0xff), i, immutable())
                b.setFullScreenIntent(full, true)
            }
            val n = b.build()
            n.flags = n.flags or Notification.FLAG_INSISTENT
            nm.notify(id, n)
            true
        } catch (e: Exception) {
            // SecurityException, a missing channel or anything else: Dart posts its own alert.
            false
        }
    }

    private fun setOptionalText(views: RemoteViews, id: Int, text: String) {
        if (text.isEmpty()) {
            views.setViewVisibility(id, View.GONE)
        } else {
            views.setViewVisibility(id, View.VISIBLE)
            views.setTextViewText(id, text)
        }
    }

    private fun setButton(views: RemoteViews, id: Int, visible: Boolean, label: String, description: String, intent: PendingIntent?) {
        if (!visible || intent == null) {
            views.setViewVisibility(id, View.GONE)
            return
        }
        views.setViewVisibility(id, View.VISIBLE)
        views.setTextViewText(id, label)
        views.setContentDescription(id, description)
        views.setOnClickPendingIntent(id, intent)
    }
}

/**
 * Invisible trampoline for the notification's SOS button. Declared showWhenLocked +
 * turnScreenOn in the manifest, so the system UI starts it over the lock screen
 * without asking for the PIN; it opens MainActivity with the SOS action (MainActivity
 * then shows over the lock screen for this launch only) and finishes at once.
 * Not exported; it needs this process's token.
 */
class RideSosActivity : Activity() {
    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < 27) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        }
        if (intent?.getStringExtra(RideNotification.EXTRA_TOKEN) == RideNotification.processToken) {
            try {
                startActivity(
                    Intent(this, MainActivity::class.java)
                        .setAction(RideNotification.ACTION_ACTIVITY)
                        .putExtra(RideNotification.EXTRA_ACTION, RideNotification.SOS)
                        .putExtra(RideNotification.EXTRA_TOKEN, RideNotification.processToken)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                )
            } catch (e: Exception) {
                // nothing to open
            }
        }
        finish()
    }
}

/**
 * Invisible trampoline for single-tap cockpit entry from the lock-screen ride notification / Live Update.
 * Declared showWhenLocked + turnScreenOn in the manifest so a single tap wakes and opens the cockpit over
 * the keyguard without requiring PIN first when a ride is active and the lock-screen cockpit setting is on.
 * Re-validates rideLive and lockScreenCockpitWanted at launch time so stale intents never bypass keyguard.
 */
class RideCockpitActivity : Activity() {
    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.getStringExtra(RideNotification.EXTRA_TOKEN) == RideNotification.processToken) {
            val action = intent?.getStringExtra(RideNotification.EXTRA_ACTION) ?: RideNotification.MAP
            val ref = intent?.getStringExtra(RideNotification.EXTRA_REF) ?: ""
            val allowOverKeyguard =
                RideKeepAlive.rideLive && RideKeepAlive.lockScreenCockpitWanted && action != RideNotification.END
            if (allowOverKeyguard) {
                if (Build.VERSION.SDK_INT < 27) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
                }
                RideKeepAlive.activity?.let { LockWindow.setCockpit(it, true) }
            } else {
                if (Build.VERSION.SDK_INT >= 27) {
                    setShowWhenLocked(false)
                    setTurnScreenOn(false)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
                }
            }
            try {
                startActivity(
                    Intent(this, MainActivity::class.java)
                        .setAction(RideNotification.ACTION_ACTIVITY)
                        .putExtra(RideNotification.EXTRA_ACTION, action)
                        .putExtra(RideNotification.EXTRA_REF, ref)
                        .putExtra(RideNotification.EXTRA_TOKEN, RideNotification.processToken)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                )
            } catch (_: Exception) {
                // nothing to open
            }
        }
        finish()
    }
}
