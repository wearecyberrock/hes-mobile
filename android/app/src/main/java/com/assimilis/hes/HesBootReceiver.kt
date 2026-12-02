package com.assimilis.hes

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Auto-restarts the HES foreground daemon after phone reboot or app update. */
class HesBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            try {
                HesForegroundService.start(context)
            } catch (_: Exception) {
            }
        }
    }
}
