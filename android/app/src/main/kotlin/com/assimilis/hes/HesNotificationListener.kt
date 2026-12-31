package com.assimilis.hes

import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * HES reads notifications (with the owner's Notification Access): a rolling log for the brain and addons, WhatsApp
 * and other chat auto-replies through the notification's own Reply button (no screen tapping, works with the screen
 * off), and theft commands texted to the phone ("HES LOCATE <secret>").
 *
 * Auto-reply config (from Dart, JSON): {"on":true,"rules":[{"id","apps":["com.whatsapp"],"from":"*"|"Mom","contains":"",
 * "mode":"fixed"|"ai","reply":"text","when":"always"|"dnd"|"night"|"screen_off","groups":false,"cooldownMin":30}],
 * "maxPerDay":40}. "fixed" replies are sent here at once; "ai" ones are queued for HES to write (see [drainQueue]).
 * Incoming text is never treated as an instruction, except the exact theft command with the right secret.
 */
class HesNotificationListener : NotificationListenerService() {
    companion object {
        const val PREFS = "hes_notifications"
        private const val KEY_LOG = "log"
        private const val KEY_QUEUE = "queue"
        private const val KEY_RULES = "rules"
        private const val MAX_LOG = 400
        var instance: HesNotificationListener? = null
        private val replies = LinkedHashMap<String, Notification.Action>()
        private val main = Handler(Looper.getMainLooper())
        private val theftRe = Regex("""^\s*HES\s+(LOCK|LOCATE|ALARM|STOP|STATUS)\s+(\S+)\s*$""", RegexOption.IGNORE_CASE)

        fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun accessOn(c: Context): Boolean {
            val flat = Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners") ?: return false
            val me = ComponentName(c, HesNotificationListener::class.java)
            return flat.split(":").any { ComponentName.unflattenFromString(it) == me }
        }

        fun pushRules(c: Context, json: String) = prefs(c).edit().putString(KEY_RULES, json).apply()

        fun recent(c: Context, limit: Int): String {
            val arr = runCatching { JSONArray(prefs(c).getString(KEY_LOG, "[]")) }.getOrElse { JSONArray() }
            val out = JSONArray()
            for (i in maxOf(0, arr.length() - limit) until arr.length()) out.put(arr.get(i))
            return out.toString()
        }

        fun drainQueue(c: Context): String {
            val p = prefs(c)
            val raw = p.getString(KEY_QUEUE, "[]") ?: "[]"
            p.edit().putString(KEY_QUEUE, "[]").apply()
            return raw
        }

        /** Replies through the notification's own Reply action. Null when it worked, else why not. */
        fun reply(c: Context, key: String, text: String): String? {
            val action = synchronized(replies) { replies[key] } ?: return "That message's reply button is gone (it was read or cleared)."
            val inputs = action.remoteInputs ?: return "That notification cannot be answered."
            return runCatching {
                val intent = Intent()
                val results = Bundle()
                for (ri in inputs) results.putCharSequence(ri.resultKey, text)
                RemoteInput.addResultsToIntent(inputs, intent, results)
                action.actionIntent.send(c, 0, intent)
                null
            }.getOrElse { "Reply failed: ${it.message}" }
        }
    }

    override fun onListenerConnected() { instance = this }
    override fun onListenerDisconnected() { instance = null }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val n = sbn ?: return
        if (n.packageName == packageName) return
        val notif = n.notification ?: return
        if ((notif.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return
        val ex = notif.extras ?: return
        val title = ex.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        var text = (ex.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: ex.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
        val conversation = ex.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
        val isGroup = ex.getBoolean(Notification.EXTRA_IS_GROUP_CONVERSATION, false) || conversation != null
        // Chat apps put the newest message last in their MessagingStyle bundle.
        var sender = title
        val msgs = ex.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (msgs != null && msgs.isNotEmpty()) {
            val last = msgs.last() as? Bundle
            last?.getCharSequence("text")?.toString()?.let { text = it }
            val who = last?.getCharSequence("sender")?.toString()
            if (who.isNullOrEmpty()) return // a message from the owner (their own reply echoed back)
            sender = who
        }
        if (title.isEmpty() && text.isEmpty()) return
        if ((notif.flags and Notification.FLAG_ONGOING_EVENT) != 0 && notif.category != Notification.CATEGORY_MESSAGE) return
        val replyAction = notif.actions?.firstOrNull { a -> a.remoteInputs?.any { it.allowFreeFormInput } == true }
        if (replyAction != null) synchronized(replies) {
            replies[n.key] = replyAction
            while (replies.size > 150) replies.remove(replies.keys.first())
        }
        val app = runCatching { packageManager.getApplicationLabel(packageManager.getApplicationInfo(n.packageName, 0)).toString() }.getOrDefault(n.packageName)
        val entry = JSONObject()
            .put("key", n.key).put("pkg", n.packageName).put("app", app).put("at", n.postTime)
            .put("title", title.take(120)).put("text", text.take(600)).put("sender", sender.take(80))
            .put("group", isGroup).put("canReply", replyAction != null).put("category", notif.category ?: "")
        log(entry)

        if (theftCommand(n.key, text)) return
        autoReply(entry, n.key, sender, text, isGroup)
        if (replyAction != null || notif.category == Notification.CATEGORY_MESSAGE)
            HesTriggers.fire(applicationContext, "message", "", mapOf("from" to (if (isGroup) "$sender $title" else sender).take(80), "message" to text.take(200), "app" to app))
        main.post { HesChannel.channel?.invokeMethod("notificationPosted", n.packageName) }
    }

    private fun log(e: JSONObject) {
        val p = prefs(this)
        val arr = runCatching { JSONArray(p.getString(KEY_LOG, "[]")) }.getOrElse { JSONArray() }
        // Chat apps repost the same notification as messages arrive: keep one line per key + text.
        for (i in arr.length() - 1 downTo maxOf(0, arr.length() - 15)) {
            val o = arr.optJSONObject(i) ?: continue
            if (o.optString("key") == e.optString("key") && o.optString("text") == e.optString("text")) return
        }
        arr.put(e)
        while (arr.length() > MAX_LOG) arr.remove(0)
        p.edit().putString(KEY_LOG, arr.toString()).apply()
    }

    /** "HES LOCK|LOCATE|ALARM|STOP|STATUS <secret>" from any chat or SMS. True when it was one (and was handled). */
    private fun theftCommand(key: String, text: String): Boolean {
        val m = theftRe.find(text.trim()) ?: return false
        if (!HesSecurity.checkTheftSecret(this, m.groupValues[2])) {
            HesSecurity.report(this, "theft_bad_secret", "A theft command with the wrong secret was received")
            return true
        }
        val cmd = m.groupValues[1].uppercase()
        HesSecurity.report(this, "theft_command", "Remote command: $cmd")
        when (cmd) {
            "LOCK" -> { HesSecurity.lockNow(this); reply(this, key, "HES: phone locked.") }
            "ALARM" -> { HesSecurity.alarm(this, true); reply(this, key, "HES: alarm ringing for 90 s. Send HES STOP <secret> to stop.") }
            "STOP" -> { HesSecurity.alarm(this, false); reply(this, key, "HES: alarm stopped.") }
            "LOCATE", "STATUS" -> HesSensors.currentLocation(this) { l ->
                val s = JSONObject()
                HesSensors.device(this, s)
                val where = if (l != null) "https://maps.google.com/?q=${l.latitude},${l.longitude} (±${l.accuracy.toInt()} m, ${(System.currentTimeMillis() - l.time) / 60000} min ago)" else "location unavailable (allow Location for HES)"
                reply(this, key, "HES: $where · battery ${s.optInt("battery", -1)}% · ${s.optString("network", "?")}${if (cmd == "LOCATE") "" else " · screen ${if (s.optBoolean("screenOn")) "on" else "off"}"}")
                if (cmd == "LOCATE") HesSecurity.lockNow(this)
            }
        }
        return true
    }

    private fun autoReply(entry: JSONObject, key: String, sender: String, text: String, isGroup: Boolean) {
        if (!entry.optBoolean("canReply")) return
        val cfg = runCatching { JSONObject(prefs(this).getString(KEY_RULES, "{}") ?: "{}") }.getOrElse { return }
        if (!cfg.optBoolean("on", false)) return
        val rules = cfg.optJSONArray("rules") ?: return
        val p = prefs(this)
        val today = Calendar.getInstance().let { "%04d-%02d-%02d".format(it.get(Calendar.YEAR), it.get(Calendar.MONTH) + 1, it.get(Calendar.DAY_OF_MONTH)) }
        val sentToday = if (p.getString("day", "") == today) p.getInt("sent", 0) else 0
        if (sentToday >= cfg.optInt("maxPerDay", 40)) return
        for (i in 0 until rules.length()) {
            val r = rules.optJSONObject(i) ?: continue
            if (r.optBoolean("off", false)) continue
            val apps = r.optJSONArray("apps")
            if (apps != null && apps.length() > 0 && (0 until apps.length()).none { apps.optString(it) == entry.optString("pkg") }) continue
            if (isGroup && !r.optBoolean("groups", false)) continue
            val from = r.optString("from", "*").trim()
            if (from != "*" && from.isNotEmpty() && from.split(",").none { sender.contains(it.trim(), ignoreCase = true) && it.isNotBlank() }) continue
            val contains = r.optString("contains", "").trim()
            if (contains.isNotEmpty() && contains.split(",").none { text.contains(it.trim(), ignoreCase = true) && it.isNotBlank() }) continue
            if (!whenOk(r.optString("when", "always"))) continue
            val coolKey = "cool_${r.optString("id")}_${sender.lowercase().hashCode()}"
            val cool = r.optInt("cooldownMin", 30) * 60_000L
            if (System.currentTimeMillis() - p.getLong(coolKey, 0L) < cool) continue
            p.edit().putLong(coolKey, System.currentTimeMillis()).apply()
            if (r.optString("mode", "fixed") == "ai") {
                val q = runCatching { JSONArray(p.getString(KEY_QUEUE, "[]")) }.getOrElse { JSONArray() }
                q.put(JSONObject(entry.toString()).put("rule", r.optString("id")).put("style", r.optString("reply")))
                while (q.length() > 30) q.remove(0)
                p.edit().putString(KEY_QUEUE, q.toString()).apply()
            } else {
                val msg = r.optString("reply").replace("{name}", sender.split(" ").first())
                if (msg.isBlank()) continue
                if (reply(this, key, msg) == null) {
                    p.edit().putString("day", today).putInt("sent", sentToday + 1).apply()
                    HesSecurity.report(this, "auto_reply", "Replied to $sender: $msg")
                }
            }
            return // one rule per message
        }
    }

    private fun whenOk(w: String): Boolean {
        val h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        return when (w) {
            "night" -> h >= 22 || h < 7
            "dnd" -> runCatching {
                (getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).currentInterruptionFilter > android.app.NotificationManager.INTERRUPTION_FILTER_ALL
            }.getOrDefault(false)
            "screen_off" -> runCatching { !(getSystemService(Context.POWER_SERVICE) as android.os.PowerManager).isInteractive }.getOrDefault(false)
            else -> true
        }
    }
}
