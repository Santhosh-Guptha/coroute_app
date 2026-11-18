package space.devmonks.coroute_app

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * v3.64 Focus mode (MethodChannel "coroute/focus_mode"): a MANUAL switch the rider turns on. While on,
 * other apps' notifications are silent (no sound, no vibration, no heads-up over the cockpit) through
 * Do Not Disturb "priority only":
 *   - calls ring (any caller) and repeat callers get through,
 *   - alarms (CoRoute's SOS / crash / critical lines use the alarm usage) and media (music and
 *     CoRoute's spoken guidance) keep playing.
 * Needs "Do Not Disturb access" (ACCESS_NOTIFICATION_POLICY, a normal permission granted by the rider in
 * system settings). Nothing is changed without it.
 *
 * The rider's previous filter and policy are stored (SharedPreferences) BEFORE anything changes and put
 * back exactly on disable: ride end, sign-out, app exit (Dart), the activity's engine going away
 * (MainActivity.cleanUpFlutterEngine -> [dispose]) and, after a kill or crash, at the next start
 * (Dart calls restoreLeftover). When the rider changed Do Not Disturb themselves while focus was on,
 * their choice is kept (only the saved state is dropped).
 *
 * Methods: status -> {supported, access, active, filter}; enable -> {ok, reason?}; disable -> {ok};
 * restoreLeftover -> {restored}; openAccessSettings -> Boolean.
 * Logs carry no personal data.
 */
class FocusModeChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    private val app = context.applicationContext
    private val prefs: SharedPreferences = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun nm(): NotificationManager? = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> result.success(status())
                "enable" -> result.success(enable())
                "disable" -> result.success(mapOf("ok" to restore("disable")))
                "restoreLeftover" -> result.success(mapOf("restored" to restore("leftover")))
                "openAccessSettings" -> result.success(openAccessSettings())
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            Log.w(TAG, "focus ${call.method} failed: ${e.javaClass.simpleName}")
            result.success(mapOf("ok" to false, "reason" to "error"))
        }
    }

    private fun status(): Map<String, Any?> {
        val n = nm()
        return mapOf(
            "supported" to (n != null),
            "access" to (n?.isNotificationPolicyAccessGranted == true),
            "active" to prefs.getBoolean(KEY_ACTIVE, false),
            "filter" to (n?.currentInterruptionFilter ?: 0),
        )
    }

    private fun enable(): Map<String, Any?> {
        val n = nm() ?: return mapOf("ok" to false, "reason" to "unsupported")
        if (!n.isNotificationPolicyAccessGranted) return mapOf("ok" to false, "reason" to "no_access")
        if (!prefs.getBoolean(KEY_ACTIVE, false)) {
            // Save the rider's state first (commit: survives a kill right after).
            val old = n.notificationPolicy
            prefs.edit()
                .putBoolean(KEY_ACTIVE, true)
                .putInt(KEY_FILTER, n.currentInterruptionFilter)
                .putInt(KEY_CATS, old?.priorityCategories ?: -1)
                .putInt(KEY_CALLS, old?.priorityCallSenders ?: -1)
                .putInt(KEY_MSGS, old?.priorityMessageSenders ?: -1)
                .putInt(KEY_VISUAL, old?.suppressedVisualEffects ?: -1)
                .commit()
        }
        var cats = NotificationManager.Policy.PRIORITY_CATEGORY_CALLS or
            NotificationManager.Policy.PRIORITY_CATEGORY_REPEAT_CALLERS
        var visual = NotificationManager.Policy.SUPPRESSED_EFFECT_PEEK
        if (Build.VERSION.SDK_INT >= 28) {
            cats = cats or NotificationManager.Policy.PRIORITY_CATEGORY_ALARMS or
                NotificationManager.Policy.PRIORITY_CATEGORY_MEDIA
            visual = visual or NotificationManager.Policy.SUPPRESSED_EFFECT_FULL_SCREEN_INTENT
        }
        try {
            n.notificationPolicy = NotificationManager.Policy(
                cats,
                NotificationManager.Policy.PRIORITY_SENDERS_ANY,
                NotificationManager.Policy.PRIORITY_SENDERS_STARRED,
                visual
            )
        } catch (e: Exception) {
            Log.w(TAG, "focus policy refused: ${e.javaClass.simpleName}")
        }
        n.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
        prefs.edit().putInt(KEY_SET, NotificationManager.INTERRUPTION_FILTER_PRIORITY).commit()
        Log.i(TAG, "focus on")
        return mapOf("ok" to true)
    }

    /** Puts the rider's Do Not Disturb state back. True when something was restored. */
    private fun restore(why: String): Boolean {
        if (!prefs.getBoolean(KEY_ACTIVE, false)) return false
        val n = nm()
        var restored = false
        if (n != null && n.isNotificationPolicyAccessGranted) {
            try {
                val cats = prefs.getInt(KEY_CATS, -1)
                if (cats >= 0) {
                    val visual = prefs.getInt(KEY_VISUAL, -1)
                    n.notificationPolicy = if (visual >= 0) {
                        NotificationManager.Policy(cats, prefs.getInt(KEY_CALLS, 0), prefs.getInt(KEY_MSGS, 0), visual)
                    } else {
                        NotificationManager.Policy(cats, prefs.getInt(KEY_CALLS, 0), prefs.getInt(KEY_MSGS, 0))
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "focus policy restore refused: ${e.javaClass.simpleName}")
            }
            // Only when the filter is still the one we set: never undo the rider's own change.
            val set = prefs.getInt(KEY_SET, NotificationManager.INTERRUPTION_FILTER_PRIORITY)
            if (n.currentInterruptionFilter == set) {
                val saved = prefs.getInt(KEY_FILTER, NotificationManager.INTERRUPTION_FILTER_ALL)
                val target = if (saved == NotificationManager.INTERRUPTION_FILTER_UNKNOWN) NotificationManager.INTERRUPTION_FILTER_ALL else saved
                n.setInterruptionFilter(target)
                restored = true
            }
        }
        // Without access any more (the rider revoked it), nothing can be changed: the state is dropped
        // so a stale flag never tries again forever.
        prefs.edit().clear().commit()
        Log.i(TAG, "focus off ($why) restored=$restored")
        return restored
    }

    private fun openAccessSettings(): Boolean {
        return try {
            val i = Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(i)
            true
        } catch (e: Exception) {
            false
        }
    }

    /** The engine is going away (app closed): focus never outlives the app. */
    fun dispose() {
        try { restore("dispose") } catch (_: Exception) {}
    }

    companion object {
        private const val TAG = "CoRouteFocus"
        private const val PREFS = "coroute_focus_mode"
        private const val KEY_ACTIVE = "active"
        private const val KEY_FILTER = "savedFilter"
        private const val KEY_SET = "setFilter"
        private const val KEY_CATS = "savedCats"
        private const val KEY_CALLS = "savedCalls"
        private const val KEY_MSGS = "savedMsgs"
        private const val KEY_VISUAL = "savedVisual"
    }
}
