package com.assimilis.hes

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private val channelName = "com.assimilis.hes/bg_alerts"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            val prefs = applicationContext.getSharedPreferences(HesAlertWorker.PREFS_NAME, Context.MODE_PRIVATE)
            when (call.method) {
                "schedule" -> {
                    val url = call.argument<String>("url") ?: ""
                    val username = call.argument<String>("username") ?: ""
                    val password = call.argument<String>("password") ?: ""
                    prefs.edit()
                        .putString(HesAlertWorker.KEY_URL, url)
                        .putString(HesAlertWorker.KEY_USER, username)
                        .putString(HesAlertWorker.KEY_PASS, password)
                        .apply()

                    val constraints = Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build()
                    val request = PeriodicWorkRequestBuilder<HesAlertWorker>(15, TimeUnit.MINUTES)
                        .setConstraints(constraints)
                        .build()
                    WorkManager.getInstance(applicationContext).enqueueUniquePeriodicWork(
                        HesAlertWorker.WORK_NAME,
                        ExistingPeriodicWorkPolicy.UPDATE,
                        request
                    )
                    result.success(true)
                }
                "cancel" -> {
                    prefs.edit()
                        .remove(HesAlertWorker.KEY_URL)
                        .remove(HesAlertWorker.KEY_USER)
                        .remove(HesAlertWorker.KEY_PASS)
                        .apply()
                    WorkManager.getInstance(applicationContext).cancelUniqueWork(HesAlertWorker.WORK_NAME)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
