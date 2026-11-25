package space.devmonks.coroute_app

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

/**
 * v3.57.7 trips in the phone calendar (MethodChannel "coroute/calendar"; Dart TripCalendarSync).
 *
 * Writes ONLY CoRoute's own trip events, into the phone's primary writable calendar, and never reads other events
 * (the calendar list is read once to find where to write). The rider grants calendar access once in the app;
 * without it every call answers NO_PERMISSION and nothing is written.
 *
 * Methods:
 *   upsert {eventId?, title, startMs, endMs, location, description, reminderMin} -> eventId (String) or null.
 *          An eventId the rider deleted in their calendar app is written again as a new event.
 *   remove {eventId} -> Boolean (true also when it was already gone).
 * Logs carry no trip names or places.
 */
class CalendarChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    private val app = context.applicationContext

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (!allowed()) {
            result.error("NO_PERMISSION", "Calendar access is off", null)
            return
        }
        try {
            when (call.method) {
                "upsert" -> result.success(upsert(call))
                "remove" -> result.success(remove(call.argument<String>("eventId")))
                else -> result.notImplemented()
            }
        } catch (e: SecurityException) {
            result.error("NO_PERMISSION", "Calendar access is off", null)
        } catch (e: Exception) {
            Log.w(TAG, "calendar ${call.method} failed: ${e.javaClass.simpleName}")
            result.success(null)
        }
    }

    private fun allowed(): Boolean =
        app.checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
            app.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    /** The primary visible calendar the rider can write to, else the first writable visible one; -1 = none. */
    private fun calendarId(): Long {
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.IS_PRIMARY,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL,
            CalendarContract.Calendars.VISIBLE,
        )
        var first = -1L
        app.contentResolver.query(CalendarContract.Calendars.CONTENT_URI, projection, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                val primary = c.getInt(1) == 1
                val access = c.getInt(2)
                val visible = c.getInt(3) == 1
                if (access < CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR || !visible) continue
                if (primary) return id
                if (first < 0) first = id
            }
        }
        return first
    }

    private fun exists(eventId: Long): Boolean {
        val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, eventId)
        app.contentResolver.query(uri, arrayOf(CalendarContract.Events._ID, CalendarContract.Events.DELETED), null, null, null)?.use { c ->
            return c.moveToFirst() && c.getInt(1) == 0
        }
        return false
    }

    private fun upsert(call: MethodCall): String? {
        val title = (call.argument<String>("title") ?: "").take(120)
        val start = (call.argument<Number>("startMs") ?: return null).toLong()
        val end = (call.argument<Number>("endMs") ?: return null).toLong()
        if (title.isBlank() || end <= start) return null
        val values = ContentValues().apply {
            put(CalendarContract.Events.TITLE, title)
            put(CalendarContract.Events.DTSTART, start)
            put(CalendarContract.Events.DTEND, end)
            put(CalendarContract.Events.EVENT_LOCATION, (call.argument<String>("location") ?: "").take(160))
            put(CalendarContract.Events.DESCRIPTION, (call.argument<String>("description") ?: "").take(400))
            put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
            put(CalendarContract.Events.HAS_ALARM, 1)
        }
        val old = call.argument<String>("eventId")?.toLongOrNull()
        if (old != null && exists(old)) {
            app.contentResolver.update(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, old), values, null, null)
            return old.toString()
        }
        val cal = calendarId()
        if (cal < 0) return null
        values.put(CalendarContract.Events.CALENDAR_ID, cal)
        val uri = app.contentResolver.insert(CalendarContract.Events.CONTENT_URI, values) ?: return null
        val id = ContentUris.parseId(uri)
        val minutes = (call.argument<Number>("reminderMin") ?: 60).toInt().coerceIn(0, 1440)
        app.contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, ContentValues().apply {
            put(CalendarContract.Reminders.EVENT_ID, id)
            put(CalendarContract.Reminders.MINUTES, minutes)
            put(CalendarContract.Reminders.METHOD, CalendarContract.Reminders.METHOD_ALERT)
        })
        return id.toString()
    }

    private fun remove(eventId: String?): Boolean {
        val id = eventId?.toLongOrNull() ?: return true
        app.contentResolver.delete(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), null, null)
        return true
    }

    companion object {
        private const val TAG = "CoRouteCalendar"
    }
}
