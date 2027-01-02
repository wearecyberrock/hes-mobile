package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.tts.TextToSpeech
import android.text.Editable
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/**
 * HES popups: reminders and alerts that HES, the Core or an add-on sets, shown at a set time even while HES is
 * closed, and harder to ignore each time they are ignored ([AlertLadder]).
 *
 * Each popup is a JSON spec (checked on the Dart side, `lib/hes/engine/alerts.dart`, and clamped again here) plus its
 * state, kept in prefs so it survives reboots ([restore]). An exact alarm fires [HesAlertReceiver]; the popup is drawn
 * as an accessibility overlay when the HES service is on and the screen is on ([AlertOverlay]), otherwise as a
 * heads-up notification with its buttons (full screen ones also open HES over the lock screen). What the owner did
 * (done, ignored, snoozed, a button, a watched app opened) is queued as events the Dart side drains.
 */
object HesAlerts {
    private const val PREFS = "hes_alerts"
    const val CHANNEL = "hes_popup_v1"
    const val EXTRA_ID = "hes_alert_id"
    const val ACTION_FIRE = "com.assimilis.hes.ALERT_FIRE"
    const val ACTION_BUTTON = "com.assimilis.hes.ALERT_BUTTON"
    const val ACTION_GONE = "com.assimilis.hes.ALERT_GONE"
    private const val MAX_EVENTS = 300

    private val main = Handler(Looper.getMainLooper())
    @Volatile private var watchCache: Map<String, List<String>>? = null
    private val lastWrong = HashMap<String, Long>()

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    @Synchronized fun all(c: Context): JSONObject =
        runCatching { JSONObject(prefs(c).getString("all", "{}") ?: "{}") }.getOrDefault(JSONObject())

    @Synchronized private fun save(c: Context, all: JSONObject) {
        prefs(c).edit().putString("all", all.toString()).apply()
        watchCache = null
    }

    // ── Spec ──

    private fun minuteOf(hm: String): Int? {
        val p = hm.trim().split(":")
        val h = p.getOrNull(0)?.toIntOrNull() ?: return null
        val m = p.getOrNull(1)?.toIntOrNull() ?: 0
        return if (h in 0..23 && m in 0..59) h * 60 + m else null
    }

    fun ladder(o: JSONObject): AlertLadder.Spec {
        val win = o.optString("window", "").split("-")
        val from = win.getOrNull(0)?.let { minuteOf(it) } ?: 0
        val to = win.getOrNull(1)?.let { minuteOf(it) } ?: from
        val days = HashSet<Int>()
        o.optJSONArray("days")?.let { a -> for (i in 0 until a.length()) a.optInt(i).takeIf { it in 1..7 }?.let { days.add(it) } }
        val esc = o.optJSONObject("escalate")
        return AlertLadder.Spec(
            every = o.optInt("every", 0).coerceIn(0, 7 * 24 * 60),
            after = o.optInt("after", 15).coerceIn(0, 24 * 60),
            escalate = esc?.optBoolean("on", true) ?: o.optBoolean("escalate", true),
            factor = (esc?.optDouble("factor", 0.5) ?: 0.5).let { if (it.isNaN()) 0.5 else it }.coerceIn(0.1, 1.0),
            minGap = (esc?.optInt("min", 5) ?: 5).coerceIn(1, 24 * 60),
            maxLevel = (esc?.optInt("max", 3) ?: 3).coerceIn(0, 5),
            style = o.optString("style", "card"),
            wait = (o.optJSONObject("hard")?.optInt("wait", 0) ?: 0).coerceIn(0, 120),
            days = days,
            from = from,
            to = to,
            doneMode = o.optString("done", ""),
            until = o.optLong("until", 0),
            anchor = o.optLong("at", 0),
            monthDay = o.optInt("monthDay", 0).coerceIn(0, 31),
        )
    }

    private fun state(o: JSONObject): AlertLadder.State {
        val s = o.optJSONObject("state") ?: JSONObject()
        return AlertLadder.State(
            level = s.optInt("level", 0),
            ignored = s.optInt("ignored", 0),
            streak = s.optInt("streak", 0),
            next = s.optLong("next", 0),
            ended = s.optBoolean("ended", false),
            pending = s.optBoolean("pending", false),
        )
    }

    private fun putState(o: JSONObject, st: AlertLadder.State) {
        val s = o.optJSONObject("state") ?: JSONObject()
        s.put("level", st.level).put("ignored", st.ignored).put("streak", st.streak).put("next", st.next)
            .put("ended", st.ended).put("pending", st.pending)
        o.put("state", s)
    }

    // ── API (HesChannel) ──

    /** Adds or replaces one popup. Its level and counts stay when the id is the same. Returns its next time. */
    fun set(c: Context, json: String): Long {
        val o = JSONObject(json)
        val id = o.optString("id").trim()
        require(id.isNotEmpty() && id.length <= 80) { "a popup needs an id" }
        val all = all(c)
        val old = all.optJSONObject(id)
        old?.optJSONObject("state")?.let { o.put("state", JSONObject(it.toString()).put("showing", false)) }
        val spec = ladder(o)
        val at = o.optLong("at", 0)
        val now = System.currentTimeMillis()
        val watchOnly = at <= 0 && spec.every <= 0
        val first = if (watchOnly) 0L else AlertLadder.fit(spec, if (at > 0) at else now + 1_000)
        val st = state(o).copy(next = first, ended = !watchOnly && first == 0L, pending = watchOnly || state(o).pending)
        o.put("watchOnly", watchOnly)
        putState(o, st)
        all.put(id, o)
        save(c, all)
        if (first > 0) schedule(c, id, first) else unschedule(c, id)
        return first
    }

    fun cancel(c: Context, id: String) {
        val all = all(c)
        all.remove(id)
        save(c, all)
        unschedule(c, id)
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId(id))
        AgentAccessibilityService.instance?.alerts?.dismiss(id)
    }

    fun list(c: Context): String {
        val out = JSONArray()
        val all = all(c)
        for (k in all.keys()) all.optJSONObject(k)?.let { out.put(it) }
        return out.toString()
    }

    /** Level reset: it starts gentle again. */
    fun resetLevel(c: Context, id: String) {
        val all = all(c)
        val o = all.optJSONObject(id) ?: return
        putState(o, state(o).copy(level = 0, streak = 0))
        save(c, all)
    }

    /** Something showed the owner is doing it wrong: one level up, and the popup now. */
    fun bump(c: Context, id: String, why: String): Boolean {
        val all = all(c)
        val o = all.optJSONObject(id) ?: return false
        val st = state(o)
        val spec = ladder(o)
        val lv = if (spec.escalate) minOf(spec.maxLevel, st.level + 1) else st.level
        putState(o, st.copy(level = lv, ignored = st.ignored + 1, streak = st.streak + 1, ended = false, pending = true))
        all.put(id, o)
        save(c, all)
        event(c, o, "wrong", why.take(200), lv)
        show(c, id, why)
        return true
    }

    fun drain(c: Context): String {
        synchronized(this) {
            val raw = prefs(c).getString("events", "[]") ?: "[]"
            prefs(c).edit().putString("events", "[]").apply()
            return raw
        }
    }

    /** After a reboot or an update: arm every popup again. A time missed while off shows soon. */
    fun restore(c: Context) {
        val all = all(c)
        val now = System.currentTimeMillis()
        for (id in all.keys()) {
            val o = all.optJSONObject(id) ?: continue
            val st = state(o)
            if (st.ended || st.next <= 0) continue
            val next = AlertLadder.restored(ladder(o), st, now)
            if (next > 0) {
                if (next != st.next) putState(o, st.copy(next = next))
                schedule(c, id, next)
            }
        }
        save(c, all)
    }

    /** The popup that is up and not answered (the screen was off, or no overlay): for HES's own popup page. */
    fun showing(c: Context): String? {
        val all = all(c)
        for (id in all.keys()) {
            val o = all.optJSONObject(id) ?: continue
            if (o.optJSONObject("state")?.optBoolean("showing") == true) return o.toString()
        }
        return null
    }

    // ── Scheduling ──

    private fun notifId(id: String) = 5100 + (id.hashCode() and 0x7ffff)

    private fun pending(c: Context, id: String): PendingIntent {
        val i = Intent(c, HesAlertReceiver::class.java).apply {
            action = "$ACTION_FIRE.$id"
            putExtra(EXTRA_ID, id)
        }
        return PendingIntent.getBroadcast(c, id.hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun schedule(c: Context, id: String, at: Long) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val p = pending(c, id)
        if (HesAlarms.canExact(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, p)
        else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, p)
    }

    private fun unschedule(c: Context, id: String) {
        (c.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pending(c, id))
    }

    // ── Events ──

    private fun event(c: Context, o: JSONObject, kind: String, detail: String = "", level: Int = state(o).level) {
        synchronized(this) {
            val a = runCatching { JSONArray(prefs(c).getString("events", "[]") ?: "[]") }.getOrDefault(JSONArray())
            a.put(JSONObject()
                .put("id", o.optString("id"))
                .put("owner", o.optString("owner", "hes"))
                .put("title", o.optString("title"))
                .put("kind", kind)
                .put("detail", detail)
                .put("level", level)
                .put("at", System.currentTimeMillis()))
            val keep = JSONArray()
            for (i in maxOf(0, a.length() - MAX_EVENTS) until a.length()) keep.put(a.get(i))
            prefs(c).edit().putString("events", keep.toString()).apply()
        }
        HesChannel.channel?.let { ch -> main.post { runCatching { ch.invokeMethod("alertEvent", null) } } }
    }

    // ── Showing ──

    /** The alarm fired (or a bump): draw it, and arm a fallback in case nobody answers. */
    fun show(c: Context, id: String, reason: String = "") {
        val all = all(c)
        val o = all.optJSONObject(id) ?: return
        val spec = ladder(o)
        val st = state(o)
        if (st.ended) return
        val now = System.currentTimeMillis()
        val svc = AgentAccessibilityService.instance
        val screenOn = (c.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
        val overlay = svc != null && screenOn
        // The fallback: if no answer ever comes (the overlay was killed, the notification sat there), it counts as
        // ignored and comes back. The overlay answers by itself sooner (banner 12 s, card 5 min, full 10 min).
        val look = AlertLadder.style(spec, st.level)
        schedule(c, id, now + if (overlay) (if (look == "full") 11 else 6) * 60_000L else 30 * 60_000L)
        o.optJSONObject("state")?.put("showing", true)?.put("shownAt", now)?.put("reason", reason)
            ?.put("shown", (o.optJSONObject("state")?.optInt("shown", 0) ?: 0) + 1)
        putState(o, st.copy(pending = true))
        all.put(id, o)
        save(c, all)
        event(c, o, "shown", reason)
        val view = payload(o, spec, st.level, reason)
        if (overlay) {
            svc!!.alerts.show(view)
            buzz(c, view)
        } else {
            notify(c, view)
        }
    }

    /** What the overlay or the notification draws, with the level's style, wait and senses. */
    private fun payload(o: JSONObject, spec: AlertLadder.Spec, level: Int, reason: String): JSONObject {
        val hard = o.optJSONObject("hard") ?: JSONObject()
        val info = o.optJSONObject("info")?.let { x -> x.keys().asSequence().associateWith { x.optString(it) } } ?: emptyMap()
        return JSONObject(o.toString())
            .put("title", TriggerRules.fill(o.optString("title"), info))
            .put("body", TriggerRules.fill(o.optString("body"), info))
            .put("level", level)
            .put("look", AlertLadder.style(spec, level))
            .put("waitNow", AlertLadder.wait(spec, level))
            .put("hold", hard.optInt("hold", 0).coerceIn(0, 10))
            .put("type", hard.optString("type", "").take(80))
            .put("buzz", AlertLadder.vibrates(level, o.optBoolean("vibrate", true)))
            .put("talk", AlertLadder.speaks(level, o.optBoolean("voice", false), spec.escalate))
            .put("reason", reason)
            .put("ignored", state(o).ignored)
    }

    /** The owner answered: [kind] is done | ignored | snooze | button; [button] the button's id. */
    fun respond(c: Context, id: String, kind: String, button: String = "", snoozeMin: Int = 10) {
        val all = all(c)
        val o = all.optJSONObject(id) ?: return
        val spec = ladder(o)
        val st = state(o)
        val now = System.currentTimeMillis()
        val outcome = when (kind) {
            "done" -> AlertLadder.Outcome.DONE
            "snooze" -> AlertLadder.Outcome.SNOOZE
            else -> AlertLadder.Outcome.IGNORED
        }
        var ns = AlertLadder.after(spec, st, outcome, now, snoozeMin)
        // Watch-only (no time of its own): it stays on guard, waiting for the next time the watched app opens.
        if (o.optBoolean("watchOnly")) ns = ns.copy(next = 0, ended = false, pending = true)
        o.optJSONObject("state")?.put("showing", false)?.put("last", kind)?.put("lastAt", now)
        putState(o, ns)
        all.put(id, o)
        save(c, all)
        event(c, o, kind, button, ns.level)
        (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId(id))
        if (ns.next > 0 && !ns.ended) schedule(c, id, ns.next) else unschedule(c, id)
        if (ns.ended && o.optBoolean("once", false)) cancel(c, id)
        // "When I get to the shop, remind me": answered once, it is over. "Every time" keeps it.
        if (kind == "done" && o.has("when") && !o.optBoolean("always")) cancel(c, id)
    }

    /** What a popup waited for happened (HesTriggers): it shows now, if its days and hours allow. */
    fun trigger(c: Context, kind: String, value: String, info: Map<String, String> = emptyMap()) {
        val all = all(c)
        val now = System.currentTimeMillis()
        for (id in all.keys().asSequence().toList()) {
            val o = all.optJSONObject(id) ?: continue
            if (!HesTriggers.matches(c, o.optJSONObject("when"), kind, value, info)) continue
            if (o.optJSONObject("state")?.optBoolean("showing") == true || !AlertLadder.allowed(ladder(o), now)) continue
            o.put("info", JSONObject(info as Map<*, *>)) // the words of what happened, for this showing
            all.put(id, o)
            save(c, all)
            show(c, id)
        }
    }

    /** A watched app came to the front while its popup is waiting to be done: that is doing it wrong. */
    fun onApp(c: Context, pkg: String?) {
        if (pkg.isNullOrEmpty() || pkg == c.packageName) return
        val cache = watchCache ?: run {
            val m = HashMap<String, MutableList<String>>()
            val all = all(c)
            for (id in all.keys()) {
                val w = all.optJSONObject(id)?.optJSONArray("watch") ?: continue
                for (i in 0 until w.length()) m.getOrPut(w.optString(i)) { mutableListOf() }.add(id)
            }
            watchCache = m
            m
        }
        val ids = cache[pkg] ?: return
        val now = System.currentTimeMillis()
        for (id in ids) {
            val o = all(c).optJSONObject(id) ?: continue
            val st = state(o)
            if (st.ended || !st.pending || o.optJSONObject("state")?.optBoolean("showing") == true) continue
            if (!AlertLadder.allowed(ladder(o), now)) continue
            if (now - (lastWrong[id] ?: 0L) < 90_000) continue
            lastWrong[id] = now
            bump(c, id, "You opened ${ScreenNames.label(c, pkg)}")
        }
    }

    /** The screen came on: draw any popup still waiting for an answer. */
    fun screenOn(c: Context) {
        val svc = AgentAccessibilityService.instance ?: return
        val all = all(c)
        for (id in all.keys()) {
            val o = all.optJSONObject(id) ?: continue
            if (o.optJSONObject("state")?.optBoolean("showing") != true) continue
            val st = state(o)
            svc.alerts.show(payload(o, ladder(o), st.level, o.optJSONObject("state")?.optString("reason") ?: ""))
            (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(notifId(id))
        }
    }

    // ── Senses ──

    fun buzz(c: Context, v: JSONObject) {
        val level = v.optInt("level")
        if (v.optBoolean("sound", true)) runCatching {
            RingtoneManager.getRingtone(c, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))?.play()
        }
        if (!v.optBoolean("buzz")) return
        val vib = c.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
        val pattern = when {
            level >= 3 -> longArrayOf(0, 700, 250, 700, 250, 700, 250, 700)
            level >= 2 -> longArrayOf(0, 500, 300, 500, 300, 500)
            else -> longArrayOf(0, 300, 200, 300)
        }
        runCatching {
            if (Build.VERSION.SDK_INT >= 26) vib.vibrate(VibrationEffect.createWaveform(pattern, -1)) else @Suppress("DEPRECATION") vib.vibrate(pattern, -1)
        }
    }

    // ── Notification fallback ──

    fun ensureChannel(c: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = c.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) != null) return
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "HES popups", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Reminders and alerts set by HES and its add-ons"
            enableVibration(true)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        })
    }

    private fun notify(c: Context, v: JSONObject) {
        ensureChannel(c)
        val id = v.optString("id")
        val look = v.optString("look")
        val open = Intent(c, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_ID, id)
        }
        val openP = PendingIntent.getActivity(c, notifId(id), open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val gone = PendingIntent.getBroadcast(
            c, notifId(id) + 1,
            Intent(c, HesAlertReceiver::class.java).setAction("$ACTION_GONE.$id").putExtra(EXTRA_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val tag = v.optString("tag", "REMINDER").ifEmpty { "REMINDER" }
        val b = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("[ $tag ] ${v.optString("title")}")
            .setContentText(v.optString("body"))
            .setStyle(NotificationCompat.BigTextStyle().bigText(listOf(v.optString("body"), v.optString("reason")).filter { it.isNotEmpty() }.joinToString("\n")))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setContentIntent(openP)
            .setDeleteIntent(gone)
            .setOngoing(look != "banner") // a card or full-screen popup cannot be swiped away
            .setAutoCancel(false)
            .setColor(parseColor(v.optString("color"), Color.parseColor("#4FC3F7")))
        if (look == "full") b.setFullScreenIntent(openP, true)
        // Buttons that need a wait, a hold or typing are only on the popup itself (HES opens it).
        val plain = v.optInt("waitNow") == 0 && v.optInt("hold") == 0 && v.optString("type").isEmpty()
        if (plain) {
            val bs = v.optJSONArray("buttons") ?: JSONArray()
            for (i in 0 until minOf(3, bs.length())) {
                val btn = bs.optJSONObject(i) ?: continue
                val bi = Intent(c, HesAlertReceiver::class.java)
                    .setAction("$ACTION_BUTTON.$id.$i")
                    .putExtra(EXTRA_ID, id)
                    .putExtra("button", btn.optString("id"))
                    .putExtra("as", btn.optString("as", "done"))
                    .putExtra("min", btn.optInt("min", 10))
                val bp = PendingIntent.getBroadcast(c, notifId(id) + 2 + i, bi, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                b.addAction(0, btn.optString("label", "OK"), bp)
            }
        }
        val n = b.build()
        if (v.optInt("level") >= 2) n.flags = n.flags or android.app.Notification.FLAG_INSISTENT
        runCatching { (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).notify(notifId(id), n) }
        if (v.optBoolean("buzz")) buzz(c, JSONObject(v.toString()).put("sound", false))
    }

    fun parseColor(s: String, d: Int): Int = runCatching { if (s.startsWith("#")) Color.parseColor(s) else d }.getOrDefault(d)

    /** What a button does: its `as` (done | ignore | snooze | open). */
    fun press(c: Context, id: String, button: String, asWhat: String, min: Int) {
        when (asWhat) {
            "snooze" -> respond(c, id, "snooze", button, min)
            "ignore" -> respond(c, id, "ignored", button)
            "open" -> {
                respond(c, id, "done", button)
                c.startActivity(Intent(c, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    putExtra("hes_alert_open", id)
                })
            }
            else -> respond(c, id, "done", button)
        }
    }
}

/** App labels for "You opened TikTok". */
object ScreenNames {
    fun label(c: Context, pkg: String): String = runCatching {
        val pm = c.packageManager
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    }.getOrDefault(pkg)
}

class HesAlertReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        val id = intent.getStringExtra(HesAlerts.EXTRA_ID) ?: return
        val a = intent.action ?: return
        when {
            a.startsWith(HesAlerts.ACTION_BUTTON) -> HesAlerts.press(
                c, id, intent.getStringExtra("button") ?: "", intent.getStringExtra("as") ?: "done", intent.getIntExtra("min", 10),
            )
            a.startsWith(HesAlerts.ACTION_GONE) -> HesAlerts.respond(c, id, "ignored", "swiped away")
            else -> {
                // The fallback alarm of a popup that is still up and unanswered: it was ignored, then it shows again.
                val o = HesAlerts.all(c).optJSONObject(id) ?: return
                if (o.optJSONObject("state")?.optBoolean("showing") == true) {
                    AgentAccessibilityService.instance?.alerts?.dismiss(id)
                    HesAlerts.respond(c, id, "ignored", "no answer")
                } else {
                    HesAlerts.show(c, id)
                }
            }
        }
    }
}

/**
 * Draws popups as accessibility overlays (no extra permission), one at a time; others wait in line.
 * banner: a strip at the top that hides itself after 12 s (ignored unless tapped);
 * card: a dimmed screen with a card and a ✕ (closing it is ignoring it);
 * full: the whole screen in the popup's colour, no ✕: only its buttons.
 * Buttons can wait (a countdown), need holding, or need a phrase typed first.
 */
class AlertOverlay(private val service: AccessibilityService) {
    private val handler = Handler(Looper.getMainLooper())
    private var view: View? = null
    private var currentId: String? = null
    private val queue = ArrayList<JSONObject>()
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private val timers = ArrayList<Runnable>()

    private fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), service.resources.displayMetrics).toInt()
    private fun wm() = service.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    fun show(v: JSONObject) = handler.post {
        val id = v.optString("id")
        if (currentId == id) { draw(v); return@post }
        queue.removeAll { it.optString("id") == id }
        if (view != null) queue.add(v) else draw(v)
    }

    fun dismiss(id: String) = handler.post {
        queue.removeAll { it.optString("id") == id }
        if (currentId == id) hide()
    }

    fun stop() = handler.post {
        hide()
        queue.clear()
        tts?.shutdown()
        tts = null
    }

    private fun hide() {
        timers.forEach { handler.removeCallbacks(it) }
        timers.clear()
        view?.let { runCatching { wm().removeView(it) } }
        view = null
        currentId = null
        if (queue.isNotEmpty()) draw(queue.removeAt(0))
    }

    private fun later(ms: Long, r: () -> Unit) {
        val run = Runnable { r() }
        timers.add(run)
        handler.postDelayed(run, ms)
    }

    private fun answer(id: String, kind: String, button: String = "", asWhat: String = "", min: Int = 10) {
        hide()
        Thread {
            if (kind == "press") HesAlerts.press(service, id, button, asWhat, min) else HesAlerts.respond(service, id, kind, button, min)
        }.start()
    }

    private fun say(text: String) {
        if (tts == null) {
            tts = TextToSpeech(service) { ok ->
                ttsReady = ok == TextToSpeech.SUCCESS
                if (ttsReady) {
                    tts?.language = Locale.UK
                    tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "hes-alert")
                }
            }
        } else if (ttsReady) {
            tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "hes-alert")
        }
    }

    private fun draw(v: JSONObject) {
        timers.forEach { handler.removeCallbacks(it) }
        timers.clear()
        view?.let { runCatching { wm().removeView(it) } }
        view = null
        val id = v.optString("id")
        currentId = id
        val look = v.optString("look", "card")
        val level = v.optInt("level")
        val accent = HesAlerts.parseColor(v.optString("color"), Color.parseColor(if (level >= 2) "#FF5252" else "#4FC3F7"))
        val bg = HesAlerts.parseColor(v.optString("bg"), Color.parseColor("#F20A0D14"))
        val phrase = v.optString("type")
        val wait = v.optInt("waitNow")
        val hold = v.optInt("hold")
        val tag = v.optString("tag", "REMINDER").ifEmpty { "REMINDER" }
        if (v.optBoolean("talk")) say("${v.optString("title")}. ${v.optString("body")}".take(400))

        val card = LinearLayout(service).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(16), dp(20), dp(16))
            background = GradientDrawable().apply {
                setColor(bg)
                setStroke(dp(if (level >= 2) 3 else 2), accent)
                cornerRadius = dp(if (look == "full") 0 else 10).toFloat()
            }
        }
        val head = LinearLayout(service).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(TextView(service).apply {
            text = buildString {
                append("[ ").append(tag.uppercase())
                if (level > 0) append(" · LVL ").append(level)
                val ig = v.optInt("ignored")
                if (ig > 0) append(" · IGNORED ").append(ig).append("×")
                append(" ]")
            }
            setTextColor(accent)
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            letterSpacing = 0.1f
        }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        if (look == "card") {
            val x = TextView(service).apply {
                text = "✕"
                setTextColor(Color.parseColor("#80E6F7FF"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
                setPadding(dp(12), 0, 0, 0)
                isEnabled = wait == 0
                alpha = if (wait == 0) 1f else 0.3f
                setOnClickListener { answer(id, "ignored", "closed") }
            }
            head.addView(x)
            if (wait > 0) later(wait * 1000L) { x.isEnabled = true; x.alpha = 1f }
        }
        card.addView(head)
        card.addView(TextView(service).apply {
            text = v.optString("title")
            setTextColor(Color.parseColor("#E6F7FF"))
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, if (look == "full") 26f else if (look == "card") 19f else 15f)
            setPadding(0, dp(8), 0, 0)
        })
        val body = v.optString("body")
        if (body.isNotEmpty()) card.addView(TextView(service).apply {
            text = body
            setTextColor(Color.parseColor("#CCE6F7FF"))
            typeface = Typeface.MONOSPACE
            setTextSize(TypedValue.COMPLEX_UNIT_SP, if (look == "full") 17f else 14f)
            setPadding(0, dp(6), 0, 0)
            if (look == "banner") maxLines = 3
        })
        val reason = v.optString("reason")
        if (reason.isNotEmpty()) card.addView(TextView(service).apply {
            text = "⚠ $reason"
            setTextColor(Color.parseColor("#FFB74D"))
            typeface = Typeface.MONOSPACE
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(0, dp(6), 0, 0)
        })
        var typed: EditText? = null
        if (phrase.isNotEmpty() && look != "banner") {
            card.addView(TextView(service).apply {
                text = "Type: \"$phrase\""
                setTextColor(accent)
                typeface = Typeface.MONOSPACE
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setPadding(0, dp(10), 0, 0)
            })
            typed = EditText(service).apply {
                setTextColor(Color.WHITE)
                setHintTextColor(Color.parseColor("#66FFFFFF"))
                hint = phrase
                typeface = Typeface.MONOSPACE
                setSingleLine(true)
            }
            card.addView(typed)
        }
        val row = LinearLayout(service).apply {
            orientation = if (look == "full") LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
            gravity = Gravity.END
            setPadding(0, dp(10), 0, 0)
        }
        val buttons = v.optJSONArray("buttons") ?: JSONArray().put(JSONObject().put("id", "done").put("label", "DONE").put("as", "done"))
        val gated = ArrayList<Pair<Button, JSONObject>>()
        fun ready(btn: JSONObject): Boolean {
            val needsPhrase = phrase.isNotEmpty() && btn.optString("as", "done") == "done" && look != "banner"
            return !needsPhrase || typed?.text?.toString()?.trim()?.equals(phrase.trim(), ignoreCase = true) == true
        }
        var waiting = wait > 0
        fun refresh() {
            for ((b, btn) in gated) {
                val ok = !waiting && ready(btn)
                b.isEnabled = ok
                b.alpha = if (ok) 1f else 0.4f
            }
        }
        for (i in 0 until minOf(3, buttons.length())) {
            val btn = buttons.optJSONObject(i) ?: continue
            val label = btn.optString("label", "OK").uppercase()
            val b = Button(service).apply {
                text = if (hold > 0) "$label (HOLD ${hold}s)" else label
                setTextColor(accent)
                background = GradientDrawable().apply { setColor(Color.TRANSPARENT); setStroke(dp(1), accent); cornerRadius = dp(6).toFloat() }
                typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                setAllCaps(false)
            }
            val go = { answer(id, "press", btn.optString("id"), btn.optString("as", "done"), btn.optInt("min", 10)) }
            if (hold > 0) {
                var down = 0L
                b.setOnTouchListener { _, e ->
                    if (!b.isEnabled) return@setOnTouchListener true
                    when (e.action) {
                        MotionEvent.ACTION_DOWN -> { down = System.currentTimeMillis(); b.text = "$label …" }
                        MotionEvent.ACTION_UP -> {
                            if (System.currentTimeMillis() - down >= hold * 1000L) {
                                go()
                            } else {
                                b.text = "$label (HOLD ${hold}s)"
                            }
                        }
                        MotionEvent.ACTION_CANCEL -> b.text = "$label (HOLD ${hold}s)"
                    }
                    true
                }
            } else {
                b.setOnClickListener { go() }
            }
            val lp = if (look == "full") LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            else LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            lp.setMargins(dp(6), dp(4), 0, dp(4))
            row.addView(b, lp)
            gated.add(b to btn)
        }
        card.addView(row)
        if (waiting) {
            val counter = TextView(service).apply {
                setTextColor(Color.parseColor("#99E6F7FF"))
                typeface = Typeface.MONOSPACE
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                gravity = Gravity.END
            }
            card.addView(counter)
            for (s in 0..wait) later(s * 1000L) {
                val left = wait - s
                counter.text = if (left > 0) "Buttons work in ${left}s" else ""
                if (left == 0) { waiting = false; refresh() }
            }
        }
        typed?.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) = refresh()
        })
        refresh()

        val focusable = typed != null
        val baseFlags = if (focusable) 0 else WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        val root: View
        val lp: WindowManager.LayoutParams
        when (look) {
            "banner" -> {
                root = card
                card.setOnClickListener { answer(id, "press", "done", "done") }
                lp = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
                    PixelFormat.TRANSLUCENT,
                ).apply { gravity = Gravity.TOP; y = dp(36); horizontalMargin = 0.03f }
                later(12_000) { if (currentId == id) answer(id, "ignored", "not tapped") }
            }
            "full" -> {
                root = ScrollView(service).apply {
                    isFillViewport = true
                    setBackgroundColor(Color.argb(250, Color.red(bg) / 2, Color.green(bg) / 2, Color.blue(bg) / 2))
                    addView(LinearLayout(service).apply {
                        orientation = LinearLayout.VERTICAL
                        gravity = Gravity.CENTER
                        setPadding(dp(16), dp(48), dp(16), dp(48))
                        addView(card)
                    })
                }
                lp = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    baseFlags or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT,
                )
                later(10 * 60_000L) { if (currentId == id) answer(id, "ignored", "no answer") }
            }
            else -> {
                root = LinearLayout(service).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER
                    setBackgroundColor(Color.parseColor("#B3000000"))
                    setPadding(dp(20), dp(20), dp(20), dp(20))
                    addView(card)
                }
                lp = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    baseFlags or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT,
                )
                later(5 * 60_000L) { if (currentId == id) answer(id, "ignored", "no answer") }
            }
        }
        if (focusable) lp.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
        if (runCatching { wm().addView(root, lp) }.isSuccess) {
            view = root
        } else {
            currentId = null
            Thread { HesAlerts.respond(service, id, "ignored", "could not draw") }.start()
        }
    }
}
