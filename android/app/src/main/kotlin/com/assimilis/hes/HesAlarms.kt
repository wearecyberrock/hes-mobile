package com.assimilis.hes

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONObject

/**
 * HES alarms: exact `setAlarmClock` alarms that ring through Do Not Disturb as a full-screen [SYSTEM] wake quest.
 * Scheduled alarms are kept in prefs so they survive reboots (BootReceiver calls [restore]).
 */
object HesAlarms {
    private const val PREFS = "hes_alarms"
    const val CHANNEL = "hes_alarm_v1"
    const val NOTIF_ID = 4401
    const val EXTRA_ID = "hes_alarm_id"
    const val EXTRA_AT = "hes_alarm_at"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun pending(c: Context, id: String, at: Long, label: String, days: String = "", wake: Boolean = true): PendingIntent {
        val i = Intent(c, HesAlarmReceiver::class.java).apply {
            action = "com.assimilis.hes.ALARM.$id"
            putExtra(EXTRA_ID, id)
            putExtra(EXTRA_AT, at)
            putExtra("label", label)
            putExtra("days", days)
            putExtra("wake", wake)
        }
        return PendingIntent.getBroadcast(c, id.hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun canExact(c: Context): Boolean {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()
    }

    /** [days] = ISO weekdays "1,2,3" (Mon=1) for repeating alarms, empty for once. */
    fun schedule(c: Context, id: String, at: Long, label: String, days: String = "", wake: Boolean = true) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val show = PendingIntent.getActivity(
            c, 9001, Intent(c, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val p = pending(c, id, at, label, days, wake)
        if (canExact(c)) {
            am.setAlarmClock(AlarmManager.AlarmClockInfo(at, show), p)
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, p) // inexact fallback until the permission is granted
        }
        val all = JSONObject(prefs(c).getString("all", "{}") ?: "{}")
        all.put(id, JSONObject().put("at", at).put("label", label).put("days", days).put("wake", wake))
        prefs(c).edit().putString("all", all.toString()).apply()
    }

    fun cancel(c: Context, id: String) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        am.cancel(pending(c, id, 0, ""))
        val all = JSONObject(prefs(c).getString("all", "{}") ?: "{}")
        all.remove(id)
        prefs(c).edit().putString("all", all.toString()).apply()
    }

    fun restore(c: Context) {
        val all = JSONObject(prefs(c).getString("all", "{}") ?: "{}")
        val now = System.currentTimeMillis()
        for (id in all.keys()) {
            val o = all.optJSONObject(id) ?: continue
            val at = o.optLong("at")
            val days = o.optString("days", "")
            val next = if (at > now) at else nextRepeat(at, days, now)
            if (next != null) schedule(c, id, next, o.optString("label", "Wake up"), days, o.optBoolean("wake", true)) else cancel(c, id) // a one-shot missed while off
        }
    }

    /** Next time a repeating alarm (same clock time as [at]) rings after [after], or null for one-shot alarms. */
    fun nextRepeat(at: Long, days: String, after: Long): Long? {
        val wanted = days.split(",").mapNotNull { it.trim().toIntOrNull() }.toSet()
        if (wanted.isEmpty()) return null
        val base = java.util.Calendar.getInstance().apply { timeInMillis = at }
        val c = java.util.Calendar.getInstance().apply {
            timeInMillis = after
            set(java.util.Calendar.HOUR_OF_DAY, base.get(java.util.Calendar.HOUR_OF_DAY))
            set(java.util.Calendar.MINUTE, base.get(java.util.Calendar.MINUTE))
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        repeat(8) {
            val iso = ((c.get(java.util.Calendar.DAY_OF_WEEK) + 5) % 7) + 1 // Sunday=1 -> 7, Monday=2 -> 1
            if (c.timeInMillis > after && iso in wanted) return c.timeInMillis
            c.add(java.util.Calendar.DAY_OF_MONTH, 1)
        }
        return null
    }

    fun ensureChannel(c: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = c.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) != null) return
        val ch = NotificationChannel(CHANNEL, "HES alarms", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Wake alarms and other alarms set in HES"
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build(),
            )
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 600, 400, 600, 400, 600)
            setBypassDnd(true)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(ch)
    }

    /** Remembers the ringing alarm so the app can show the wake quest when it opens. */
    fun setRinging(c: Context, id: String, at: Long) =
        prefs(c).edit().putString("ringing", JSONObject().put("id", id).put("at", at).toString()).apply()

    fun takeRinging(c: Context): Map<String, Any>? {
        val raw = prefs(c).getString("ringing", null) ?: return null
        val o = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        return mapOf("id" to o.optString("id"), "at" to o.optLong("at"))
    }

    fun stopRinging(c: Context) {
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIF_ID)
        prefs(c).edit().remove("ringing").apply()
    }
}

class HesAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        val id = intent.getStringExtra(HesAlarms.EXTRA_ID) ?: return
        val at = intent.getLongExtra(HesAlarms.EXTRA_AT, System.currentTimeMillis())
        val label = intent.getStringExtra("label") ?: "Wake up"
        val days = intent.getStringExtra("days") ?: ""
        val wake = intent.getBooleanExtra("wake", true)
        // Re-arm repeating alarms right away, even if HES is never opened.
        HesAlarms.nextRepeat(at, days, System.currentTimeMillis() + 60_000)?.let { HesAlarms.schedule(c, id, it, label, days, wake) }
            ?: HesAlarms.cancel(c, id)
        HesAlarms.ensureChannel(c)
        HesAlarms.setRinging(c, id, at)
        val open = Intent(c, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(HesAlarms.EXTRA_ID, id)
            putExtra(HesAlarms.EXTRA_AT, at)
        }
        val full = PendingIntent.getActivity(c, 9002, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(c, HesAlarms.CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("[ SYSTEM ] $label")
            .setContentText(if (wake) "Wake quest active. Rise within 5 minutes for the reward." else "Open HES to mark it done or snooze it.")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setFullScreenIntent(full, true)
            .setContentIntent(full)
            .setOngoing(true)
            .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM), android.media.AudioManager.STREAM_ALARM)
            .build()
        n.flags = n.flags or android.app.Notification.FLAG_INSISTENT // keeps ringing until dismissed in HES
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(HesAlarms.NOTIF_ID, n)
    }
}
