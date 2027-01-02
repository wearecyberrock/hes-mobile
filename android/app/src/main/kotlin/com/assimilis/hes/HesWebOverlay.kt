package com.assimilis.hes

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import kotlin.math.pow

/**
 * Floating interactive HTML/JS overlay over ANY Android app (SYSTEM_ALERT_WINDOW).
 * Powers HES customizable popups, auto-disappearing repeating banners, escalating nudges, and interactive popup-games.
 * Includes a native Android background scheduler so `interval` / `time` / `app_open` popups continue firing
 * everywhere over other apps even when HES itself is in the background.
 */
object HesWebOverlay {
    private const val PREFS = "hes_web_overlays"
    private const val KEY_RULES = "rules"

    private val main = Handler(Looper.getMainLooper())
    private var rootView: View? = null
    private var activeId: String = ""
    private var appCtx: Context? = null
    private var schedulerStarted = false

    private val autoDismissRunner = Runnable {
        appCtx?.let { dismissInternal(it) }
    }

    private val nativeTickRunner = object : Runnable {
        override fun run() {
            val c = appCtx ?: return
            val hasWork = tick(c, "")
            if (hasWork) {
                // Nobody sees a popup on a dark screen: look once a minute, and every 5 s when it is on.
                main.postDelayed(this, if (lit(c)) 5_000L else 60_000L)
            } else {
                schedulerStarted = false
            }
        }
    }

    private fun lit(c: Context) = (c.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager)?.isInteractive != false

    fun canDraw(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(ctx)

    /** Persists all overlay rules natively and starts the 5s native scheduler if any repeating rules are enabled. */
    fun syncRules(ctx: Context, rulesJson: String) {
        val c = ctx.applicationContext
        appCtx = c
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY_RULES, rulesJson).apply()
        ensureScheduler(c)
    }

    fun ensureScheduler(ctx: Context) {
        val c = ctx.applicationContext
        appCtx = c
        main.post {
            main.removeCallbacks(nativeTickRunner)
            val raw = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_RULES, "[]") ?: "[]"
            val arr = runCatching { JSONArray(raw) }.getOrNull() ?: JSONArray()
            var hasAuto = false
            for (i in 0 until arr.length()) {
                val r = arr.optJSONObject(i) ?: continue
                if (r.optBoolean("enabled", true) && r.optString("triggerKind", "manual") in setOf("interval", "time", "app_open")) {
                    hasAuto = true
                    break
                }
            }
            if (hasAuto) {
                schedulerStarted = true
                main.postDelayed(nativeTickRunner, 5_000L)
            } else {
                schedulerStarted = false
            }
        }
    }

    /** Evaluates persisted `interval` / `time` / `app_open` rules natively even when HES is backgrounded. */
    fun tick(ctx: Context, foregroundPkg: String = ""): Boolean {
        val c = ctx.applicationContext
        appCtx = c
        if (!canDraw(c)) return true
        val prefs = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_RULES, "[]") ?: "[]"
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return false
        var hasAuto = false
        var changed = false
        val nowMs = System.currentTimeMillis()
        val cal = Calendar.getInstance()
        val isoWeekday = when (cal.get(Calendar.DAY_OF_WEEK)) {
            Calendar.MONDAY -> 1
            Calendar.TUESDAY -> 2
            Calendar.WEDNESDAY -> 3
            Calendar.THURSDAY -> 4
            Calendar.FRIDAY -> 5
            Calendar.SATURDAY -> 6
            else -> 7
        }

        for (i in 0 until arr.length()) {
            val r = arr.optJSONObject(i) ?: continue
            if (!r.optBoolean("enabled", true)) continue
            val kind = r.optString("triggerKind", "manual")
            if (kind !in setOf("interval", "time", "app_open")) continue
            hasAuto = true

            // Don't interrupt an already-visible overlay unless expired
            if (rootView != null) continue
            val snoozedUntil = r.optLong("snoozedUntil", 0L)
            if (snoozedUntil > nowMs) continue

            val cfg = r.optJSONObject("triggerConfig") ?: JSONObject()
            val esc = r.optJSONObject("escalation") ?: JSONObject()
            val escOn = esc.optBoolean("enabled", false)
            val missCount = r.optInt("missCount", 0)
            val lastFiredAt = r.optLong("lastFiredAt", 0L)
            val elapsedMs = if (lastFiredAt == 0L) 999_999_999L else (nowMs - lastFiredAt)
            val elapsedMin = elapsedMs / 60_000L

            val initMin = esc.optInt("initialMinutes", 20).coerceIn(1, 1440)
            val stepFactor = esc.optDouble("stepFactor", 0.65).coerceIn(0.25, 0.95)
            val minMin = esc.optInt("minMinutes", 2).coerceIn(1, 120)
            val maxLvl = esc.optInt("maxLevel", 5).coerceIn(1, 12)
            val waitMin = if (escOn && missCount > 0) {
                (initMin * stepFactor.pow(missCount.coerceAtMost(maxLvl).toDouble())).toInt().coerceIn(minMin, 1440)
            } else if (escOn) {
                initMin
            } else {
                cfg.optInt("intervalMinutes", 30).coerceAtLeast(1)
            }

            val durSec = (r.optInt("durationSeconds", 0).takeIf { it > 0 }
                ?: cfg.optInt("durationSeconds", 0)).coerceIn(0, 600)
            val intervalSec = (r.optInt("intervalSeconds", 0).takeIf { it > 0 }
                ?: cfg.optInt("intervalSeconds", 0)).coerceIn(0, 86400)

            val shouldFire = when (kind) {
                "interval" -> {
                    if (intervalSec > 0 && !escOn) {
                        elapsedMs >= (intervalSec * 1000L + durSec * 1000L)
                    } else {
                        elapsedMin >= waitMin
                    }
                }
                "time" -> {
                    val h = cfg.optInt("hour", -1)
                    val m = cfg.optInt("minute", 0)
                    if (h < 0) false else {
                        val daysArr = cfg.optJSONArray("days")
                        var dayOk = true
                        if (daysArr != null && daysArr.length() > 0) {
                            dayOk = false
                            for (d in 0 until daysArr.length()) {
                                if (daysArr.optInt(d) == isoWeekday) { dayOk = true; break }
                            }
                        }
                        if (!dayOk) false
                        else (cal.get(Calendar.HOUR_OF_DAY) == h && cal.get(Calendar.MINUTE) == m && elapsedMin >= 2) ||
                            (escOn && missCount > 0 && elapsedMin >= waitMin)
                    }
                }
                "app_open" -> {
                    val pkgLower = foregroundPkg.lowercase()
                    val pkgs = cfg.optJSONArray("packages")
                    var pkgMatch = false
                    if (pkgLower.isNotEmpty() && pkgs != null) {
                        for (p in 0 until pkgs.length()) {
                            val needle = pkgs.optString(p, "").lowercase()
                            if (needle.isNotEmpty() && pkgLower.contains(needle)) { pkgMatch = true; break }
                        }
                    }
                    val cool = if (escOn) waitMin else cfg.optInt("cooldownMinutes", 5).coerceAtLeast(1)
                    pkgMatch && elapsedMin >= cool
                }
                else -> false
            }

            if (shouldFire) {
                val id = r.optString("id", "ov_${nowMs}")
                val title = r.optString("name", "HES")
                val mode = r.optString("mode", "card")
                val desc = r.optString("description", "")
                val html = r.optString("html", "").trim().ifEmpty {
                    "<div style='text-align:center'><p style='font-size:15px;margin:6px 0'>${desc.ifEmpty { title }}</p></div>"
                }
                r.put("lastFiredAt", nowMs)
                changed = true
                show(
                    c,
                    id = id,
                    title = title,
                    html = html,
                    fullscreen = (mode == "fullscreen" || mode == "game_lock"),
                    dismissible = true,
                    heightRatio = if (mode == "banner" || mode == "silent_nudge") 0.24 else 0.50,
                    durationSeconds = durSec,
                    mode = mode,
                )
                break
            }
        }
        if (changed) {
            prefs.edit().putString(KEY_RULES, arr.toString()).apply()
        }
        return hasAuto
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun show(
        ctx: Context,
        id: String,
        title: String,
        html: String,
        fullscreen: Boolean = false,
        dismissible: Boolean = true,
        heightRatio: Double = 0.55,
        durationSeconds: Int = 0,
        mode: String = "card",
    ): String? {
        if (!canDraw(ctx)) return "Allow \"Display over other apps\" for HES in Android Settings first."
        appCtx = ctx.applicationContext
        main.post {
            dismissInternal(ctx)
            runCatching {
                val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val dm = ctx.resources.displayMetrics
                val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                } else {
                    @Suppress("DEPRECATION")
                    WindowManager.LayoutParams.TYPE_PHONE
                }
                val isBanner = (mode == "banner" || mode == "silent_nudge") && !fullscreen
                val isCard = !fullscreen && !isBanner
                val flags = WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED or
                    (if (isBanner) (WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL) else WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
                val w = if (fullscreen) WindowManager.LayoutParams.MATCH_PARENT else (dm.widthPixels * 0.92).toInt()
                val maxBannerPx = (160 * dm.density).toInt()
                val effRatio = if (isBanner) heightRatio.coerceIn(0.10, 0.22) else heightRatio.coerceIn(0.24, 0.72)
                val h = when {
                    fullscreen -> WindowManager.LayoutParams.MATCH_PARENT
                    isBanner -> WindowManager.LayoutParams.WRAP_CONTENT
                    isCard -> (dm.heightPixels * effRatio.coerceAtMost(0.42)).toInt()
                    else -> (dm.heightPixels * effRatio).toInt()
                }
                val params = WindowManager.LayoutParams(w, h, type, flags, PixelFormat.TRANSLUCENT).apply {
                    gravity = if (isBanner) (Gravity.TOP or Gravity.CENTER_HORIZONTAL) else Gravity.CENTER
                    if (isBanner) y = (42 * dm.density).toInt()
                }

                val container = LinearLayout(ctx).apply {
                    orientation = LinearLayout.VERTICAL
                    background = GradientDrawable().apply {
                        setColor(Color.parseColor("#EE070A12"))
                        setStroke(3, Color.parseColor("#00E5FF"))
                        cornerRadius = if (fullscreen) 0f else 24f
                    }
                    setPadding(16, 10, 16, 10)
                }

                // Header bar with title and emergency close
                val header = LinearLayout(ctx).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(8, 2, 8, 6)
                }
                val titleView = TextView(ctx).apply {
                    text = if (durationSeconds > 0) "[ ${title.uppercase()} · ${durationSeconds}s ]" else "[ ${title.uppercase()} ]"
                    setTextColor(Color.parseColor("#00E5FF"))
                    textSize = 12f
                    layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
                }
                header.addView(titleView)
                if (dismissible) {
                    val closeBtn = TextView(ctx).apply {
                        text = " ✕ "
                        setTextColor(Color.parseColor("#FF5370"))
                        textSize = 15f
                        setPadding(14, 2, 14, 2)
                        setOnClickListener {
                            notifyDart("overlayEvent", mapOf("id" to id, "event" to "dismiss"))
                            dismissInternal(ctx)
                        }
                    }
                    header.addView(closeBtn)
                }
                container.addView(header)

                val web = WebView(ctx).apply {
                    setBackgroundColor(Color.TRANSPARENT)
                    settings.javaScriptEnabled = true
                    settings.domStorageEnabled = false
                    settings.allowFileAccess = false
                    settings.allowContentAccess = false
                    webViewClient = object : WebViewClient() {
                        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean = true
                    }
                    addJavascriptInterface(object {
                        @JavascriptInterface
                        fun dismiss() {
                            notifyDart("overlayEvent", mapOf("id" to id, "event" to "dismiss"))
                            main.post { dismissInternal(ctx) }
                        }

                        @JavascriptInterface
                        fun win(payload: String?) {
                            notifyDart("overlayEvent", mapOf("id" to id, "event" to "win", "payload" to (payload ?: "")))
                            main.post { dismissInternal(ctx) }
                        }

                        @JavascriptInterface
                        fun snooze(minutes: Int) {
                            notifyDart("overlayEvent", mapOf("id" to id, "event" to "snooze", "minutes" to minutes))
                            main.post { dismissInternal(ctx) }
                        }

                        @JavascriptInterface
                        fun act(actionJson: String?) {
                            notifyDart("overlayEvent", mapOf("id" to id, "event" to "action", "payload" to (actionJson ?: "{}")))
                        }

                        @JavascriptInterface
                        fun logError(msg: String?) {
                            if (!msg.isNullOrBlank()) {
                                notifyDart("overlayEvent", mapOf("id" to id, "event" to "error", "payload" to msg.take(400)))
                            }
                        }
                    }, "HESOverlay")
                }

                val safeHtml = wrapHtml(html)
                web.loadDataWithBaseURL(null, safeHtml, "text/html", "utf-8", null)
                val frame = FrameLayout(ctx).apply {
                    layoutParams = if (isBanner) {
                        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, maxBannerPx.coerceAtMost((110 * dm.density).toInt()))
                    } else {
                        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
                    }
                    addView(web, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
                }
                container.addView(frame)

                wm.addView(container, params)
                rootView = container
                activeId = id

                if (durationSeconds > 0) {
                    main.postDelayed(autoDismissRunner, durationSeconds.coerceIn(1, 600) * 1000L)
                }
            }
        }
        return null
    }

    fun dismiss(ctx: Context) {
        main.post { dismissInternal(ctx) }
    }

    private fun dismissInternal(ctx: Context) {
        main.removeCallbacks(autoDismissRunner)
        val v = rootView ?: return
        rootView = null
        activeId = ""
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
    }

    private fun notifyDart(method: String, args: Map<String, Any?>) {
        main.post {
            runCatching { HesChannel.channel?.invokeMethod(method, args) }
        }
    }

    private fun wrapHtml(raw: String): String {
        val t = raw.trim()
        val errHook = "<script>window.addEventListener('error',function(e){try{HESOverlay.logError(String(e.message))}catch(_){}});</script>"
        if (t.lowercase().contains("<html")) return t
        return """<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;">
$errHook
<style>html,body{margin:0;padding:8px 10px;background:transparent;color:#E6F4F1;font-family:system-ui,sans-serif;}
button{background:#00E5FF;color:#070A12;border:none;padding:9px 15px;border-radius:6px;font-weight:700;cursor:pointer;}</style>
</head><body>$t</body></html>"""
    }
}
