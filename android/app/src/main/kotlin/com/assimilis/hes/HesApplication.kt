package com.assimilis.hes

import android.app.Application
import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Application subclass that owns a single cached [FlutterEngine] shared by both
 * [MainActivity] and the [HesHome] launcher activity-alias.
 *
 * Without a shared engine, Android can launch two separate Dart isolates in one OS
 * process (one for MainActivity, one for HesHome), causing port 8765 EADDRINUSE
 * conflicts on PhoneToolkit and doubling WebView/RAM usage.
 */
class HesApplication : Application() {
    companion object {
        const val ENGINE_ID = "hes_main_engine"

        @Synchronized
        fun getOrCreateEngine(context: Context): FlutterEngine {
            val cache = FlutterEngineCache.getInstance()
            cache.get(ENGINE_ID)?.let { return it }
            val appCtx = context.applicationContext
            val engine = FlutterEngine(appCtx)
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint.createDefault()
            )
            cache.put(ENGINE_ID, engine)
            return engine
        }
    }

    override fun onCreate() {
        super.onCreate()
        // Pre-warm the single shared FlutterEngine on cold start.
        runCatching { getOrCreateEngine(this) }
    }
}
