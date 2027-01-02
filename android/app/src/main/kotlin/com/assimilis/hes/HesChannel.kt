package com.assimilis.hes

import android.app.Activity
import android.app.AppOpsManager
import android.app.usage.UsageStatsManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.CalendarContract
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone

/** `com.assimilis.hes/system`: guard, alarms, calendar, usage and home-screen mode for the Dart side. */
object HesChannel {
    const val NAME = "com.assimilis.hes/system"
    private const val HOME_ALIAS = "com.assimilis.hes.HesHome"
    var channel: MethodChannel? = null
    var launchedAsHome = false
    @Volatile var pendingShared: Map<String, Any?>? = null

    /** Headphones went on or off: HES may start talking in them (devices/buds.dart). */
    fun ears(on: Boolean) = android.os.Handler(android.os.Looper.getMainLooper()).post { runCatching { channel?.invokeMethod("ears", mapOf("on" to on)) } }

    fun register(engine: FlutterEngine, activity: Activity) {
        val ctx = activity.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
        channel = ch
        HesCoreOrb.restore(ctx)
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // ── Guard ──
                    "pushGuard" -> {
                        HesGuard.prefs(ctx).edit().putString(HesGuard.KEY_CONFIG, call.argument<String>("config") ?: "{}").apply()
                        result.success(true)
                    }
                    "drainGuardReports" -> result.success(HesGuard.drainReports(ctx))
                    "usageToday" -> result.success(usageToday(ctx))
                    "phoneSignals" -> {
                        // A week of usage events is a few thousand rows: read them off the UI thread.
                        val days = (call.argument<Int>("days") ?: 7).coerceIn(1, 10)
                        Thread {
                            val r = runCatching { phoneSignals(ctx, days) }
                            activity.runOnUiThread {
                                r.fold({ result.success(it) }, { result.error("signals", it.message, null) })
                            }
                        }.start()
                    }
                    "accessibilityOn" -> result.success(AgentAccessibilityService.isRunning())
                    "usageAccessOn" -> result.success(usageAccess(ctx))
                    "openAccessibilitySettings" -> { activity.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)); result.success(true) }
                    "openUsageAccessSettings" -> { activity.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)); result.success(true) }
                    "openWirelessSettings" -> { activity.startActivity(Intent(Settings.ACTION_WIRELESS_SETTINGS)); result.success(true) }
                    "openBatterySettings" -> {
                        val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${ctx.packageName}"))
                        runCatching { activity.startActivity(i) }.onFailure { activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) }
                        result.success(true)
                    }
                    "closeApp" -> {
                        val g = AgentAccessibilityService.instance?.guard
                        result.success(g?.close(call.argument<String>("package") ?: "") ?: false)
                    }
                    // ── Alarms ──
                    "canExactAlarm" -> result.success(HesAlarms.canExact(ctx))
                    "openExactAlarmSettings" -> {
                        if (Build.VERSION.SDK_INT >= 31) {
                            activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:${ctx.packageName}")))
                        }
                        result.success(true)
                    }
                    "scheduleAlarm" -> {
                        HesAlarms.schedule(
                            ctx, call.argument<String>("id")!!, (call.argument<Number>("at")!!).toLong(),
                            call.argument<String>("label") ?: "Wake up", call.argument<String>("days") ?: "", call.argument<Boolean>("wake") ?: true,
                        )
                        result.success(true)
                    }
                    // ── Scheduled jobs (HesJobs.kt) ──
                    "syncJobs" -> { HesJobs.sync(ctx, call.argument<String>("jobs") ?: "[]"); result.success(true) }
                    "drainJobs" -> result.success(HesJobs.drain(ctx))
                    "fireJob" -> { HesJobs.fire(ctx, call.argument<String>("id") ?: ""); result.success(true) }
                    "phoneLocked" -> result.success(HesJobs.locked(ctx))
                    // ── HES popups: reminders and alerts that get harder to ignore (HesAlerts.kt) ──
                    "alertSet" -> {
                        val r = runCatching { HesAlerts.set(ctx, call.argument<String>("spec") ?: "{}") }
                        r.fold({ result.success(it) }, { e -> result.error("HES_ALERT", e.message ?: e.toString(), null) })
                    }
                    "alertCancel" -> { HesAlerts.cancel(ctx, call.argument<String>("id") ?: ""); result.success(true) }
                    "alertList" -> result.success(HesAlerts.list(ctx))
                    "alertBump" -> result.success(HesAlerts.bump(ctx, call.argument<String>("id") ?: "", call.argument<String>("why") ?: ""))
                    "alertShowNow" -> { HesAlerts.show(ctx, call.argument<String>("id") ?: "", call.argument<String>("why") ?: ""); result.success(true) }
                    "alertReset" -> { HesAlerts.resetLevel(ctx, call.argument<String>("id") ?: ""); result.success(true) }
                    "alertRespond" -> {
                        HesAlerts.press(ctx, call.argument<String>("id") ?: "", call.argument<String>("button") ?: "",
                            call.argument<String>("as") ?: "done", call.argument<Int>("min") ?: 10)
                        result.success(true)
                    }
                    "alertDrain" -> result.success(HesAlerts.drain(ctx))
                    "alertShowing" -> result.success(HesAlerts.showing(ctx))
                    "alertOverlayOn" -> result.success(AgentAccessibilityService.isRunning())
                    // ── Assimilis popups while HES is closed (HesPopupWatch.kt) ──
                    "popupWatch" -> { HesPopupWatch.configure(ctx, call.argument<String>("pairing")); result.success(true) }
                    "clearPopupNotes" -> { HesPopupWatch.clearNotes(ctx); result.success(true) }
                    "cancelAlarm" -> { HesAlarms.cancel(ctx, call.argument<String>("id")!!); result.success(true) }
                    "stopRinging" -> { HesAlarms.stopRinging(ctx); result.success(true) }
                    "takeLaunchAlarm" -> result.success(HesAlarms.takeRinging(ctx))
                    // ── Calendar ──
                    "calendarEvents" -> result.success(events(ctx, call.argument<Int>("days") ?: 7))
                    "healthAsk" -> result.success(HesHealth.ask(activity))
                    "healthRead" -> background(activity, result) { HesHealth.read(ctx, call.argument<Int>("days") ?: 14) }
                    "vaultState" -> result.success(HesVault.state(ctx))
                    "vaultPut" -> HesVault.put(ctx, org.json.JSONObject(call.argument<String>("item") ?: "{}")) { result.success(it ?: "ok") }
                    "vaultShow" -> HesVault.show(ctx, call.argument<String>("id") ?: "") { v, no -> result.success(mapOf("fields" to v, "why" to no)) }
                    "vaultRemove" -> HesVault.remove(ctx, call.argument<String>("id") ?: "") { result.success(it ?: "ok") }
                    "vaultReset" -> { HesVault.reset(ctx); result.success(true) }
                    "vaultFill" -> HesVault.fill(ctx, call.argument<String>("id") ?: "", call.argument<String>("field") ?: "", call.argument<Int>("x") ?: 0, call.argument<Int>("y") ?: 0) { result.success(it ?: "ok") }
                    "secureScreen" -> {
                        val f = android.view.WindowManager.LayoutParams.FLAG_SECURE
                        if (call.argument<Boolean>("on") == true) activity.window.addFlags(f) else activity.window.clearFlags(f)
                        result.success(true)
                    }
                    "fireTrigger" -> {
                        HesTriggers.fire(ctx, call.argument<String>("kind") ?: "", "", (call.argument<Map<String, Any?>>("info") ?: emptyMap()).mapValues { "${it.value ?: ""}" })
                        result.success(true)
                    }
                    "placesConfig" -> { HesPlaces.configure(ctx, call.argument<Boolean>("on") == true, call.argument<String>("places") ?: "[]"); result.success(true) }
                    "placesDrain" -> result.success(HesPlaces.drain(ctx))
                    "placesWipe" -> { HesPlaces.wipe(ctx); result.success(true) }
                    "wifiPrint" -> HesPlaces.wifi(ctx) { result.success(it) }
                    "walkStart" -> result.success(HesWalk.start(ctx))
                    "walkCount" -> result.success(HesWalk.count())
                    "walkStop" -> result.success(HesWalk.stop(ctx))
                    "screenLit" -> result.success((ctx.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager)?.isInteractive != false)
                    "liveTask" -> {
                        HesLive.show(ctx, call.argument<String>("title"), call.argument<String>("text") ?: "")
                        if (call.argument<Boolean>("hands") == true) HesStopButton.show() else if (call.argument<String>("title") == null) HesStopButton.hide()
                        result.success(true)
                    }
                    "calendarRange" -> {
                        val a = (call.argument<Number>("from")!!).toLong(); val b = (call.argument<Number>("to")!!).toLong()
                        background(activity, result) { eventsBetween(ctx, a, b, 1500) }
                    }
                    "changeEvent" -> result.success(
                        changeEvent(
                            ctx, (call.argument<Number>("id")!!).toLong(), call.argument<Number>("start")?.toLong(), call.argument<Number>("end")?.toLong(),
                            call.argument<String>("title"), call.argument<Boolean>("delete") == true,
                        ),
                    )
                    "addCalendarEvent" -> result.success(
                        addEvent(
                            ctx, call.argument<String>("title") ?: "HES", (call.argument<Number>("start")!!).toLong(),
                            (call.argument<Number>("end")!!).toLong(), call.argument<String>("description"),
                        ),
                    )
                    // ── Home screen ──
                    "homeModeEnabled" -> result.success(
                        ctx.packageManager.getComponentEnabledSetting(ComponentName(ctx, HOME_ALIAS)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    )
                    "setHomeMode" -> {
                        val on = call.argument<Boolean>("on") == true
                        ctx.packageManager.setComponentEnabledSetting(
                            ComponentName(ctx, HOME_ALIAS),
                            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                            PackageManager.DONT_KILL_APP,
                        )
                        result.success(true)
                    }
                    "isDefaultHome" -> {
                        val i = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                        val res = ctx.packageManager.resolveActivity(i, PackageManager.MATCH_DEFAULT_ONLY)
                        result.success(res?.activityInfo?.packageName == ctx.packageName)
                    }
                    "openHomePicker" -> {
                        val i = Intent(Settings.ACTION_HOME_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        runCatching { activity.startActivity(i) }.onFailure { activity.startActivity(Intent(Settings.ACTION_SETTINGS)) }
                        result.success(true)
                    }
                    "launchedAsHome" -> result.success(launchedAsHome)
                    // ── Texting ──
                    // ── Media: voice notes and files for other apps (HesMedia.kt) ──
                    "encodeVoiceNote" -> {
                        val pcm = call.argument<String>("pcm") ?: ""
                        val out = call.argument<String>("out") ?: ""
                        val rate = call.argument<Int>("rate") ?: 24000
                        Thread {
                            val err = runCatching { HesMedia.pcmToOggOpus(pcm, rate, out) }.getOrElse { it.message ?: "failed" }
                            activity.runOnUiThread { result.success(err) }
                        }.start()
                    }
                    "shareFile" -> result.success(
                        HesMedia.share(
                            ctx,
                            call.argument<String>("path") ?: "",
                            call.argument<String>("mime") ?: "*/*",
                            call.argument<String>("package"),
                            call.argument<String>("jid"),
                            call.argument<String>("text")
                        )
                    )
                    "sendSms" -> result.success(sendSms(ctx, call.argument<String>("to") ?: "", call.argument<String>("text") ?: "") ?: "sent")
                    // ── Sensors ──
                    "speakerLevel" -> result.success(HesSensors.speakerLevel(ctx))
                    "sensorList" -> result.success(HesSensors.list(ctx))
                    "sensorSnapshot" -> HesSensors.snapshot(ctx, (call.argument<Int>("ms") ?: 1200).toLong().coerceIn(300, 4000)) { result.success(it) }
                    "currentLocation" -> HesSensors.currentLocation(ctx) { l -> result.success(l?.let { HesSensors.locJson(it).toString() }) }
                    // ── Website Shield for HES's own browser add-on (same lists as the accessibility check) ──
                    "webCheck" -> {
                        val v = WebFilter.check(call.argument<String>("url") ?: "", call.argument<Boolean>("adult") ?: true, call.argument<List<String>>("sites") ?: emptyList())
                        result.success(v?.let { mapOf("reason" to it.reason, "match" to it.match) })
                    }
                    // ── Notifications & auto-reply ──
                    "notificationAccessOn" -> result.success(HesNotificationListener.accessOn(ctx))
                    "openNotificationAccess" -> {
                        runCatching { activity.startActivity(Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS")) }
                        result.success(true)
                    }
                    "recentNotifications" -> result.success(HesNotificationListener.recent(ctx, (call.argument<Int>("limit") ?: 100).coerceIn(1, 400)))
                    "drainReplyQueue" -> result.success(HesNotificationListener.drainQueue(ctx))
                    "replyNotification" -> result.success(HesNotificationListener.reply(ctx, call.argument<String>("key") ?: "", call.argument<String>("text") ?: "") ?: "sent")
                    "pushAutoReply" -> { HesNotificationListener.pushRules(ctx, call.argument<String>("config") ?: "{}"); result.success(true) }
                    // ── Security ──
                    "pushSecurity" -> { HesSecurity.push(ctx, call.argument<String>("config") ?: "{}"); result.success(true) }
                    "drainSecurityReports" -> result.success(HesSecurity.drainReports(ctx))
                    "adminOn" -> result.success(HesSecurity.adminOn(ctx))
                    "requestAdmin" -> {
                        val i = Intent(android.app.admin.DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                            .putExtra(android.app.admin.DevicePolicyManager.EXTRA_DEVICE_ADMIN, HesSecurity.admin(ctx))
                            .putExtra(android.app.admin.DevicePolicyManager.EXTRA_ADD_EXPLANATION, "HES locks the phone at once when you text it a theft command or someone keeps entering wrong PINs, and notices failed screen unlocks.")
                        runCatching { activity.startActivity(i) }
                        result.success(true)
                    }
                    "lockNow" -> result.success(HesSecurity.lockNow(ctx))
                    "theftAlarm" -> { HesSecurity.alarm(ctx, call.argument<Boolean>("on") ?: false, call.argument<Int>("seconds") ?: 90); result.success(true) }
                    // ── Undo window ──
                    "undoShow" -> {
                        HesUndo.show(ctx, call.argument<Int>("id") ?: 0, call.argument<String>("title") ?: "Sending soon",
                            call.argument<String>("text") ?: "", (call.argument<Int>("seconds") ?: 10).coerceIn(1, 120))
                        result.success(true)
                    }
                    "undoTaken" -> result.success(HesUndo.taken(call.argument<Int>("id") ?: 0))
                    "undoDismiss" -> { HesUndo.dismiss(ctx, call.argument<Int>("id") ?: 0); result.success(true) }
                    // ── Termux: the owner's agent CLIs ──
                    "termuxStatus" -> result.success(mapOf("installed" to TermuxBridge.installed(ctx), "permitted" to TermuxBridge.permitted(ctx)))
                    "termuxRequestPermission" -> { TermuxBridge.requestPermission(activity); result.success(true) }
                    "termuxOpen" -> {
                        val i = ctx.packageManager.getLaunchIntentForPackage(TermuxBridge.PKG)
                            ?: Intent(Intent.ACTION_VIEW, Uri.parse("https://f-droid.org/packages/com.termux/"))
                        activity.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    }
                    "termuxRun" -> TermuxBridge.run(
                        ctx,
                        call.argument<String>("path") ?: "",
                        call.argument<List<String>>("args") ?: emptyList(),
                        call.argument<String>("workdir"),
                        call.argument<String>("stdin"),
                        ((call.argument<Int>("timeoutSec") ?: 600).coerceIn(10, 3600)) * 1000L,
                        result,
                    )
                    // ── HES's own Linux (proot + Ubuntu), the Termux-free home of Claude Code / Antigravity ──
                    "setSeeSelf" -> { AgentAccessibilityService.seeSelf = call.argument<Boolean>("on") ?: false; result.success(true) }
                    "linuxStatus" -> result.success(BuiltinLinux.status(ctx))
                    "linuxInstall" -> result.success(
                        BuiltinLinux.install(ctx, call.argument<String>("url") ?: "", call.argument<String>("sha256") ?: "")
                    )
                    "linuxReset" -> background(activity, result) { BuiltinLinux.reset(ctx); true }
                    "linuxRun" -> background(activity, result) {
                        BuiltinLinux.run(
                            ctx,
                            call.argument<String>("script") ?: "true",
                            call.argument<String>("stdin"),
                            (call.argument<Int>("timeoutSec") ?: 600).coerceIn(5, 7200),
                            call.argument<Map<String, String>>("env") ?: emptyMap(),
                        )
                    }
                    "linuxShellStart" -> result.success(
                        BuiltinLinux.shellStart(
                            ctx,
                            call.argument<String>("command") ?: "bash",
                            call.argument<Map<String, String>>("env") ?: emptyMap(),
                            call.argument<Int>("cols") ?: 80,
                            call.argument<Int>("rows") ?: 24,
                        )
                    )
                    "linuxShellResize" -> {
                        BuiltinLinux.shellResize(
                            call.argument<Int>("id") ?: 0,
                            call.argument<Int>("cols") ?: 80,
                            call.argument<Int>("rows") ?: 24,
                        )
                        result.success(true)
                    }
                    "linuxShellRead" -> result.success(BuiltinLinux.shellRead(call.argument<Int>("id") ?: 0))
                    "linuxShellWrite" -> { BuiltinLinux.shellWrite(call.argument<Int>("id") ?: 0, call.argument<String>("text") ?: ""); result.success(true) }
                    "linuxShellStop" -> { BuiltinLinux.shellStop(call.argument<Int>("id") ?: 0); result.success(true) }
                    "linuxShellStopAll" -> result.success(BuiltinLinux.shellStopAll())
                    "linuxActiveShells" -> result.success(BuiltinLinux.activeShellCount())
                    // ── Scoped Focus Shield bypass for active HES user-initiated automation ──
                    "grantAgentBypass" -> {
                        HesGuard.grantAgentBypass(
                            call.argument<String>("package") ?: "",
                            (call.argument<Number>("durationMs") ?: 120_000L).toLong(),
                        )
                        result.success(true)
                    }
                    "revokeAgentBypass" -> {
                        HesGuard.revokeAgentBypass(call.argument<String>("package"))
                        result.success(true)
                    }
                    // ── Wi-Fi MulticastLock for A2A mDNS/NSD discovery ──
                    "acquireMulticastLock" -> result.success(acquireMulticastLock(ctx))
                    "releaseMulticastLock" -> { releaseMulticastLock(); result.success(true) }
                    // ── Self-Debug redacted logcat ring buffer ──
                    "readLogcat" -> background(activity, result) {
                        readLogcat((call.argument<Int>("lines") ?: 200).coerceIn(20, 600))
                    }
                    // ── Clipboard image paste & Share-to-HES ──
                    "clipboardImage" -> result.success(clipboardImage(ctx))
                    "takeSharedInput" -> {
                        val s = pendingShared
                        pendingShared = null
                        result.success(s)
                    }
                    // ── Offline on-device OCR (ML Kit) ──
                    "ocrImage" -> {
                        val path = call.argument<String>("path") ?: ""
                        HesOcr.ocrFile(ctx, path) { res ->
                            activity.runOnUiThread { result.success(res) }
                        }
                    }
                    "ocrScreen" -> {
                        HesOcr.ocrScreen { res ->
                            activity.runOnUiThread { result.success(res) }
                        }
                    }
                    // ── Phone settings (silent, vibrate, normal, DND, media volume) ──
                    "setPhoneSetting" -> result.success(
                        setPhoneSetting(
                            ctx,
                            call.argument<String>("setting") ?: "",
                            call.argument<String>("value") ?: "",
                        )
                    )
                    // ── Floating WebView Overlays & Popup-Games (HesWebOverlay.kt) ──
                    "overlayPermissionOn" -> result.success(HesWebOverlay.canDraw(ctx))
                    "openOverlaySettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val i = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${ctx.packageName}"))
                            runCatching { activity.startActivity(i) }
                        }
                        result.success(true)
                    }
                    "showWebOverlay" -> result.success(
                        HesWebOverlay.show(
                            ctx,
                            call.argument<String>("id") ?: "overlay",
                            call.argument<String>("title") ?: "HES",
                            call.argument<String>("html") ?: "",
                            call.argument<Boolean>("fullscreen") ?: false,
                            call.argument<Boolean>("dismissible") ?: true,
                            (call.argument<Number>("heightRatio") ?: 0.55).toDouble(),
                            call.argument<Int>("durationSeconds") ?: 0,
                            call.argument<String>("mode") ?: "card",
                        )
                    )
                    "syncOverlays" -> {
                        HesWebOverlay.syncRules(ctx, call.argument<String>("rules") ?: "[]")
                        result.success(true)
                    }
                    "dismissWebOverlay" -> { HesWebOverlay.dismiss(ctx); result.success(true) }
                    // ── Follow-Me Action Recorder (HesActionRecorder.kt) ──
                    "startActionRecorder" -> result.success(HesActionRecorder.start())
                    "peekActionRecorder" -> result.success(HesActionRecorder.peek())
                    "stopActionRecorder" -> result.success(HesActionRecorder.stop())
                    // ── Floating Core Orb (HesCoreOrb.kt) ──
                    "coreOrbOn" -> result.success(HesCoreOrb.isShowing)
                    "setCoreOrb" -> {
                        val on = call.argument<Boolean>("on") == true
                        if (on) result.success(HesCoreOrb.show(ctx))
                        else { HesCoreOrb.hide(ctx); result.success(null) }
                    }
                    "orbListen" -> {
                        HesCoreOrb.listenAgain(ctx)
                        result.success(true)
                    }
                    "orbShowReply" -> {
                        HesCoreOrb.showReply(
                            ctx,
                            call.argument<String>("text") ?: "",
                            call.argument<String>("status") ?: "READY",
                        )
                        result.success(true)
                    }
                    // ── Sharing with another HES close by (HesShare.kt) ──
                    "shareReceive" -> result.success(HesShare.receive(ctx, call.argument<String>("name") ?: "HES"))
                    "shareVisible" -> result.success(HesShare.visible(activity))
                    "shareScan" -> { HesShare.scan(ctx); result.success(true) }
                    "shareSend" -> { HesShare.send(ctx, call.argument<String>("at") ?: "", call.argument<String>("manifest") ?: "{}", call.argument<List<String>>("paths") ?: emptyList()); result.success(true) }
                    "shareReply" -> { HesShare.reply(call.argument<Boolean>("yes") == true); result.success(true) }
                    "shareStop" -> { HesShare.stop(); result.success(true) }
                    "callGuardReady" -> result.success(HesCallGuard.ready(activity, call.argument<Boolean>("ask") == true))
                    "callRules" -> { HesCallGuard.save(ctx, call.argument<String>("rules") ?: "{}"); result.success(true) }
                    "callLogBlocked" -> result.success(HesCallGuard.log(ctx))
                    "earsOn" -> result.success(HesTriggers.earsOn(ctx))
                    "castSettings" -> result.success(runCatching { activity.startActivity(Intent("android.settings.CAST_SETTINGS")) }.isSuccess)
                    "apkPath" -> result.success(ctx.applicationInfo.sourceDir)
                    // ── Offline Wi-Fi LAN & Bluetooth P2P Multiplayer Bridge (HesPeerBridge.kt) ──
                    "peerHost" -> {
                        val game = call.argument<String>("game") ?: "HES Game"
                        val code = call.argument<String>("code") ?: ""
                        Thread {
                            val r = HesPeerBridge.host(ctx, game, code)
                            activity.runOnUiThread { result.success(r) }
                        }.start()
                    }
                    "peerScan" -> {
                        Thread {
                            val r = HesPeerBridge.scan(ctx)
                            activity.runOnUiThread { result.success(r) }
                        }.start()
                    }
                    "peerJoin" -> {
                        val target = call.argument<String>("target") ?: ""
                        val port = call.argument<Int>("port") ?: 0
                        Thread {
                            val r = HesPeerBridge.join(ctx, target, port)
                            activity.runOnUiThread { result.success(r) }
                        }.start()
                    }
                    "peerSend" -> {
                        val payload = call.argument<String>("json") ?: "{}"
                        Thread {
                            val ok = HesPeerBridge.send(payload)
                            activity.runOnUiThread { result.success(ok) }
                        }.start()
                    }
                    "peerLeave" -> {
                        Thread {
                            HesPeerBridge.leave()
                            activity.runOnUiThread { result.success(true) }
                        }.start()
                    }
                    // ── Live Real-Time Sensor & Wearable Telemetry (HesLiveTelemetry.kt) ──
                    "startLiveTelemetry" -> result.success(HesLiveTelemetry.start(ctx))
                    "stopLiveTelemetry" -> { HesLiveTelemetry.stop(); result.success(true) }
                    "readLiveTelemetry" -> result.success(HesLiveTelemetry.read(ctx))
                    // ── Offline "Hey HES" Wake-Word Engine (HesWakeWord.kt) ──
                    "wakeWordOn" -> result.success(HesWakeWord.enabled)
                    "setWakeWord" -> {
                        val on = call.argument<Boolean>("on") == true
                        if (on) {
                            val phrases = call.argument<List<String>>("phrases")
                            result.success(HesWakeWord.start(ctx, phrases, call.argument<Boolean>("always") == true))
                        } else {
                            HesWakeWord.stop()
                            result.success(null)
                        }
                    }
                    "pauseWakeWord" -> {
                        HesWakeWord.setPaused(call.argument<Boolean>("paused") == true)
                        result.success(true)
                    }
                    // ── Galaxy Watch / Wear OS Companion & Wrist Haptics (HesWatchBridge.kt) ──
                    "watchHaptic" -> result.success(
                        HesWatchBridge.sendHaptic(
                            ctx,
                            call.argument<String>("pattern") ?: "gentle",
                            call.argument<String>("title") ?: "[ HES WRIST NUDGE ]",
                            call.argument<String>("body") ?: "",
                        )
                    )
                    "watchSyncTile" -> result.success(
                        HesWatchBridge.syncTile(
                            ctx,
                            level = call.argument<Int>("level") ?: 1,
                            rank = call.argument<String>("rank") ?: "E",
                            dailiesDone = call.argument<Int>("dailiesDone") ?: 0,
                            dailiesTotal = call.argument<Int>("dailiesTotal") ?: 0,
                            steps = call.argument<Int>("steps") ?: 0,
                            stepGoal = call.argument<Int>("stepGoal") ?: 8000,
                            bpm = call.argument<Int>("bpm") ?: 0,
                            raidTitle = call.argument<String>("raidTitle") ?: "",
                            raidPct = call.argument<Int>("raidPct") ?: 0,
                            showCard = call.argument<Boolean>("showCard") != false,
                        )
                    )
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("HES_NATIVE", e.message ?: e.toString(), null)
            }
        }
    }

    /** Runs [work] off the main thread and answers on it (long Linux commands must not freeze the UI). */
    private fun background(activity: Activity, result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            val r = runCatching(work)
            activity.runOnUiThread {
                r.fold({ result.success(it) }, { e -> result.error("HES_LINUX", e.message ?: e.toString(), null) })
            }
        }.apply { isDaemon = true; name = "hes-linux-call" }.start()
    }

    @Suppress("DEPRECATION")
    private fun smsManager(c: Context): android.telephony.SmsManager =
        if (Build.VERSION.SDK_INT >= 31) c.getSystemService(android.telephony.SmsManager::class.java) else android.telephony.SmsManager.getDefault()

    /** Sends an SMS directly (SEND_SMS). Null when sent, else why not. */
    fun sendSmsNow(c: Context, to: String, text: String): String? = sendSms(c, to, text)

    private fun sendSms(c: Context, to: String, text: String): String? {
        if (to.isBlank() || text.isBlank()) return "No number or no text."
        if (c.checkSelfPermission(android.Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) return "SMS permission is off"
        return runCatching {
            val sms: android.telephony.SmsManager = smsManager(c)
            val parts = sms.divideMessage(text)
            if (parts.size > 1) sms.sendMultipartTextMessage(to, null, parts, null, null) else sms.sendTextMessage(to, null, text, null, null)
            null
        }.getOrElse { it.message ?: "SMS failed" }
    }

    fun isHomeIntent(i: Intent?) = i?.action == Intent.ACTION_MAIN && i.hasCategory(Intent.CATEGORY_HOME)

    // ── Usage ──

    private fun usageAccess(c: Context): Boolean {
        val ops = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /**
     * Minutes in the foreground per package since 04:00 (HES day). Shielded apps report the guard's own count,
     * which is what the Focus Shield enforces, so the drawer's locks and the "12 / 30 min" lines match the shield.
     */
    /** Sleep, night use, pickups, unlocks and app minutes per date (see [PhoneSignals]); empty without Usage Access. */
    private fun phoneSignals(c: Context, days: Int): List<Map<String, Any?>> {
        if (!usageAccess(c)) return emptyList()
        val now = System.currentTimeMillis()
        val from = Calendar.getInstance().apply {
            timeInMillis = now
            add(Calendar.DAY_OF_MONTH, -days)
            set(Calendar.HOUR_OF_DAY, 12); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val usm = c.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val raw = usm.queryEvents(from, now)
        val evs = ArrayList<UsageTime.Ev>()
        val e = android.app.usage.UsageEvents.Event()
        val keep = setOf(UsageTime.RESUMED, UsageTime.PAUSED, PhoneSignals.SCREEN_ON, PhoneSignals.SCREEN_OFF, PhoneSignals.UNLOCKED)
        var first = Long.MAX_VALUE
        while (raw.hasNextEvent()) {
            raw.getNextEvent(e)
            if (e.timeStamp < first) first = e.timeStamp
            if (e.eventType in keep && e.packageName != c.packageName) evs.add(UsageTime.Ev(e.packageName, e.className ?: "", e.eventType, e.timeStamp))
        }
        // Phones keep only a few days of events: the log starts where it starts, not at [from].
        val logFrom = if (first == Long.MAX_VALUE) now else maxOf(from, first)
        val pm = c.packageManager
        val cats = HashMap<String, String>()
        fun cat(pkg: String) = cats.getOrPut(pkg) {
            val declared = if (Build.VERSION.SDK_INT >= 26) runCatching { pm.getApplicationInfo(pkg, 0).category }.getOrDefault(-1) else -1
            PhoneSignals.category(pkg, declared)
        }
        return PhoneSignals.days(evs, logFrom, now, days).map { d ->
            val byCat = HashMap<String, Int>()
            for ((pkg, m) in d.apps) byCat[cat(pkg)] = (byCat[cat(pkg)] ?: 0) + m
            val top = d.apps.entries.sortedByDescending { it.value }.take(12).associate { it.key to it.value }
            d.copy(apps = top).toMap(byCat)
        }
    }

    private fun usageToday(c: Context): Map<String, Int> {
        val out = HashMap<String, Int>()
        val now = System.currentTimeMillis()
        val start = Calendar.getInstance().apply {
            add(Calendar.HOUR_OF_DAY, -4)
            set(Calendar.HOUR_OF_DAY, 4); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        if (usageAccess(c)) {
            val usm = c.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
            val raw = usm.queryEvents(start, now)
            val evs = ArrayList<UsageTime.Ev>()
            val e = android.app.usage.UsageEvents.Event()
            while (raw.hasNextEvent()) {
                raw.getNextEvent(e)
                if (e.eventType == UsageTime.RESUMED || e.eventType == UsageTime.PAUSED) {
                    evs.add(UsageTime.Ev(e.packageName, e.className ?: "", e.eventType, e.timeStamp))
                }
            }
            for ((pkg, ms) in UsageTime.foregroundMs(evs, start, now)) {
                val m = (ms / 60_000).toInt()
                if (m > 0 && pkg != c.packageName) out[pkg] = m
            }
        }
        val prefs = HesGuard.prefs(c)
        val shielded = HashSet<String>()
        runCatching {
            val rules = org.json.JSONObject(prefs.getString(HesGuard.KEY_CONFIG, "{}") ?: "{}").optJSONArray("rules")
            for (i in 0 until (rules?.length() ?: 0)) rules?.optJSONObject(i)?.optString("packageName")?.let { shielded.add(it) }
        }
        val prefix = "used:${HesGuard.dayKey()}:"
        for ((k, v) in prefs.all) {
            if (!k.startsWith(prefix) || v !is Long) continue
            val pkg = k.removePrefix(prefix)
            val m = (v / 60_000).toInt()
            if (pkg == c.packageName) continue
            if (pkg in shielded) out[pkg] = m else if (m > (out[pkg] ?: 0)) out[pkg] = m
        }
        return out
    }

    // ── Calendar ──

    private fun hasCalendar(c: Context, write: Boolean) =
        c.checkSelfPermission(if (write) android.Manifest.permission.WRITE_CALENDAR else android.Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    private fun events(c: Context, days: Int): List<Map<String, Any?>> {
        val now = System.currentTimeMillis()
        return eventsBetween(c, now, now + days * 86_400_000L, 60)
    }

    /** Every calendar event between two times (the calendar page asks for a month or a year). */
    private fun eventsBetween(c: Context, from: Long, to: Long, max: Int): List<Map<String, Any?>> {
        if (!hasCalendar(c, false)) return emptyList()
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            android.content.ContentUris.appendId(it, from)
            android.content.ContentUris.appendId(it, to)
        }.build()
        val out = ArrayList<Map<String, Any?>>()
        c.contentResolver.query(
            uri,
            arrayOf(CalendarContract.Instances.TITLE, CalendarContract.Instances.BEGIN, CalendarContract.Instances.END, CalendarContract.Instances.ALL_DAY, CalendarContract.Instances.EVENT_ID, CalendarContract.Instances.RRULE, CalendarContract.Instances.EVENT_LOCATION),
            null, null, "${CalendarContract.Instances.BEGIN} ASC",
        )?.use { cur ->
            while (cur.moveToNext() && out.size < max) {
                out.add(mapOf(
                    "title" to cur.getString(0), "start" to cur.getLong(1), "end" to cur.getLong(2), "allDay" to (cur.getInt(3) == 1),
                    "id" to cur.getLong(4), "repeats" to !cur.getString(5).isNullOrEmpty(), "where" to (cur.getString(6) ?: ""),
                ))
            }
        }
        return out
    }

    /** Moves one event (a single one: a repeating one would move them all) or deletes it. Null when done, else why not. */
    private fun changeEvent(c: Context, id: Long, start: Long?, end: Long?, title: String?, delete: Boolean): String? {
        if (!hasCalendar(c, true)) return "Allow Calendar access for HES first."
        val uri = android.content.ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id)
        if (delete) return if (c.contentResolver.delete(uri, null, null) > 0) null else "The calendar did not let HES delete it."
        val v = ContentValues().apply {
            if (start != null) put(CalendarContract.Events.DTSTART, start)
            if (end != null) put(CalendarContract.Events.DTEND, end)
            if (title != null) put(CalendarContract.Events.TITLE, title)
        }
        return if (c.contentResolver.update(uri, v, null, null) > 0) null else "The calendar did not let HES change it."
    }

    /** Returns null on success, else the reason. */
    private fun addEvent(c: Context, title: String, start: Long, end: Long, description: String?): String? {
        if (!hasCalendar(c, true)) return "Allow Calendar access for HES first."
        var calId = -1L
        c.contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.IS_PRIMARY, CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL),
            null, null, null,
        )?.use { cur ->
            while (cur.moveToNext()) {
                if (cur.getInt(2) < CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR) continue
                if (calId < 0 || cur.getInt(1) == 1) calId = cur.getLong(0)
            }
        }
        if (calId < 0) return "No writable calendar on this phone. Add a Google account calendar first."
        val v = ContentValues().apply {
            put(CalendarContract.Events.CALENDAR_ID, calId)
            put(CalendarContract.Events.TITLE, title)
            put(CalendarContract.Events.DTSTART, start)
            put(CalendarContract.Events.DTEND, end)
            put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
            if (description != null) put(CalendarContract.Events.DESCRIPTION, description)
        }
        val uri = c.contentResolver.insert(CalendarContract.Events.CONTENT_URI, v) ?: return "The calendar refused the event."
        val id = uri.lastPathSegment?.toLongOrNull() ?: return null
        c.contentResolver.insert(CalendarContract.Reminders.CONTENT_URI, ContentValues().apply {
            put(CalendarContract.Reminders.EVENT_ID, id)
            put(CalendarContract.Reminders.MINUTES, 10)
            put(CalendarContract.Reminders.METHOD, CalendarContract.Reminders.METHOD_ALERT)
        })
        return null
    }

    /** Copies any readable content:// URI (clipboard image, shared screenshot, PDF) into HES's cache folder. */
    fun copyUriToCache(ctx: Context, uri: Uri, mimeHint: String = ""): String? {
        return runCatching {
            val mime = (ctx.contentResolver.getType(uri) ?: mimeHint).lowercase()
            val ext = when {
                mime.contains("png") -> "png"
                mime.contains("webp") -> "webp"
                mime.contains("gif") -> "gif"
                mime.contains("pdf") -> "pdf"
                mime.contains("text") -> "txt"
                else -> "jpg"
            }
            val dir = java.io.File(ctx.cacheDir, "hes_inbox").apply { mkdirs() }
            // Keep inbox tidy (drop files older than 48h).
            val cutoff = System.currentTimeMillis() - 48L * 3600_000L
            dir.listFiles()?.forEach { if (it.lastModified() < cutoff) runCatching { it.delete() } }
            val out = java.io.File(dir, "hes-${System.currentTimeMillis()}.$ext")
            ctx.contentResolver.openInputStream(uri)?.use { inp ->
                java.io.FileOutputStream(out).use { o ->
                    val buf = ByteArray(32 * 1024)
                    var total = 0L
                    while (true) {
                        val n = inp.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > 25L * 1024 * 1024) throw IllegalStateException("File over 25 MB")
                        o.write(buf, 0, n)
                    }
                }
            } ?: return null
            if (out.length() > 0) out.absolutePath else null
        }.getOrNull()
    }

    /** Reads an image from the Android system clipboard (screenshot, copied photo, browser copy) and saves it to cache. */
    private fun clipboardImage(ctx: Context): String? {
        return runCatching {
            val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as? android.content.ClipboardManager ?: return null
            val clip = cm.primaryClip ?: return null
            for (i in 0 until clip.itemCount) {
                val uri = clip.getItemAt(i)?.uri ?: continue
                val mime = ctx.contentResolver.getType(uri)?.lowercase() ?: ""
                if (mime.startsWith("image/") || uri.toString().contains("image", ignoreCase = true) ||
                    uri.toString().contains("screenshot", ignoreCase = true)) {
                    val saved = copyUriToCache(ctx, uri, mime.ifEmpty { "image/png" })
                    if (saved != null) return saved
                }
            }
            null
        }.getOrNull()
    }

    /** Changes common Android settings (ringer silent/vibrate/normal, DND, volume). Returns null on success else reason. */
    private fun setPhoneSetting(ctx: Context, setting: String, value: String): String? {
        val k = setting.trim().lowercase()
        val v = value.trim().lowercase()
        return runCatching {
            when (k) {
                "ringer", "sound", "silent" -> {
                    val am = ctx.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                    if ((v == "silent" || v == "mute" || (k == "silent" && (v == "on" || v == "true"))) && !nm.isNotificationPolicyAccessGranted) {
                        return "Allow Do Not Disturb access for HES so it can silence the ringer."
                    }
                    am.ringerMode = when {
                        v == "silent" || v == "mute" || (k == "silent" && (v == "on" || v == "true")) -> android.media.AudioManager.RINGER_MODE_SILENT
                        v == "vibrate" -> android.media.AudioManager.RINGER_MODE_VIBRATE
                        else -> android.media.AudioManager.RINGER_MODE_NORMAL
                    }
                    null
                }
                "dnd", "do_not_disturb" -> {
                    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                    if (!nm.isNotificationPolicyAccessGranted) {
                        return "Allow Do Not Disturb access for HES in Android Settings first."
                    }
                    val on = v in setOf("on", "true", "1", "priority", "alarms", "total")
                    val filter = when {
                        !on -> android.app.NotificationManager.INTERRUPTION_FILTER_ALL
                        v == "alarms" -> android.app.NotificationManager.INTERRUPTION_FILTER_ALARMS
                        v == "total" -> android.app.NotificationManager.INTERRUPTION_FILTER_NONE
                        else -> android.app.NotificationManager.INTERRUPTION_FILTER_PRIORITY
                    }
                    nm.setInterruptionFilter(filter)
                    null
                }
                "volume", "media_volume" -> {
                    val am = ctx.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val pct = v.replace("%", "").toIntOrNull()?.coerceIn(0, 100) ?: return "Give volume as 0-100."
                    val max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                    am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, Math.round(max * pct / 100f), 0) // rounded: what was read as 53% goes back to the same step
                    null
                }
                "flashlight", "torch" -> {
                    val cm = ctx.getSystemService(Context.CAMERA_SERVICE) as? android.hardware.camera2.CameraManager
                        ?: return "Camera hardware unavailable."
                    val camId = cm.cameraIdList.firstOrNull { id ->
                        cm.getCameraCharacteristics(id).get(android.hardware.camera2.CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                    } ?: return "No camera flash found on this device."
                    val on = v in setOf("on", "true", "1", "enable")
                    cm.setTorchMode(camId, on)
                    null
                }
                "brightness", "screen_brightness" -> {
                    val pct = v.replace("%", "").toIntOrNull()?.coerceIn(5, 100) ?: return "Give brightness as 5-100."
                    if (Settings.System.canWrite(ctx)) {
                        Settings.System.putInt(ctx.contentResolver, Settings.System.SCREEN_BRIGHTNESS_MODE, Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
                        Settings.System.putInt(ctx.contentResolver, Settings.System.SCREEN_BRIGHTNESS, (pct * 255 / 100).coerceIn(10, 255))
                        null
                    } else {
                        "NEED_WRITE_SETTINGS"
                    }
                }
                "wifi", "wi-fi" -> {
                    val action = if (Build.VERSION.SDK_INT >= 29) Settings.Panel.ACTION_WIFI else Settings.ACTION_WIFI_SETTINGS
                    ctx.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    null
                }
                "bluetooth", "bt" -> {
                    ctx.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    null
                }
                "airplane", "airplane_mode", "airplane_settings" -> {
                    ctx.startActivity(Intent(Settings.ACTION_AIRPLANE_MODE_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    null
                }
                "media", "music" -> {
                    val am = ctx.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                    val key = when (v) {
                        "play" -> android.view.KeyEvent.KEYCODE_MEDIA_PLAY
                        "pause", "stop" -> android.view.KeyEvent.KEYCODE_MEDIA_PAUSE
                        "next", "skip" -> android.view.KeyEvent.KEYCODE_MEDIA_NEXT
                        "prev", "previous", "back" -> android.view.KeyEvent.KEYCODE_MEDIA_PREVIOUS
                        else -> android.view.KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                    }
                    am.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN, key))
                    am.dispatchMediaKeyEvent(android.view.KeyEvent(android.view.KeyEvent.ACTION_UP, key))
                    null
                }
                else -> "Unknown phone setting: $setting"
            }
        }.getOrElse { it.message ?: "Failed to change $setting" }
    }

    private var multicastLock: android.net.wifi.WifiManager.MulticastLock? = null

    private fun acquireMulticastLock(ctx: Context): Boolean {
        return runCatching {
            val wm = ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as? android.net.wifi.WifiManager ?: return false
            val lock = multicastLock ?: wm.createMulticastLock("hes_a2a_mdns").apply {
                setReferenceCounted(true)
                multicastLock = this
            }
            lock.acquire()
            true
        }.getOrDefault(false)
    }

    private fun releaseMulticastLock() {
        runCatching {
            val lock = multicastLock ?: return
            if (lock.isHeld) lock.release()
        }
    }

    /** Reads recent process logcat lines filtered to HES/Flutter/WebView and strips any OAuth/API secrets. */
    private fun readLogcat(lines: Int): String {
        return runCatching {
            val pid = Process.myPid().toString()
            val p = ProcessBuilder("logcat", "-d", "-v", "time", "-t", lines.toString(), "--pid=$pid")
                .redirectErrorStream(true)
                .start()
            val raw = p.inputStream.bufferedReader(Charsets.UTF_8).readText()
            p.waitFor(4, java.util.concurrent.TimeUnit.SECONDS)
            raw.replace(Regex("sk-[A-Za-z0-9_-]{12,}"), "sk-***REDACTED***")
                .replace(Regex("Bearer\\s+[A-Za-z0-9._\\-]{8,}", RegexOption.IGNORE_CASE), "Bearer ***REDACTED***")
                .replace(Regex("hes_[A-Za-z0-9_-]{8,}"), "hes_***REDACTED***")
                .replace(Regex("AIza[A-Za-z0-9_-]{16,}"), "AIza***REDACTED***")
                .replace(Regex("ak_[A-Za-z0-9_-]{10,}"), "ak_***REDACTED***")
                .replace(Regex("(CLAUDE_CODE_OAUTH_TOKEN|GEMINI_API_KEY|OPENAI_API_KEY|API_KEY)=[^\\s'\"&]+"), "$1=***REDACTED***")
                .takeLast(24_000)
        }.getOrElse { "Logcat unavailable: ${it.message}" }
    }

    fun emitPeerEvent(json: String) {
        runCatching { channel?.invokeMethod("peerEvent", mapOf("json" to json)) }
    }
}
