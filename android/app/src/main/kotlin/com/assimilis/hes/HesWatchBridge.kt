package com.assimilis.hes

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.util.UUID

/**
 * Wear OS / Samsung Galaxy Watch Companion & Escalating Wrist Haptics Bridge.
 *
 * Bridges HES to paired Galaxy Watch / Wear OS / Garmin / BLE smartwatches without requiring
 * separate Google Play Services Wearable dependencies:
 * 1. Silent wrist-mirrored high-priority haptic pulses (`NotificationCompat.WearableExtender`)
 *    that buzz the user's watch BEFORE escalating to a phone popup overlay.
 * 2. Live Wear-optimized System Status Card (`[LV X · RANK S] · Dailies · Live Steps · Boss Raid HP`)
 *    visible directly on the watch notification stream / tile mirror.
 * 3. Direct BLE GATT Immediate Alert (`0x1802` / `0x2A06`) vibration when supported by the wearable.
 * 4. JSON snapshot (`lastStateJson`) served on `/v1/watch_state` for companion Wear OS tile apps.
 */
object HesWatchBridge {
    private const val CH_HAPTIC = "hes_watch_haptics"
    private const val CH_TILE = "hes_watch_tile"
    private const val ID_TILE = 7910
    private const val ID_HAPTIC_BASE = 7920

    private val ALERT_SERVICE_UUID = UUID.fromString("00001802-0000-1000-8000-00805f9b34fb")
    private val ALERT_LEVEL_UUID = UUID.fromString("00002a06-0000-1000-8000-00805f9b34fb")

    @Volatile var lastStateJson: String = "{}"
        private set
    @Volatile var lastSyncedAt: Long = 0L
        private set

    private fun ensureChannels(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CH_HAPTIC) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CH_HAPTIC, "HES Watch Haptics (Silent)", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Silent escalating wrist haptic nudges mirrored to Galaxy Watch / Wear OS"
                    setSound(null, null)
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 120, 80, 120)
                },
            )
        }
        if (nm.getNotificationChannel(CH_TILE) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CH_TILE, "HES Watch Status Tile", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Live Level, Rank, Quests, Steps & Boss Raid HP synced to your watch"
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        }
    }

    /** Sends a silent escalating haptic pattern to paired Galaxy Watch / Wear OS + BLE Alert Service if connected. */
    fun sendHaptic(ctx: Context, pattern: String, title: String, body: String): Boolean {
        val c = ctx.applicationContext
        val wearables = HesLiveTelemetry.connectedWearables(c)
        if (wearables.isEmpty()) return false
        ensureChannels(c)
        val vib = when (pattern.lowercase()) {
            "gentle", "1" -> longArrayOf(0, 110, 80, 110)
            "escalate", "2" -> longArrayOf(0, 180, 90, 180, 90, 260)
            "urgent", "3" -> longArrayOf(0, 260, 80, 260, 80, 260, 80, 360)
            "victory", "boss" -> longArrayOf(0, 90, 60, 90, 60, 280)
            else -> longArrayOf(0, 140, 80, 140)
        }
        val bleLevel = when (pattern.lowercase()) {
            "urgent", "3" -> 2
            "escalate", "2", "victory", "boss" -> 2
            else -> 1
        }
        tryBleAlert(c, bleLevel)

        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = c.packageManager.getLaunchIntentForPackage(c.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pi = openIntent?.let {
            PendingIntent.getActivity(c, 7901, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val wearable = NotificationCompat.WearableExtender()
            .setHintScreenTimeout(NotificationCompat.WearableExtender.SCREEN_TIMEOUT_SHORT)
        val notif = NotificationCompat.Builder(c, CH_HAPTIC)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title.ifBlank { "[ HES WRIST NUDGE ]" })
            .setContentText(body.ifBlank { "System attention requested." })
            .setSilent(false)
            .setSound(null)
            .setVibrate(vib)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(pi)
            .extend(wearable)
            .build()
        runCatching { nm.notify(ID_HAPTIC_BASE + (System.currentTimeMillis() % 5).toInt(), notif) }
        return true
    }

    /** Syncs a live, silent HES System Status card to paired Galaxy Watch / Wear OS and updates [lastStateJson]. */
    fun syncTile(
        ctx: Context,
        level: Int,
        rank: String,
        dailiesDone: Int,
        dailiesTotal: Int,
        steps: Int,
        stepGoal: Int,
        bpm: Int,
        raidTitle: String,
        raidPct: Int,
        showCard: Boolean = true,
    ): String {
        val c = ctx.applicationContext
        val now = System.currentTimeMillis()
        lastSyncedAt = now
        lastStateJson = JSONObject().apply {
            put("level", level)
            put("rank", rank)
            put("dailiesDone", dailiesDone)
            put("dailiesTotal", dailiesTotal)
            put("steps", steps)
            put("stepGoal", stepGoal)
            put("bpm", bpm)
            put("raidTitle", raidTitle)
            put("raidPct", raidPct)
            put("updatedAt", now)
        }.toString()

        if (!showCard) return lastStateJson
        ensureChannels(c)
        val nm = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = c.packageManager.getLaunchIntentForPackage(c.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pi = openIntent?.let {
            PendingIntent.getActivity(c, 7902, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val parts = ArrayList<String>()
        parts.add("Dailies $dailiesDone/$dailiesTotal")
        if (steps > 0) parts.add("$steps/$stepGoal steps")
        if (bpm > 25) parts.add("${bpm} BPM")
        if (raidTitle.isNotEmpty()) parts.add("Boss: $raidTitle ($raidPct%)")

        val wearable = NotificationCompat.WearableExtender()
            .setContentIntentAvailableOffline(true)
        val notif = NotificationCompat.Builder(c, CH_TILE)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("HES · LV $level · RANK $rank")
            .setContentText(parts.joinToString(" · "))
            .setSilent(true)
            .setOngoing(false)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .extend(wearable)
            .build()
        runCatching { nm.notify(ID_TILE, notif) }
        return lastStateJson
    }

    /** Attempts a direct BLE GATT Immediate Alert (0x1802) vibration on any connected wearable supporting it. */
    @Suppress("MissingPermission", "DEPRECATION")
    private fun tryBleAlert(ctx: Context, alertLevel: Int) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED
        ) return
        runCatching {
            val bm = ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
            val dev = bm.getConnectedDevices(BluetoothProfile.GATT).firstOrNull() ?: return
            dev.connectGatt(ctx, false, object : BluetoothGattCallback() {
                override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                    if (newState == BluetoothProfile.STATE_CONNECTED) g.discoverServices()
                }
                override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                    val ch = g.getService(ALERT_SERVICE_UUID)?.getCharacteristic(ALERT_LEVEL_UUID)
                    if (ch != null) {
                        ch.value = byteArrayOf(alertLevel.coerceIn(0, 2).toByte())
                        g.writeCharacteristic(ch)
                    }
                    g.disconnect()
                    g.close()
                }
            })
        }
    }
}
