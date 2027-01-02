package com.assimilis.hes

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** "HES is working" while a phone job, research or a mission runs: what it is doing now, and STOP. */
object HesLive {
    private const val CHANNEL = "hes_live"
    private const val ID = 7741
    private var last = 0L
    private var said = ""

    fun show(c: Context, title: String?, text: String) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        if (title == null) {
            said = ""
            nm.cancel(ID)
            return
        }
        // Android drops notifications that change too fast.
        val now = System.currentTimeMillis()
        if (said == title && now - last < 400) return
        last = now
        said = title
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "HES at work", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val stop = PendingIntent.getBroadcast(c, 7741, Intent(c, HesLiveReceiver::class.java), flags)
        val open = c.packageManager.getLaunchIntentForPackage(c.packageName)?.let { PendingIntent.getActivity(c, 7742, it, flags) }
        val n = Notification.Builder(c, CHANNEL)
            .setSmallIcon(c.applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "STOP", stop).build())
            .build()
        runCatching { nm.notify(ID, n) }
    }
}

class HesLiveReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        HesLive.show(c, null, "")
        HesStopButton.hide()
        HesChannel.channel?.let { runCatching { it.invokeMethod("stopTask", null) } }
    }
}
