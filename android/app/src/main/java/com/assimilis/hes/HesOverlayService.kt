package com.assimilis.hes

import android.annotation.SuppressLint
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebView
import org.json.JSONObject
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Frameless transparent Android SYSTEM_ALERT_WINDOW overlay hosting a live-coded Assimilis
 * HTML/CSS/JS WebView with native window.HES voice + action bridge.
 */
class HesOverlayService : Service() {
    private var windowManager: WindowManager? = null
    private var webView: WebView? = null
    private var voicePlayer: HesVoicePlayer? = null
    private lateinit var prefs: HesPrefs
    private lateinit var api: HesApiClient
    private val mainHandler = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var activePopupId: String = ""
    private var activeTitle: String = ""
    private var activeMode: String = "soft"

    companion object {
        const val EXTRA_POPUP_ID = "popup_id"
        const val EXTRA_TITLE = "title"
        const val EXTRA_MODE = "mode"
        const val EXTRA_LOCK_SEC = "lock_sec"
        const val EXTRA_HTML = "html"

        fun showPopup(
            context: Context,
            popupId: String,
            title: String,
            mode: String,
            lockSeconds: Int,
            html: String,
            verified: Boolean
        ) {
            if (!verified || !Settings.canDrawOverlays(context)) return
            val i = Intent(context, HesOverlayService::class.java).apply {
                putExtra(EXTRA_POPUP_ID, popupId)
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_MODE, mode)
                putExtra(EXTRA_LOCK_SEC, lockSeconds)
                putExtra(EXTRA_HTML, html)
            }
            try {
                context.startService(i)
            } catch (_: Exception) {
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        prefs = HesPrefs(applicationContext)
        api = HesApiClient(prefs)
        voicePlayer = HesVoicePlayer(applicationContext)
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || !Settings.canDrawOverlays(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val html = intent.getStringExtra(EXTRA_HTML) ?: ""
        if (html.isBlank()) {
            stopSelf()
            return START_NOT_STICKY
        }
        activePopupId = intent.getStringExtra(EXTRA_POPUP_ID) ?: ""
        activeTitle = intent.getStringExtra(EXTRA_TITLE) ?: "HES System"
        val mode = intent.getStringExtra(EXTRA_MODE) ?: "soft"
        activeMode = mode

        removeExistingOverlay()
        alertSoundAndVibrate(mode == "hard")

        val wv = WebView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = false
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            addJavascriptInterface(HesJsBridge(), "HES")
            loadDataWithBaseURL("https://hes.local/", html, "text/html", "utf-8", null)
        }

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.CENTER
        }

        try {
            windowManager?.addView(wv, lp)
            webView = wv
        } catch (_: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun alertSoundAndVibrate(isHard: Boolean) {
        try {
            @Suppress("DEPRECATION")
            val vib = getSystemService(VIBRATOR_SERVICE) as? Vibrator
            val pattern = if (isHard) longArrayOf(0, 350, 150, 350, 150, 500) else longArrayOf(0, 220, 120, 220)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vib?.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vib?.vibrate(pattern, -1)
            }
        } catch (_: Exception) {}
        try {
            val uri = RingtoneManager.getDefaultUri(
                if (isHard) RingtoneManager.TYPE_ALARM else RingtoneManager.TYPE_NOTIFICATION
            )
            RingtoneManager.getRingtone(applicationContext, uri)?.play()
        } catch (_: Exception) {}
    }

    private fun removeExistingOverlay() {
        webView?.let { v ->
            try { windowManager?.removeView(v) } catch (_: Exception) {}
            try { v.destroy() } catch (_: Exception) {}
        }
        webView = null
    }

    override fun onDestroy() {
        voicePlayer?.shutdown()
        removeExistingOverlay()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun pushReplyToWebView(reply: String, heard: String) {
        val js = "window.__hesJarvisReply && window.__hesJarvisReply(${JSONObject.quote(reply)}, ${JSONObject.quote(heard)});"
        mainHandler.post {
            try { webView?.evaluateJavascript(js, null) } catch (_: Exception) {}
        }
    }

    inner class HesJsBridge {
        @JavascriptInterface
        fun speak(text: String?) {
            val say = (text ?: "").trim()
            if (say.isBlank()) return
            io.execute {
                val res = if (prefs.isPaired) api.speak(say, "jarvis") else null
                mainHandler.post { voicePlayer?.playVoiceResponse(res, say) }
            }
        }

        @JavascriptInterface
        fun sendVoiceReply(text: String?) {
            val heard = (text ?: "").trim()
            if (heard.isBlank()) return
            io.execute {
                val res = if (prefs.isPaired) api.voiceReply(heard, activePopupId, activeTitle, activeMode) else null
                if (res != null) {
                    val replyText = res.optString("reply", "Noted, sir.")
                    val voiceObj = res.optJSONObject("voice")
                    pushReplyToWebView(replyText, heard)
                    mainHandler.post { voicePlayer?.playVoiceResponse(voiceObj, replyText) }
                } else {
                    prefs.enqueueOfflineJournal(heard, null)
                    val offlineReply = "Offline right now. I saved your reply to the HES journal queue to sync shortly."
                    pushReplyToWebView(offlineReply, heard)
                    mainHandler.post { voicePlayer?.speakOffline(offlineReply) }
                }
            }
        }

        @JavascriptInterface
        fun startVoiceReply() {
            mainHandler.post {
                val i = Intent(applicationContext, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    putExtra(MainActivity.EXTRA_VOICE_REPLY_POPUP_ID, activePopupId)
                    putExtra(MainActivity.EXTRA_VOICE_REPLY_TITLE, activeTitle)
                    putExtra(MainActivity.EXTRA_VOICE_REPLY_MODE, activeMode)
                }
                try {
                    startActivity(i)
                    removeExistingOverlay()
                    stopSelf()
                } catch (_: Exception) {
                    pushReplyToWebView("Type your reply in the box above.", "")
                }
            }
        }

        @JavascriptInterface
        fun sendAction(action: String, payloadJson: String?) {
            val payload = try { JSONObject(payloadJson ?: "{}") } catch (_: Exception) { JSONObject() }
            val pid = activePopupId
            if (pid.isNotBlank() && !pid.startsWith("offline-") && !pid.startsWith("test-")) {
                io.execute { api.sendPopupAction(pid, action, payload) }
            } else if (action == "journal") {
                val note = payload.optString("note", "Popup reflection")
                prefs.enqueueOfflineJournal(note, null)
            }
            mainHandler.post {
                removeExistingOverlay()
                stopSelf()
            }
        }

        @JavascriptInterface
        fun dismiss() {
            sendAction("dismiss", "{}")
        }

        @JavascriptInterface
        fun saveJournal(text: String, mood: Int) {
            prefs.enqueueOfflineJournal(text, if (mood in 1..5) mood else null)
            dismiss()
        }
    }
}
