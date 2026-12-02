package com.assimilis.hes

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import kotlin.math.abs

/**
 * Background WorkManager worker that polls Assimilis V2 `/hes/alerts` while the app is
 * closed and raises high-priority Manhwa `[ SYSTEM ]` notifications for new alarms/pings.
 */
class HesAlertWorker(appContext: Context, params: WorkerParameters) : Worker(appContext, params) {

    companion object {
        const val PREFS_NAME = "hes_bg_alerts"
        const val KEY_URL = "url"
        const val KEY_USER = "username"
        const val KEY_PASS = "password"
        const val KEY_SEEN = "seen_ids"
        const val WORK_NAME = "hes_periodic_alerts"
        private const val ALARM_CHANNEL = "hes_system_alerts"
        private const val PING_CHANNEL = "hes_system_pings"
    }

    override fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val baseUrl = prefs.getString(KEY_URL, "")?.trim()?.trimEnd('/') ?: ""
        val username = prefs.getString(KEY_USER, "")?.trim() ?: ""
        val password = prefs.getString(KEY_PASS, "") ?: ""
        if (baseUrl.isEmpty() || username.isEmpty() || password.isEmpty()) {
            return Result.success()
        }

        val origin = originOf(baseUrl) ?: return Result.success()
        val prefixes = listOf("/assimilis-api/v1", "/v1")
        var cookieHeader: String? = null
        var activePrefix: String? = null

        for (prefix in prefixes) {
            val loginRes = postJson(
                "$baseUrl$prefix/login",
                origin,
                null,
                JSONObject().put("username", username).put("password", password).toString()
            )
            if (loginRes.code == 404) continue
            if (loginRes.code in 200..299 && loginRes.cookies.isNotEmpty()) {
                cookieHeader = loginRes.cookies
                activePrefix = prefix
                break
            }
            // Auth failure or 429: don't spin aggressively.
            return Result.success()
        }

        if (cookieHeader == null || activePrefix == null) {
            return Result.retry()
        }

        val alertsRes = getJson("$baseUrl$activePrefix/hes/alerts", origin, cookieHeader)
        if (alertsRes.code !in 200..299 || alertsRes.body.isEmpty()) {
            return Result.retry()
        }

        try {
            val root = JSONObject(alertsRes.body)
            val alerts = root.optJSONObject("alerts") ?: return Result.success()
            val nowSec = alerts.optDouble("server_time", System.currentTimeMillis() / 1000.0)
            val seen = (prefs.getStringSet(KEY_SEEN, emptySet()) ?: emptySet()).toMutableSet()
            var changed = false

            val alarms = alerts.optJSONArray("alarms")
            if (alarms != null) {
                for (i in 0 until alarms.length()) {
                    val item = alarms.optJSONObject(i) ?: continue
                    val key = item.optString("key", item.optString("text", ""))
                    if (key.isEmpty() || seen.contains(key)) continue
                    seen.add(key)
                    changed = true
                    val text = item.optString("text", "You have an urgent HES directive.")
                    showNotification(
                        id = abs(key.hashCode()) % 100000 + 20000,
                        title = "[ SYSTEM ] URGENT DIRECTIVE",
                        body = text,
                        alarm = true
                    )
                }
            }

            val notes = alerts.optJSONArray("notifications")
            if (notes != null) {
                for (i in 0 until notes.length()) {
                    val item = notes.optJSONObject(i) ?: continue
                    val at = item.optDouble("at", 0.0)
                    if (at < nowSec - 15 * 60) continue
                    val key = item.optString("key", "${at}_${item.optString("text", "")}")
                    if (key.isEmpty() || seen.contains(key)) continue
                    seen.add(key)
                    changed = true
                    val isAlarm = item.optString("kind", "") == "penalty" || item.optString("kind", "") == "quest_due"
                    val text = item.optString("text", "You have a new HES notice.")
                    showNotification(
                        id = abs(key.hashCode()) % 100000 + 20000,
                        title = if (isAlarm) "[ SYSTEM ] URGENT DIRECTIVE" else "[ SYSTEM ] QUEST NOTICE",
                        body = text,
                        alarm = isAlarm
                    )
                }
            }

            if (changed) {
                val trimmed = if (seen.size > 200) seen.toList().takeLast(200).toSet() else seen
                prefs.edit().putStringSet(KEY_SEEN, trimmed).apply()
            }
        } catch (_: Exception) {
            return Result.retry()
        }

        return Result.success()
    }

    private data class HttpRes(val code: Int, val body: String, val cookies: String)

    private fun originOf(raw: String): String? {
        return try {
            val u = URI(raw)
            val scheme = u.scheme ?: return null
            val host = u.host ?: return null
            val port = u.port
            if (port == -1 || (scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
                "$scheme://$host"
            } else {
                "$scheme://$host:$port"
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun postJson(urlStr: String, origin: String, cookie: String?, payload: String): HttpRes {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 10000
                readTimeout = 10000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Origin", origin)
                setRequestProperty("Referer", "$origin/")
                if (!cookie.isNullOrEmpty()) setRequestProperty("Cookie", cookie)
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(payload) }
            val code = conn.responseCode
            val stream = if (code in 200..399) conn.inputStream else conn.errorStream
            val body = stream?.use { BufferedReader(InputStreamReader(it)).readText() } ?: ""
            val cookies = conn.headerFields["Set-Cookie"]
                ?.mapNotNull { it.substringBefore(';').trim().takeIf { kv -> kv.contains('=') } }
                ?.joinToString("; ")
                ?: ""
            HttpRes(code, body, cookies)
        } catch (_: Exception) {
            HttpRes(-1, "", "")
        } finally {
            conn?.disconnect()
        }
    }

    private fun getJson(urlStr: String, origin: String, cookie: String): HttpRes {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10000
                readTimeout = 10000
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Origin", origin)
                setRequestProperty("Referer", "$origin/")
                setRequestProperty("Cookie", cookie)
            }
            val code = conn.responseCode
            val stream = if (code in 200..399) conn.inputStream else conn.errorStream
            val body = stream?.use { BufferedReader(InputStreamReader(it)).readText() } ?: ""
            HttpRes(code, body, "")
        } catch (_: Exception) {
            HttpRes(-1, "", "")
        } finally {
            conn?.disconnect()
        }
    }

    private fun showNotification(id: Int, title: String, body: String, alarm: Boolean) {
        val mgr = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channelId = if (alarm) ALARM_CHANNEL else PING_CHANNEL
            val channelName = if (alarm) "HES System Alerts" else "HES Pings"
            val importance = if (alarm) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_DEFAULT
            mgr.createNotificationChannel(NotificationChannel(channelId, channelName, importance))
        }

        val launchIntent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            applicationContext,
            id,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(applicationContext, if (alarm) ALARM_CHANNEL else PING_CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(pi)
            .setPriority(if (alarm) NotificationCompat.PRIORITY_MAX else NotificationCompat.PRIORITY_HIGH)

        if (alarm) {
            builder.setCategory(NotificationCompat.CATEGORY_ALARM)
            builder.setFullScreenIntent(pi, true)
        }

        mgr.notify(id, builder.build())
    }
}
