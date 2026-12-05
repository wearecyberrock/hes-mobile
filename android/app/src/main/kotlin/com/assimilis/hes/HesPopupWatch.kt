package com.assimilis.hes

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Assimilis popups while HES is closed. The app only asks Assimilis for popups while it runs; this job asks every
 * 15 minutes (Android's shortest period), whenever there is a network, and shows each new, correctly signed popup
 * once as a notification. It never answers a popup: opening HES does that, as before (adds the quest, tells
 * Assimilis), and clears these notifications.
 *
 * The pairing (addresses, device token, popup secret) is kept encrypted with a key in the Android Keystore.
 * A 401 means Assimilis removed this phone: the job forgets the pairing and stops.
 */
object HesPopupWatch {
    private const val PREFS = "hes_popup_watch"
    private const val JOB_ID = 44_021
    private const val KEY_ALIAS = "hes_popup_watch_key"
    private const val MAX_SEEN = 200
    const val CHANNEL = "hes_assimilis_v1"

    /** True while HES is on screen: the app shows popups itself then, so the job stays quiet. */
    @Volatile var appVisible = false

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** [pairing] = {"urls": [...], "token", "device_id", "hmac_secret"}; null forgets it and stops the job. */
    fun configure(c: Context, pairing: String?) {
        if (pairing.isNullOrBlank()) {
            stop(c)
            return
        }
        prefs(c).edit().putString("pairing", seal(pairing)).apply()
        schedule(c)
    }

    fun schedule(c: Context) {
        if (prefs(c).getString("pairing", null) == null) return
        val js = c.getSystemService(JobScheduler::class.java) ?: return
        if (js.getPendingJob(JOB_ID) != null) return
        js.schedule(
            JobInfo.Builder(JOB_ID, ComponentName(c, HesPopupJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60 * 1000L)
                .setPersisted(true) // survives reboots (RECEIVE_BOOT_COMPLETED)
                .build(),
        )
    }

    fun stop(c: Context) {
        c.getSystemService(JobScheduler::class.java)?.cancel(JOB_ID)
        prefs(c).edit().remove("pairing").apply()
    }

    /** HES handled the popups itself: take their notifications down. */
    fun clearNotes(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        val shown = JSONArray(prefs(c).getString("shown", "[]") ?: "[]")
        for (i in 0 until shown.length()) nm.cancel(shown.optInt(i))
        prefs(c).edit().putString("shown", "[]").apply()
    }

    /** One check. Returns false when the job should stop (no pairing, or Assimilis removed this phone). */
    fun check(c: Context): Boolean {
        val sealed = prefs(c).getString("pairing", null) ?: return false
        val p = JSONObject(open(sealed) ?: return false)
        val token = p.optString("token")
        val secret = p.optString("hmac_secret")
        val device = p.optString("device_id")
        val urls = p.optJSONArray("urls") ?: JSONArray()
        for (i in 0 until urls.length()) {
            val base = urls.optString(i).trimEnd('/')
            if (base.isEmpty()) continue
            val url = "$base/assimilis-api/v1/hes/popups?status=pending&device_id=${URLEncoder.encode(device, "UTF-8")}&limit=10"
            val body: String
            try {
                val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 15_000
                    readTimeout = 20_000
                    setRequestProperty("Authorization", "Bearer $token")
                }
                val code = conn.responseCode
                if (code == 401) return false
                if (code >= 400) return true // the server answered: try again next time
                body = conn.inputStream.bufferedReader().use { it.readText() }
            } catch (e: Exception) {
                continue // unreachable: try the other address
            }
            val popups = try {
                JSONObject(body).optJSONArray("popups") ?: JSONArray()
            } catch (e: Exception) {
                continue // not the HES API at this address
            }
            if (!appVisible) notify(c, popups, secret)
            return true
        }
        return true
    }

    private fun notify(c: Context, popups: JSONArray, secret: String) {
        val seen = JSONArray(prefs(c).getString("seen", "[]") ?: "[]")
        val seenIds = (0 until seen.length()).map { seen.optString(it) }.toMutableList()
        val shown = JSONArray(prefs(c).getString("shown", "[]") ?: "[]")
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        ensureChannel(c)
        val open = PendingIntent.getActivity(
            c, 9101, Intent(c, MainActivity::class.java).apply { flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        for (i in 0 until popups.length()) {
            val o = popups.optJSONObject(i) ?: continue
            val m = fields(o)
            val id = text(m["id"])
            if (id.isEmpty() || id in seenIds || !verify(m, secret)) continue
            val platform = text(m["target_platform"])
            if (platform.isNotEmpty() && platform != "all" && platform != "android") continue
            val hard = text(m["mode"]) == "hard"
            val quest = text(m["quest_title"])
            val n = NotificationCompat.Builder(c, CHANNEL)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setSubText(if (hard) "ASSIMILIS // REFLEX" else "ASSIMILIS // SYSTEM")
                .setContentTitle(text(m["title"]).ifEmpty { "HES" })
                .setContentText(text(m["fallback_text"]) + if (quest.isEmpty()) "" else " Quest: $quest.")
                .setStyle(NotificationCompat.BigTextStyle().bigText(text(m["fallback_text"]) + if (quest.isEmpty()) "" else "\nQuest: $quest"))
                .setPriority(if (hard) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            val nid = noteId(id)
            try {
                nm.notify(nid, n)
            } catch (e: SecurityException) {
                return // notifications not allowed: try again next time
            }
            seenIds.add(id)
            shown.put(nid)
        }
        prefs(c).edit()
            .putString("seen", JSONArray(seenIds.takeLast(MAX_SEEN)).toString())
            .putString("shown", shown.toString())
            .apply()
    }

    private fun ensureChannel(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Assimilis popups", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Popups Assimilis sends to HES while the app is closed"
                },
            )
        }
    }

    // ── Pure parts (unit-tested) ──

    fun noteId(popupId: String): Int = 46_000 + (popupId.hashCode() and 0xfff)

    /** JSON values as plain Kotlin (null for JSON null), so the signature check matches the Dart side exactly. */
    private fun fields(o: JSONObject): Map<String, Any?> =
        o.keys().asSequence().associateWith { k -> if (o.isNull(k)) null else o.get(k) }

    private fun text(v: Any?): String = v?.toString() ?: ""

    /** The string Assimilis signs: same as `HesApi.canonical` in Dart (organelle/hes/popups.py). */
    fun canonical(p: Map<String, Any?>): String {
        fun n(v: Any?): Long = when (v) {
            is Number -> v.toLong()
            null -> 0
            else -> v.toString().toLongOrNull() ?: 0
        }
        return listOf(
            text(p["id"]),
            p["mode"]?.toString() ?: "soft",
            if (p["force_exit_app"] == true) "1" else "0",
            n(p["lock_seconds"]).toString(),
            n(p["expires_at"]).toString(),
            text(p["html"]),
            text(p["fallback_text"]),
        ).joinToString("|")
    }

    fun sign(secret: String, data: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        return mac.doFinal(data.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }

    fun verify(p: Map<String, Any?>, secret: String): Boolean {
        val sig = text(p["hmac_sig"])
        if (sig.isEmpty() || secret.isEmpty()) return false
        return MessageDigest.isEqual(sign(secret, canonical(p)).toByteArray(), sig.toByteArray())
    }

    // ── The pairing, encrypted with a Keystore key ──

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return g.generateKey()
    }

    private fun seal(plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val ct = c.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(c.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(ct, Base64.NO_WRAP)
    }

    private fun open(sealed: String): String? = try {
        val (iv, ct) = sealed.split(":", limit = 2)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
        String(c.doFinal(Base64.decode(ct, Base64.NO_WRAP)), Charsets.UTF_8)
    } catch (e: Exception) {
        null // key lost (e.g. restored to a new phone): HES re-arms the job on its next sync
    }
}

/** The 15-minute job: one [HesPopupWatch.check] on a worker thread. */
class HesPopupJob : JobService() {
    @Volatile private var worker: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        worker = Thread {
            val keep = try {
                HesPopupWatch.check(applicationContext)
            } catch (e: Exception) {
                true
            }
            if (!keep) HesPopupWatch.stop(applicationContext)
            jobFinished(params, false)
        }.also { it.start() }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        worker?.interrupt()
        return true
    }
}
