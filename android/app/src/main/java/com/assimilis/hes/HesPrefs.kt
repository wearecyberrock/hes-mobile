package com.assimilis.hes

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Local private store for HES Mobile V2 pairing credentials, synced reflex rules,
 * offline journal queue, and buffered telemetry batches. Works with local Desktop LAN/Tailscale
 * AND optional VPS with automatic failover.
 */
class HesPrefs(context: Context) {
    private val sp: SharedPreferences = context.getSharedPreferences("hes_v2_prefs", Context.MODE_PRIVATE)

    var serverUrl: String
        get() = sp.getString("server_url", "")?.trim()?.trimEnd('/') ?: ""
        set(v) { sp.edit().putString("server_url", v.trim().trimEnd('/')).apply() }

    var fallbackUrl: String
        get() = sp.getString("fallback_url", "")?.trim()?.trimEnd('/') ?: ""
        set(v) { sp.edit().putString("fallback_url", v.trim().trimEnd('/')).apply() }

    var deviceId: String
        get() = sp.getString("device_id", "")?.trim() ?: ""
        set(v) { sp.edit().putString("device_id", v.trim()).apply() }

    var token: String
        get() = sp.getString("token", "")?.trim() ?: ""
        set(v) { sp.edit().putString("token", v.trim()).apply() }

    var hmacSecret: String
        get() = sp.getString("hmac_secret", "")?.trim() ?: ""
        set(v) { sp.edit().putString("hmac_secret", v.trim()).apply() }

    var lastSyncAt: Long
        get() = sp.getLong("last_sync_at", 0L)
        set(v) { sp.edit().putLong("last_sync_at", v).apply() }

    var lastSyncStatus: String
        get() = sp.getString("last_sync_status", "Not synced yet") ?: "Not synced yet"
        set(v) { sp.edit().putString("last_sync_status", v).apply() }

    val isPaired: Boolean
        get() = serverUrl.isNotBlank() && token.startsWith("hes_")

    fun importPairingBundle(rawJson: String): Boolean {
        val obj = JSONObject(rawJson.trim())
        val url = obj.optString("server_url", "").trim().trimEnd('/')
        val tok = obj.optString("token", "").trim()
        if (url.isBlank() || !tok.startsWith("hes_")) return false
        serverUrl = url
        fallbackUrl = obj.optString("fallback_url", "").trim().trimEnd('/')
        deviceId = obj.optString("device_id", "")
        token = tok
        hmacSecret = obj.optString("hmac_secret", "")
        return true
    }

    fun getRules(): JSONArray {
        val raw = sp.getString("rules_json", null)
        if (!raw.isNullOrBlank()) {
            try { return JSONArray(raw) } catch (_: Exception) {}
        }
        // Built-in safe starter defaults before first sync
        return JSONArray("""[
          {"id":"rule-adult-guard","name":"Clean Focus Guard","kind":"domain_watch","enabled":true,"mode":"hard","force_exit_app":true,"lock_seconds":30,"cooldown_sec":120,"patterns":["pornhub","xvideos","xnxx","onlyfans"],"message":"Stop. Protect your discipline and your streak.","quest_title":"Emergency Reset: 20 push-ups"},
          {"id":"rule-bedtime-guard","name":"Bedtime Recovery Guard","kind":"bedtime","enabled":true,"mode":"soft","force_exit_app":false,"lock_seconds":0,"cooldown_sec":1800,"start_hhmm":"23:30","end_hhmm":"05:30","patterns":[],"message":"Past bedtime. Sleep compounds your looks, mood, and focus.","quest_title":"Lights out now"}
        ]""")
    }

    fun saveRules(rules: JSONArray) {
        sp.edit().putString("rules_json", rules.toString()).apply()
    }

    @Synchronized
    fun enqueueTelemetry(item: JSONObject) {
        val arr = getQueuedTelemetry()
        arr.put(item)
        // Keep queue bounded so offline periods never bloat memory
        val trimmed = JSONArray()
        val start = (arr.length() - 200).coerceAtLeast(0)
        for (i in start until arr.length()) trimmed.put(arr.get(i))
        sp.edit().putString("telemetry_queue", trimmed.toString()).apply()
    }

    @Synchronized
    fun getQueuedTelemetry(): JSONArray {
        val raw = sp.getString("telemetry_queue", "[]") ?: "[]"
        return try { JSONArray(raw) } catch (_: Exception) { JSONArray() }
    }

    @Synchronized
    fun clearQueuedTelemetry() {
        sp.edit().putString("telemetry_queue", "[]").apply()
    }

    @Synchronized
    fun enqueueOfflineJournal(text: String, mood: Int?) {
        val arr = getOfflineJournalQueue()
        val obj = JSONObject()
        obj.put("text", text)
        if (mood != null) obj.put("mood", mood)
        obj.put("at", System.currentTimeMillis() / 1000.0)
        obj.put("source", "android")
        arr.put(obj)
        sp.edit().putString("journal_queue", arr.toString()).apply()
    }

    @Synchronized
    fun getOfflineJournalQueue(): JSONArray {
        val raw = sp.getString("journal_queue", "[]") ?: "[]"
        return try { JSONArray(raw) } catch (_: Exception) { JSONArray() }
    }

    @Synchronized
    fun saveOfflineJournalQueue(arr: JSONArray) {
        sp.edit().putString("journal_queue", arr.toString()).apply()
    }

    fun getLastTriggerAt(ruleId: String): Long = sp.getLong("trig_$ruleId", 0L)
    fun setLastTriggerAt(ruleId: String, atMs: Long) { sp.edit().putLong("trig_$ruleId", atMs).apply() }

    fun hasShownPopup(popupId: String): Boolean = sp.getBoolean("shown_$popupId", false)
    fun markPopupShown(popupId: String) { sp.edit().putBoolean("shown_$popupId", true).apply() }
}
