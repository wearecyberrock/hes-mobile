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

/**
 * Floating interactive HTML/JS overlay over ANY Android app (SYSTEM_ALERT_WINDOW).
 * Powers HES customizable popups, escalating nudges, and interactive popup-games (win a game to unlock an app).
 * Runs in a sandboxed WebView (no file access, no navigation) with only the `HESOverlay` JS bridge.
 */
object HesWebOverlay {
    private val main = Handler(Looper.getMainLooper())
    private var rootView: View? = null
    private var activeId: String = ""

    fun canDraw(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(ctx)

    @SuppressLint("SetJavaScriptEnabled")
    fun show(
        ctx: Context,
        id: String,
        title: String,
        html: String,
        fullscreen: Boolean = false,
        dismissible: Boolean = true,
        heightRatio: Double = 0.55,
    ): String? {
        if (!canDraw(ctx)) return "Allow \"Display over other apps\" for HES in Android Settings first."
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
                val flags = WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
                val w = if (fullscreen) WindowManager.LayoutParams.MATCH_PARENT else (dm.widthPixels * 0.92).toInt()
                val h = if (fullscreen) WindowManager.LayoutParams.MATCH_PARENT else (dm.heightPixels * heightRatio.coerceIn(0.22, 0.95)).toInt()
                val params = WindowManager.LayoutParams(w, h, type, flags, PixelFormat.TRANSLUCENT).apply {
                    gravity = Gravity.CENTER
                }

                val container = LinearLayout(ctx).apply {
                    orientation = LinearLayout.VERTICAL
                    background = GradientDrawable().apply {
                        setColor(Color.parseColor("#EE070A12"))
                        setStroke(3, Color.parseColor("#00E5FF"))
                        cornerRadius = if (fullscreen) 0f else 24f
                    }
                    setPadding(16, 16, 16, 16)
                }

                // Header bar with title and emergency close
                val header = LinearLayout(ctx).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(8, 4, 8, 12)
                }
                val titleView = TextView(ctx).apply {
                    text = "[ ${title.uppercase()} ]"
                    setTextColor(Color.parseColor("#00E5FF"))
                    textSize = 13f
                    layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
                }
                header.addView(titleView)
                if (dismissible) {
                    val closeBtn = TextView(ctx).apply {
                        text = " ✕ "
                        setTextColor(Color.parseColor("#FF5370"))
                        textSize = 16f
                        setPadding(16, 4, 16, 4)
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
                    }, "HESOverlay")
                }

                val safeHtml = wrapHtml(html)
                web.loadDataWithBaseURL(null, safeHtml, "text/html", "utf-8", null)
                val frame = FrameLayout(ctx).apply {
                    layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
                    addView(web, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
                }
                container.addView(frame)

                wm.addView(container, params)
                rootView = container
                activeId = id
            }
        }
        return null
    }

    fun dismiss(ctx: Context) {
        main.post { dismissInternal(ctx) }
    }

    private fun dismissInternal(ctx: Context) {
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
        if (t.lowercase().contains("<html")) return t
        return """<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:;">
<style>body{margin:0;padding:12px;background:#070A12;color:#E6F4F1;font-family:system-ui,sans-serif;}
button{background:#00E5FF;color:#070A12;border:none;padding:10px 16px;border-radius:6px;font-weight:700;cursor:pointer;}</style>
</head><body>$t</body></html>"""
    }
}
