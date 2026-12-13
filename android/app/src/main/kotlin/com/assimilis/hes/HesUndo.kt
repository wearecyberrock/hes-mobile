package com.assimilis.hes

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import java.util.Collections

/**
 * The undo window: before an automatic send, comment or post goes out, HES shows "Sending in 10 s · UNDO". A tap on
 * UNDO (from the shade or the lock screen) cancels it, even while HES is in the background.
 */
object HesUndo {
    const val CHANNEL = "hes_undo"
    const val ACTION = "com.assimilis.hes.UNDO"
    private val undone: MutableSet<Int> = Collections.synchronizedSet(mutableSetOf())

    fun noteId(id: Int) = 47_000 + (id and 0xfff)

    private fun ensureChannel(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "HES undo", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "A few seconds to stop an automatic message, comment or post"
            })
        }
    }

    fun show(c: Context, id: Int, title: String, text: String, seconds: Int) {
        ensureChannel(c)
        undone.remove(id)
        val undo = PendingIntent.getBroadcast(
            c, noteId(id),
            Intent(c, HesUndoReceiver::class.java).setAction(ACTION).putExtra("id", id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val n = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(seconds * 1000L + 2000L)
            .addAction(0, "UNDO", undo)
            .build()
        c.getSystemService(NotificationManager::class.java)?.notify(noteId(id), n)
    }

    fun dismiss(c: Context, id: Int) {
        c.getSystemService(NotificationManager::class.java)?.cancel(noteId(id))
    }

    fun markUndone(id: Int) = undone.add(id)

    /** True once if UNDO was tapped for [id]. */
    fun taken(id: Int): Boolean = undone.remove(id)
}

class HesUndoReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        val id = intent.getIntExtra("id", 0)
        HesUndo.markUndone(id)
        HesUndo.dismiss(c, id)
    }
}
