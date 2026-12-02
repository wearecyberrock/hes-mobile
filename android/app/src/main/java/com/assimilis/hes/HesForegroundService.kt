package com.assimilis.hes

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Persistent low-power foreground daemon:
 * - Syncs UsageStats + queued Accessibility/Bank telemetry every 5 minutes
 * - Flushes offline Quick Journal queue automatically when online
 * - Syncs reflex rules from Assimilis (Local Desktop LAN/Tailscale OR VPS)
 * - Polls for HMAC-signed live-coded System popups every 15 seconds
 */
class HesForegroundService : Service() {
    private lateinit var prefs: HesPrefs
    private lateinit var api: HesApiClient
    private val scheduler = Executors.newSingleThreadScheduledExecutor()
    private var popupJob: ScheduledFuture<*>? = null
    private var syncJob: ScheduledFuture<*>? = null

    companion object {
        private const val CHANNEL_ID = "hes_v2_daemon"
        private const val NOTIF_ID = 7701

        fun start(context: Context) {
            val intent = Intent(context, HesForegroundService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        prefs = HesPrefs(applicationContext)
        api = HesApiClient(prefs)
        createChannel()
        startForeground(NOTIF_ID, buildNotification("HES V2 sensor active"))
        scheduleLoops()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_STICKY
    }

    private fun scheduleLoops() {
        popupJob?.cancel(false)
        syncJob?.cancel(false)

        popupJob = scheduler.scheduleWithFixedDelay({
            try {
                if (!prefs.isPaired) return@scheduleWithFixedDelay
                val pending = api.fetchPendingPopups() ?: return@scheduleWithFixedDelay
                val secret = prefs.hmacSecret
                for (i in 0 until pending.length()) {
                    val pop = pending.optJSONObject(i) ?: continue
                    val pid = pop.optString("id", "")
                    if (pid.isBlank() || prefs.hasShownPopup(pid)) continue
                    val target = pop.optString("target_platform", "all").lowercase()
                    if (target != "all" && target != "android") continue
                    if (secret.isNotBlank() && !HesCrypto.verifyPopup(pop, secret)) continue
                    prefs.markPopupShown(pid)
                    HesOverlayService.showPopup(
                        context = applicationContext,
                        popupId = pid,
                        title = pop.optString("title", "HES System"),
                        mode = pop.optString("mode", "soft"),
                        lockSeconds = pop.optInt("lock_seconds", 0),
                        html = pop.optString("html", ""),
                        verified = true
                    )
                    break
                }
            } catch (_: Exception) {}
        }, 5, 15, TimeUnit.SECONDS)

        syncJob = scheduler.scheduleWithFixedDelay({
            try {
                if (!prefs.isPaired) {
                    prefs.lastSyncStatus = "Waiting for pairing bundle"
                    return@scheduleWithFixedDelay
                }
                // 1. Sync reflex rules
                api.fetchRules()?.let { prefs.saveRules(it) }

                // 2. Flush offline journal queue
                val jQueue = prefs.getOfflineJournalQueue()
                if (jQueue.length() > 0) {
                    val remaining = JSONArray()
                    for (i in 0 until jQueue.length()) {
                        val item = jQueue.optJSONObject(i) ?: continue
                        if (!api.sendJournalEntry(item)) remaining.put(item)
                    }
                    prefs.saveOfflineJournalQueue(remaining)
                }

                // 3. Collect UsageStats + queued Accessibility/Bank items and upload
                val batch = prefs.getQueuedTelemetry()
                val usage = HesUsageCollector.collectRecentUsage(applicationContext, 15)
                for (i in 0 until usage.length()) batch.put(usage.get(i))

                val ok = api.pushTelemetry(batch)
                if (ok) {
                    prefs.clearQueuedTelemetry()
                    prefs.lastSyncAt = System.currentTimeMillis()
                    prefs.lastSyncStatus = "Synced (${batch.length()} items)"
                } else {
                    prefs.lastSyncStatus = "Offline (queued locally)"
                }
            } catch (_: Exception) {
                prefs.lastSyncStatus = "Sync retry scheduled"
            }
        }, 3, 300, TimeUnit.SECONDS)
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(CHANNEL_ID, "HES Sensor Daemon", NotificationManager.IMPORTANCE_LOW)
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(text: String): Notification {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("HES")
            .setContentText(text)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(open)
            .build()
    }

    override fun onDestroy() {
        popupJob?.cancel(true)
        syncJob?.cancel(true)
        scheduler.shutdownNow()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
