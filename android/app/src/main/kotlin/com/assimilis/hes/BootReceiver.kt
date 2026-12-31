package com.assimilis.hes

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** After a reboot or an update: re-arm HES alarms and the Assimilis popup check. (HES no longer pops its UI open on boot.) */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == "android.intent.action.QUICKBOOT_POWERON" ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            HesAlarms.restore(context)
            HesAlerts.restore(context)
            HesJobs.restore(context)
            HesPlaces.start(context)
            HesPopupWatch.schedule(context)
        }
    }
}
