package com.assimilis.hes

import android.app.Activity
import android.app.role.RoleManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.telecom.Call
import android.telecom.CallScreeningService
import org.json.JSONArray
import org.json.JSONObject

/** Decides about one call. Pure, unit-tested. An app that may read contacts is also asked about calls from contacts. */
object CallRules {
    enum class Do { RING, SILENT, BLOCK }

    class Rules(val on: Boolean, val hidden: Boolean = true, val unknown: String = "ring", val numbers: List<String> = emptyList())

    /** [before] = when the same number last called. [known] = in the contacts, or nobody could look: only their own list blocks it. */
    fun decide(r: Rules, number: String, now: Long, before: Long, known: Boolean = false): Do {
        if (!r.on) return Do.RING
        val n = digits(number)
        if (n.isEmpty()) return if (r.hidden) Do.BLOCK else Do.RING
        if (r.numbers.any { same(digits(it), n) }) return Do.BLOCK
        if (known) return Do.RING
        if (before > 0 && now - before < 5 * 60_000) return Do.RING // twice in five minutes: somebody needs them
        return when (r.unknown) { "block" -> Do.BLOCK; "silent" -> Do.SILENT; else -> Do.RING }
    }

    fun digits(s: String) = s.filter { it.isDigit() }

    /** "876 555 0100" and "+1 876 555 0100" are the same phone. */
    fun same(a: String, b: String) = a.length >= 7 && b.length >= 7 && (a == b || a.endsWith(b) || b.endsWith(a))
}

class HesCallGuard : CallScreeningService() {
    override fun onScreenCall(d: Call.Details) {
        val ok = CallResponse.Builder()
        if (d.callDirection == Call.Details.DIRECTION_INCOMING) runCatching {
            val number = d.handle?.schemeSpecificPart.orEmpty()
            val p = prefs(this)
            val now = System.currentTimeMillis()
            val key = "last:${CallRules.digits(number)}"
            val what = CallRules.decide(rules(this), number, now, p.getLong(key, 0), known(number))
            val edit = p.edit()
            // Only the last hour's callers are remembered.
            p.all.filter { it.key.startsWith("last:") && now - ((it.value as? Long) ?: 0) > 3_600_000 }.keys.forEach(edit::remove)
            if (number.isNotEmpty()) edit.putLong(key, now)
            if (what != CallRules.Do.RING) {
                val log = runCatching { JSONArray(p.getString("log", "[]")) }.getOrDefault(JSONArray())
                val l = JSONArray().put(JSONObject().put("at", now).put("number", number).put("did", if (what == CallRules.Do.BLOCK) "blocked" else "no sound"))
                for (i in 0 until minOf(log.length(), 49)) l.put(log.get(i))
                edit.putString("log", l.toString())
            }
            edit.apply()
            when (what) {
                CallRules.Do.BLOCK -> ok.setDisallowCall(true).setRejectCall(true) // it stays in the call list, with a notification
                CallRules.Do.SILENT -> if (Build.VERSION.SDK_INT >= 29) ok.setSilenceCall(true)
                else -> {}
            }
        }
        respondToCall(d, ok.build())
    }

    /** Without the contacts permission Android itself keeps contacts away from here. When the look-up fails, the call rings. */
    private fun known(number: String): Boolean {
        if (number.isEmpty() || checkSelfPermission(android.Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) return false
        return runCatching {
            val u = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
            contentResolver.query(u, arrayOf(ContactsContract.PhoneLookup._ID), null, null, null)?.use { it.count > 0 } ?: true
        }.getOrDefault(true)
    }

    companion object {
        private fun prefs(c: Context) = c.getSharedPreferences("hes_calls", Context.MODE_PRIVATE)
        fun rules(c: Context) = runCatching {
            val j = JSONObject(prefs(c).getString("rules", "{}")!!)
            val l = j.optJSONArray("numbers") ?: JSONArray()
            CallRules.Rules(j.optBoolean("on"), j.optBoolean("hidden", true), j.optString("unknown", "ring"), (0 until l.length()).map { l.optString(it) })
        }.getOrDefault(CallRules.Rules(false))
        fun save(c: Context, json: String) = prefs(c).edit().putString("rules", json).apply()
        fun log(c: Context): String = prefs(c).getString("log", "[]")!!

        /** True when Android lets HES look at calls. Asks when it does not and [ask] is set. */
        fun ready(a: Activity, ask: Boolean): Boolean {
            if (Build.VERSION.SDK_INT < 29) return false
            val rm = a.getSystemService(RoleManager::class.java) ?: return false
            if (!rm.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING)) return false
            if (rm.isRoleHeld(RoleManager.ROLE_CALL_SCREENING)) return true
            if (ask) runCatching { @Suppress("DEPRECATION") a.startActivityForResult(rm.createRequestRoleIntent(RoleManager.ROLE_CALL_SCREENING), 7461) }
            return false
        }
    }
}
