package com.assimilis.hes

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL

/**
 * Authenticated HTTP client talking to either Local Desktop Assimilis (Wi-Fi / LAN / Tailscale — zero VPS!)
 * or optional remote VPS, with automatic primary -> fallback failover.
 */
class HesApiClient(private val prefs: HesPrefs) {
    data class ApiResult(val ok: Boolean, val status: Int, val body: JSONObject?, val setCookie: String?, val usedBase: String)

    private fun candidateBases(): List<String> {
        val list = mutableListOf<String>()
        if (prefs.serverUrl.isNotBlank()) list.add(prefs.serverUrl)
        if (prefs.fallbackUrl.isNotBlank() && prefs.fallbackUrl != prefs.serverUrl) list.add(prefs.fallbackUrl)
        return list
    }

    fun request(method: String, subPath: String, payload: JSONObject? = null): ApiResult {
        val token = prefs.token
        if (token.isBlank()) return ApiResult(false, 0, null, null, "")
        var last = ApiResult(false, 0, null, null, "")
        for (base in candidateBases()) {
            val res = requestOnce(base, method, subPath, token, payload)
            last = res
            if (res.ok) return res
            if (res.status == 401 || res.status == 403) return res
        }
        return last
    }

    private fun requestOnce(base: String, method: String, subPath: String, token: String, payload: JSONObject?): ApiResult {
        val fullUrl = "$base/assimilis-api/v1/hes/${subPath.trimStart('/')}"
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(fullUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = method
                connectTimeout = 6000
                readTimeout = 10000
                setRequestProperty("Authorization", "Bearer $token")
                setRequestProperty("Accept", "application/json")
                if (prefs.deviceId.isNotBlank()) setRequestProperty("X-HES-Device", prefs.deviceId)
                if (payload != null) {
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                }
            }
            if (payload != null) {
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(payload.toString()) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = if (stream != null) BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { it.readText() } else "{}"
            val parsed = try { JSONObject(text) } catch (_: Exception) { null }
            val cookie = conn.getHeaderField("Set-Cookie")
            ApiResult(code in 200..299, code, parsed, cookie, base)
        } catch (_: Exception) {
            ApiResult(false, 0, null, null, base)
        } finally {
            conn?.disconnect()
        }
    }

    fun fetchRules(): JSONArray? {
        val r = request("GET", "rules")
        return if (r.ok) r.body?.optJSONArray("rules") else null
    }

    fun pushTelemetry(items: JSONArray): Boolean {
        if (items.length() == 0) return true
        val body = JSONObject().apply {
            put("platform", "android")
            if (prefs.deviceId.isNotBlank()) put("device_id", prefs.deviceId)
            put("items", items)
        }
        return request("POST", "telemetry", body).ok
    }

    fun sendTrigger(ruleId: String, matched: String, pkg: String, domain: String): JSONObject? {
        val body = JSONObject().apply {
            put("rule_id", ruleId)
            put("matched", matched)
            put("app", pkg)
            put("domain", domain)
            put("platform", "android")
        }
        val r = request("POST", "trigger", body)
        return if (r.ok) r.body?.optJSONObject("popup") else null
    }

    fun fetchPendingPopups(): JSONArray? {
        val r = request("GET", "popups?status=pending")
        return if (r.ok) r.body?.optJSONArray("popups") else null
    }

    fun sendPopupAction(popupId: String, action: String, payload: JSONObject): Boolean {
        val body = JSONObject().apply {
            put("action", action)
            put("payload", payload)
        }
        return request("POST", "popups/$popupId/action", body).ok
    }

    fun sendJournalEntry(entry: JSONObject): Boolean {
        return request("POST", "journal", entry).ok
    }

    fun exchangeWebViewSession(): Pair<String, String?>? {
        val r = request("POST", "devices/session", JSONObject())
        return if (r.ok) Pair(r.usedBase, r.setCookie) else null
    }

    fun speak(text: String, persona: String = "jarvis"): JSONObject? {
        val body = JSONObject().apply {
            put("text", text.take(700))
            put("persona", persona)
        }
        val r = request("POST", "voice/speak", body)
        return if (r.ok) r.body else null
    }

    fun voiceReply(text: String, popupId: String = "", popupTitle: String = "", mode: String = "soft"): JSONObject? {
        val body = JSONObject().apply {
            put("text", text.take(1500))
            put("popup_id", popupId)
            put("popup_title", popupTitle)
            put("mode", mode)
            put("speak", true)
            put("persona", "jarvis")
        }
        val r = request("POST", "voice/reply", body)
        return if (r.ok) r.body else null
    }
}
