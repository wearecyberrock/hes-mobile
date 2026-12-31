package com.assimilis.hes

import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import org.json.JSONArray
import org.json.JSONObject

/**
 * Wakes HES for its scheduled jobs (lib/hes/engine/jobs.dart). A plain text message is sent right here, so it goes out
 * on time with HES closed and the phone locked. Everything else starts HES, which does the job itself.
 *
 * Dart sends the whole list each time it changes ([sync]); only jobs the player said yes to are in it.
 */
object HesJobs {
    private const val PREFS = "hes_jobs"
    const val ACTION = "com.assimilis.hes.JOB"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun all(c: Context) = runCatching { JSONObject(prefs(c).getString("all", "{}") ?: "{}") }.getOrDefault(JSONObject())

    private fun pending(c: Context, id: String): PendingIntent = PendingIntent.getBroadcast(
        c, ("job:$id").hashCode(),
        Intent(c, HesJobReceiver::class.java).apply { action = "$ACTION.$id"; putExtra("id", id) },
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun arm(c: Context, id: String, at: Long) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val p = pending(c, id)
        if (HesAlarms.canExact(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, p) else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, p)
    }

    /** Replaces the list: [{id, at, days, title, to?, text?}]. to + text = a plain SMS sent from here. */
    fun sync(c: Context, raw: String) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val old = all(c)
        val list = runCatching { JSONArray(raw) }.getOrDefault(JSONArray())
        val next = JSONObject()
        // A one-time job that already got its moment never waits for a second one, whatever Dart still thinks.
        val fired = (prefs(c).getString("fired", "") ?: "").split("\n").toSet()
        for (i in 0 until list.length()) list.optJSONObject(i)?.let { if (it.optString("id") in fired) it.remove("when"); next.put(it.optString("id"), it) }
        for (id in old.keys()) if (!next.has(id)) am.cancel(pending(c, id))
        prefs(c).edit().putString("all", next.toString()).apply()
        val now = System.currentTimeMillis()
        for (id in next.keys()) {
            val at = next.getJSONObject(id).optLong("at")
            if (at > now) arm(c, id, at)
        }
    }

    fun restore(c: Context) {
        val now = System.currentTimeMillis()
        val l = all(c)
        for (id in l.keys()) {
            if (l.getJSONObject(id).has("when")) continue // waits for something, not for a time
            val at = l.getJSONObject(id).optLong("at")
            // One that came due while the phone was off: fire() decides if it is still worth doing.
            arm(c, id, if (at > now) at else now + 20_000)
        }
    }

    /** Whether the run of [id] planned for [at] was already taken. Marks it when not. */
    @Synchronized
    private fun take(c: Context, id: String, at: Long): Boolean {
        val done = (prefs(c).getString("done", "") ?: "").split("\n").filter { it.isNotEmpty() }
        val key = "$id@$at"
        if (key in done) return false
        prefs(c).edit().putString("done", (done + key).takeLast(200).joinToString("\n")).commit()
        return true
    }

    /** The time came (or Dart asks because Android held the alarm back). Texts go out here, once. */
    fun fire(c: Context, id: String) {
        val l = all(c)
        val j = l.optJSONObject(id) ?: return
        val at = j.optLong("at")
        val now = System.currentTimeMillis()
        if (at > now + 60_000) { arm(c, id, at); return }
        val to = j.optString("to")
        val text = j.optString("text")
        if (to.isNotEmpty() && text.isNotEmpty()) {
            if (now - at > JobRules.TEXT_LATE_MS) return // Dart tells the player it was missed
            if (!take(c, id, at)) return
            val err = HesChannel.sendSmsNow(c, to, text)
            report(c, JSONObject().put("id", id).put("at", at).put("ok", err == null).put("result", err ?: "Texted ${j.optString("name").ifEmpty { to }}: \"$text\""))
            HesAlarms.nextRepeat(at, j.optString("days"), now + 60_000)?.let {
                l.put(id, j.put("at", it))
                prefs(c).edit().putString("all", l.toString()).apply()
                arm(c, id, it)
            }
            tell()
            return
        }
        // HES itself does this one: keep the phone awake while it starts.
        (c.getSystemService(Context.POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hes:job").acquire(90_000)
        if (HesChannel.channel != null) tell() else runCatching {
            c.startActivity(Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP).putExtra("hes_job", id))
        }
    }

    private val answered = java.util.concurrent.ConcurrentHashMap<String, Long>()

    /** What a job waited for happened. It is due now; Dart is told the moment, so both agree on the run. */
    fun trigger(c: Context, kind: String, value: String, info: Map<String, String> = emptyMap()) {
        val l = all(c)
        val now = System.currentTimeMillis()
        val hit = l.keys().asSequence().filter { HesTriggers.matches(c, l.getJSONObject(it).optJSONObject("when"), kind, value, info) }
            .filter { kind != "message" || now - (answered[it] ?: 0L) > 15 * 60_000L } // two phones never answer each other in a circle
            .toList()
        if (kind == "message") hit.forEach { answered[it] = now }
        for (id in hit) {
            val o = l.getJSONObject(id).put("at", now)
            if (!o.optBoolean("always")) {
                o.remove("when")
                val fired = (prefs(c).getString("fired", "") ?: "").split("\n").filter { it.isNotEmpty() }
                prefs(c).edit().putString("fired", (fired + id).takeLast(100).joinToString("\n")).commit()
            }
            report(c, JSONObject().put("id", id).put("at", now).put("started", true))
        }
        if (hit.isEmpty()) return
        prefs(c).edit().putString("all", l.toString()).apply()
        for (id in hit) fire(c, id)
    }

    private fun tell() = Handler(Looper.getMainLooper()).post { runCatching { HesChannel.channel?.invokeMethod("jobDue", null) } }

    @Synchronized
    private fun report(c: Context, o: JSONObject) {
        val a = runCatching { JSONArray(prefs(c).getString("reports", "[]")) }.getOrDefault(JSONArray())
        prefs(c).edit().putString("reports", a.put(o).toString()).commit()
    }

    @Synchronized
    fun drain(c: Context): String {
        val r = prefs(c).getString("reports", "[]") ?: "[]"
        prefs(c).edit().remove("reports").commit()
        return r
    }

    fun locked(c: Context): Boolean = (c.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked
}

object JobRules {
    /** A text more than this late is not sent any more (the same limit as Jobs.grace in jobs.dart). */
    const val TEXT_LATE_MS = 45 * 60_000L
}

class HesJobReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        i.getStringExtra("id")?.let { HesJobs.fire(c.applicationContext, it) }
    }
}
