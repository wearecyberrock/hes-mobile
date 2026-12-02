package com.assimilis.hes

import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import org.json.JSONArray
import org.json.JSONObject

/**
 * Collects per-app screen time via Android UsageStatsManager and device battery context,
 * strictly excluding password managers and sensitive apps.
 */
object HesUsageCollector {
    fun collectRecentUsage(context: Context, windowMinutes: Int = 15): JSONArray {
        val out = JSONArray()
        val now = System.currentTimeMillis()
        val start = now - windowMinutes * 60_000L
        try {
            val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            val stats = usm?.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, start, now) ?: emptyList()
            for (u in stats) {
                val pkg = u.packageName ?: continue
                if (u.lastTimeUsed < start) continue
                if (HesCrypto.isSensitiveAppOrScreen(pkg, null)) continue
                val mins = u.totalTimeInForeground / 60_000.0
                if (mins < 0.25) continue
                val item = JSONObject().apply {
                    put("kind", "app_usage")
                    put("package", pkg)
                    put("app", pkg.substringAfterLast('.'))
                    put("minutes", Math.round(mins * 10.0) / 10.0)
                    put("at", u.lastTimeUsed / 1000.0)
                }
                out.put(item)
            }
        } catch (_: Exception) {
        }
        // Add lightweight battery context
        try {
            val battIntent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val level = battIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = battIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
            val status = battIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
            if (level >= 0 && scale > 0) {
                val pct = (level * 100.0) / scale
                val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
                out.put(JSONObject().apply {
                    put("kind", "device_state")
                    put("battery_pct", Math.round(pct))
                    put("charging", charging)
                    put("at", now / 1000.0)
                })
            }
        } catch (_: Exception) {
        }
        return out
    }
}
