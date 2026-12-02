package com.assimilis.hes

import android.Manifest
import android.annotation.SuppressLint
import android.app.AppOpsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.speech.RecognizerIntent
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * HES V2 Android Thin Shell — 3 focused dark-hologram tabs:
 *  1. HES Live: authenticated server-driven `/hes` dashboard WebView (Local Desktop LAN OR VPS)
 *  2. Journal & Rules: 100% offline-capable quick journal, cached reflex rules & Test Popup
 *  3. Sensors & Link: guided Android permissions wizard + 1-paste Pairing JSON (Local or VPS)
 */
class MainActivity : AppCompatActivity() {
    private lateinit var prefs: HesPrefs
    private lateinit var api: HesApiClient
    private lateinit var voicePlayer: HesVoicePlayer
    private val io = Executors.newSingleThreadExecutor()

    private var voicePopupId = ""
    private var voicePopupTitle = ""
    private var voicePopupMode = "soft"

    private lateinit var tabLiveBtn: Button
    private lateinit var tabJournalBtn: Button
    private lateinit var tabLinkBtn: Button

    private lateinit var liveContainer: FrameLayout
    private lateinit var webView: WebView
    private lateinit var offlineBanner: TextView
    private lateinit var journalScroll: ScrollView
    private lateinit var linkScroll: ScrollView

    private lateinit var jarvisReplyText: TextView
    private lateinit var rulesListText: TextView
    private lateinit var permStatusText: TextView
    private lateinit var syncStatusText: TextView

    companion object {
        const val EXTRA_VOICE_REPLY_POPUP_ID = "hes_voice_popup_id"
        const val EXTRA_VOICE_REPLY_TITLE = "hes_voice_popup_title"
        const val EXTRA_VOICE_REPLY_MODE = "hes_voice_popup_mode"
        private const val REQ_VOICE_INPUT = 9102
        private const val BG = 0xFF03060D.toInt()
        private const val PANEL = 0xFF0A1730.toInt()
        private const val ACCENT = 0xFF38D6FF.toInt()
        private const val INK = 0xFFEAF6FF.toInt()
        private const val MUTED = 0xFF8FB3C9.toInt()
        private const val OK = 0xFF4DFFB5.toInt()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = HesPrefs(applicationContext)
        api = HesApiClient(prefs)
        voicePlayer = HesVoicePlayer(applicationContext)

        setContentView(buildRootUi())
        HesForegroundService.start(applicationContext)

        if (prefs.isPaired) {
            selectTab(0)
            loadLiveDashboard()
        } else {
            selectTab(2)
        }
        handleVoiceIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleVoiceIntent(intent)
    }

    private fun handleVoiceIntent(i: Intent?) {
        val pid = i?.getStringExtra(EXTRA_VOICE_REPLY_POPUP_ID) ?: return
        voicePopupId = pid
        voicePopupTitle = i.getStringExtra(EXTRA_VOICE_REPLY_TITLE) ?: "HES System"
        voicePopupMode = i.getStringExtra(EXTRA_VOICE_REPLY_MODE) ?: "soft"
        selectTab(1)
        launchVoiceCapture("Talk back to JARVIS ($voicePopupTitle)")
    }

    @Suppress("DEPRECATION")
    private fun launchVoiceCapture(prompt: String) {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
        }
        try {
            startActivityForResult(intent, REQ_VOICE_INPUT)
        } catch (_: Exception) {
            Toast.makeText(this, "Voice recognizer not available — type your reply to JARVIS below.", Toast.LENGTH_LONG).show()
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VOICE_INPUT && resultCode == RESULT_OK) {
            val matches = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            val heard = matches?.firstOrNull()?.trim() ?: ""
            if (heard.isNotBlank()) {
                submitJarvisVoiceText(heard, voicePopupId, voicePopupTitle, voicePopupMode)
                voicePopupId = ""; voicePopupTitle = ""
            }
        }
    }

    private fun submitJarvisVoiceText(text: String, popupId: String = "", popupTitle: String = "", mode: String = "soft") {
        val clean = text.trim()
        if (clean.isBlank()) return
        jarvisReplyText.text = "You: \"$clean\"\nJARVIS is thinking…"
        io.execute {
            val res = if (prefs.isPaired) api.voiceReply(clean, popupId, popupTitle, mode) else null
            runOnUiThread {
                if (res != null) {
                    val reply = res.optString("reply", "Noted, sir.")
                    val voiceObj = res.optJSONObject("voice")
                    val eng = voiceObj?.optString("engine", "") ?: ""
                    jarvisReplyText.text = "You: \"$clean\"\nJARVIS ($eng): $reply"
                    voicePlayer.playVoiceResponse(voiceObj, reply)
                } else {
                    prefs.enqueueOfflineJournal(clean, null)
                    val offline = "Offline right now, sir. I saved that to your HES journal queue to sync once connected."
                    jarvisReplyText.text = "You: \"$clean\"\nJARVIS (offline): $offline"
                    voicePlayer.speakOffline(offline)
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        refreshPermissionsAndStatus()
        refreshRulesDisplay()
    }

    override fun onDestroy() {
        voicePlayer.shutdown()
        super.onDestroy()
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun cardBg(strokeColor: Int = 0x6638D6FF): GradientDrawable = GradientDrawable().apply {
        setColor(PANEL)
        cornerRadius = dp(12).toFloat()
        setStroke(dp(1), strokeColor)
    }

    private fun btnBg(primary: Boolean = false): GradientDrawable = GradientDrawable().apply {
        setColor(if (primary) ACCENT else 0xFF0F2347.toInt())
        cornerRadius = dp(8).toFloat()
        setStroke(dp(1), ACCENT)
    }

    private fun makeButton(label: String, primary: Boolean = false, onClick: () -> Unit): Button {
        return Button(this).apply {
            text = label
            isAllCaps = false
            setTextColor(if (primary) BG else INK)
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            background = btnBg(primary)
            setPadding(dp(14), dp(10), dp(14), dp(10))
            setOnClickListener { onClick() }
        }
    }

    private fun makeCard(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = cardBg()
        setPadding(dp(14), dp(14), dp(14), dp(14))
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(12) }
    }

    private fun makeHeader(title: String): TextView = TextView(this).apply {
        text = title
        setTextColor(ACCENT)
        textSize = 15f
        typeface = Typeface.MONOSPACE
        setPadding(0, 0, 0, dp(6))
    }

    private fun makeInput(hintText: String, multiline: Boolean = false): EditText = EditText(this).apply {
        hint = hintText
        setHintTextColor(MUTED)
        setTextColor(INK)
        textSize = 14f
        background = cardBg(0x4438D6FF)
        setPadding(dp(12), dp(10), dp(12), dp(10))
        if (multiline) {
            minLines = 3
            gravity = Gravity.TOP or Gravity.START
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        }
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(10) }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun buildRootUi(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(BG)
        }

        // Top HES header
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(0xFF060E1F.toInt())
            setPadding(dp(16), dp(12), dp(16), dp(10))
        }
        val brand = TextView(this).apply {
            text = "HES  ·  Human Efficiency System"
            setTextColor(ACCENT)
            textSize = 16f
            typeface = Typeface.MONOSPACE
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }
        val reloadBtn = makeButton("Sync", false) {
            if (prefs.isPaired) loadLiveDashboard() else selectTab(2)
            Toast.makeText(this, "Syncing with Assimilis…", Toast.LENGTH_SHORT).show()
        }
        topBar.addView(brand)
        topBar.addView(reloadBtn)
        root.addView(topBar)

        // Content area
        val content = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
        }

        // Tab 1: Live Server-Driven `/hes` WebView
        liveContainer = FrameLayout(this)
        webView = WebView(this).apply {
            setBackgroundColor(BG)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webViewClient = object : WebViewClient() {
                override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                    if (request?.isForMainFrame == true) {
                        offlineBanner.visibility = View.VISIBLE
                        offlineBanner.text = "Offline or server unreachable (${prefs.serverUrl}).\n\nSwitch to Tab 2 (Journal & Rules) to log offline — HES syncs automatically when back on Wi-Fi or VPS."
                    }
                }
            }
        }
        offlineBanner = TextView(this).apply {
            setBackgroundColor(0xEE060E1F.toInt())
            setTextColor(INK)
            textSize = 15f
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(24), dp(24), dp(24))
            visibility = View.GONE
            text = "Pair your Assimilis Desktop (Wi-Fi/LAN) or VPS in Tab 3 (Sensors & Link) to open your live HES dashboard."
        }
        liveContainer.addView(webView)
        liveContainer.addView(offlineBanner)
        content.addView(liveContainer)

        // Tab 2: Offline Quick Journal & Synced Rules
        journalScroll = buildJournalTab()
        content.addView(journalScroll)

        // Tab 3: Sensors, Permissions & Pairing Link
        linkScroll = buildLinkTab()
        content.addView(linkScroll)

        root.addView(content)

        // Bottom 3-tab nav bar
        val nav = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xFF060E1F.toInt())
            setPadding(dp(8), dp(8), dp(8), dp(10))
        }
        tabLiveBtn = makeButton("HES Live", true) { selectTab(0); if (prefs.isPaired) loadLiveDashboard() }
        tabJournalBtn = makeButton("Journal & Rules", false) { selectTab(1) }
        tabLinkBtn = makeButton("Sensors & Link", false) { selectTab(2) }
        for (b in listOf(tabLiveBtn, tabJournalBtn, tabLinkBtn)) {
            b.layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                leftMargin = dp(4); rightMargin = dp(4)
            }
            nav.addView(b)
        }
        root.addView(nav)
        return root
    }

    private fun buildJournalTab(): ScrollView {
        val scroll = ScrollView(this)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), dp(14), dp(14), dp(24))
        }

        val vCard = makeCard()
        vCard.addView(makeHeader("TALK TO JARVIS (FISH AUDIO)"))
        vCard.addView(TextView(this).apply {
            text = "Speak or type to JARVIS anytime. Popups also speak in Fish Audio JARVIS voice and let you talk back directly."
            setTextColor(MUTED); textSize = 13f; setPadding(0, 0, 0, dp(10))
        })
        val vInput = makeInput("Example: Snooze 15m, I am starting push day now")
        jarvisReplyText = TextView(this).apply {
            text = "JARVIS ready (Fish Audio primary · offline TTS fallback)."
            setTextColor(OK); textSize = 13f; setPadding(0, dp(6), 0, dp(10))
        }
        val vRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val micBtn = makeButton("Talk (Mic)", true) { launchVoiceCapture("Talk to JARVIS") }.apply {
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { rightMargin = dp(6) }
        }
        val sendBtn = makeButton("Send", false) {
            val txt = vInput.text.toString().trim()
            if (txt.isBlank()) return@makeButton
            vInput.setText("")
            submitJarvisVoiceText(txt)
        }.apply {
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = dp(6) }
        }
        vRow.addView(micBtn); vRow.addView(sendBtn)
        vCard.addView(vInput)
        vCard.addView(jarvisReplyText)
        vCard.addView(vRow)
        col.addView(vCard)

        val jCard = makeCard()
        jCard.addView(makeHeader("QUICK JOURNAL (OFFLINE-CAPABLE)"))
        jCard.addView(TextView(this).apply {
            text = "Write a quick reflection, workout, win, or slip. Saves immediately and syncs automatically to your local Desktop Assimilis or VPS."
            setTextColor(MUTED); textSize = 13f; setPadding(0, 0, 0, dp(10))
        })
        val jInput = makeInput("Example: Hit gym for Push day, incline bench 30kg x 10. Slept 7.5h, stayed focused.", true)
        val saveBtn = makeButton("Save Journal Entry", true) {
            val txt = jInput.text.toString().trim()
            if (txt.isBlank()) return@makeButton
            prefs.enqueueOfflineJournal(txt, null)
            jInput.setText("")
            Toast.makeText(this, "Saved! Syncing to HES…", Toast.LENGTH_SHORT).show()
            io.execute {
                val q = prefs.getOfflineJournalQueue()
                if (prefs.isPaired && q.length() > 0) {
                    val remaining = org.json.JSONArray()
                    for (i in 0 until q.length()) {
                        val item = q.optJSONObject(i) ?: continue
                        if (!api.sendJournalEntry(item)) remaining.put(item)
                    }
                    prefs.saveOfflineJournalQueue(remaining)
                }
            }
        }
        jCard.addView(jInput)
        jCard.addView(saveBtn)
        col.addView(jCard)

        val testCard = makeCard()
        testCard.addView(makeHeader("TEST LIVE-CODED SYSTEM POPUP"))
        testCard.addView(TextView(this).apply {
            text = "Test the native Draw-Over-Apps WebView popup engine right now (requires Draw Over Apps permission in Tab 3)."
            setTextColor(MUTED); textSize = 13f; setPadding(0, 0, 0, dp(10))
        })
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val softBtn = makeButton("Test Soft Popup", false) { triggerTestPopup("soft") }.apply {
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { rightMargin = dp(6) }
        }
        val hardBtn = makeButton("Test Hard Lock (10s)", true) { triggerTestPopup("hard") }.apply {
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { leftMargin = dp(6) }
        }
        row.addView(softBtn); row.addView(hardBtn)
        testCard.addView(row)
        col.addView(testCard)

        val rCard = makeCard()
        rCard.addView(makeHeader("SYNCED LOCAL REFLEX RULES (<1s OFFLINE)"))
        rulesListText = TextView(this).apply {
            setTextColor(INK); textSize = 13f; typeface = Typeface.MONOSPACE
        }
        rCard.addView(rulesListText)
        col.addView(rCard)

        scroll.addView(col)
        return scroll
    }

    private fun buildLinkTab(): ScrollView {
        val scroll = ScrollView(this)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), dp(14), dp(14), dp(24))
        }

        val pairCard = makeCard()
        pairCard.addView(makeHeader("PAIR WITH ASSIMILIS (LOCAL DESKTOP OR VPS)"))
        pairCard.addView(TextView(this).apply {
            text = "100% local-first: open HES > Connect HES on your Desktop Assimilis (or VPS), generate a Pairing Bundle, and paste the JSON below."
            setTextColor(MUTED); textSize = 13f; setPadding(0, 0, 0, dp(10))
        })
        val bundleInput = makeInput("Paste Pairing Bundle JSON here…", true)
        val urlInput = makeInput("Primary URL (e.g., http://192.168.1.42:8765 or https://elevedenbot.tech)").apply {
            setText(prefs.serverUrl)
        }
        val fallbackInput = makeInput("Optional Fallback URL (VPS or secondary IP)").apply {
            setText(prefs.fallbackUrl)
        }
        syncStatusText = TextView(this).apply {
            setTextColor(OK); textSize = 13f; setPadding(0, dp(4), 0, dp(10))
        }
        val pairBtn = makeButton("Save Pairing & Connect", true) {
            val raw = bundleInput.text.toString().trim()
            if (raw.startsWith("{")) {
                val ok = try { prefs.importPairingBundle(raw) } catch (_: Exception) { false }
                if (!ok) {
                    Toast.makeText(this, "Invalid Pairing Bundle JSON.", Toast.LENGTH_LONG).show()
                    return@makeButton
                }
                urlInput.setText(prefs.serverUrl)
                fallbackInput.setText(prefs.fallbackUrl)
                bundleInput.setText("")
            } else {
                prefs.serverUrl = urlInput.text.toString().trim()
                prefs.fallbackUrl = fallbackInput.text.toString().trim()
            }
            HesForegroundService.start(applicationContext)
            refreshPermissionsAndStatus()
            if (prefs.isPaired) {
                Toast.makeText(this, "HES paired! Loading live dashboard…", Toast.LENGTH_SHORT).show()
                selectTab(0)
                loadLiveDashboard()
            } else {
                Toast.makeText(this, "Saved URLs. Paste Pairing JSON with token to finish.", Toast.LENGTH_LONG).show()
            }
        }
        pairCard.addView(bundleInput)
        pairCard.addView(urlInput)
        pairCard.addView(fallbackInput)
        pairCard.addView(syncStatusText)
        pairCard.addView(pairBtn)
        col.addView(pairCard)

        val permCard = makeCard()
        permCard.addView(makeHeader("ANDROID SENSORS & PERMISSIONS WIZARD"))
        permStatusText = TextView(this).apply {
            setTextColor(INK); textSize = 13f; typeface = Typeface.MONOSPACE; setPadding(0, 0, 0, dp(10))
        }
        permCard.addView(permStatusText)

        val perms = listOf(
            "1. Draw Over Apps (System Popups)" to {
                startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
            },
            "2. Accessibility (Browser URLs + Hard Exit)" to {
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            },
            "3. Usage Access (Per-App Screen Time)" to {
                startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
            },
            "4. Notification Access (Bank Alerts)" to {
                startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            },
            "5. Unrestricted Battery (Always-On Daemon)" to {
                try {
                    startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                } catch (_: Exception) {
                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                }
            },
            "6. Microphone, Notifications, Steps & Location" to {
                val req = mutableListOf(
                    Manifest.permission.RECORD_AUDIO,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                    Manifest.permission.ACCESS_FINE_LOCATION
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) req.add(Manifest.permission.ACTIVITY_RECOGNITION)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) req.add(Manifest.permission.POST_NOTIFICATIONS)
                ActivityCompat.requestPermissions(this, req.toTypedArray(), 901)
            }
        )
        for ((label, action) in perms) {
            val b = makeButton(label, false, action).apply {
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = dp(8) }
            }
            permCard.addView(b)
        }
        col.addView(permCard)

        scroll.addView(col)
        return scroll
    }

    private fun selectTab(idx: Int) {
        liveContainer.visibility = if (idx == 0) View.VISIBLE else View.GONE
        journalScroll.visibility = if (idx == 1) View.VISIBLE else View.GONE
        linkScroll.visibility = if (idx == 2) View.VISIBLE else View.GONE

        val buttons = listOf(tabLiveBtn, tabJournalBtn, tabLinkBtn)
        buttons.forEachIndexed { i, b ->
            val active = i == idx
            b.background = btnBg(active)
            b.setTextColor(if (active) BG else INK)
        }
        if (idx == 1) refreshRulesDisplay()
        if (idx == 2) refreshPermissionsAndStatus()
    }

    private fun loadLiveDashboard() {
        if (!prefs.isPaired) {
            offlineBanner.visibility = View.VISIBLE
            return
        }
        offlineBanner.visibility = View.GONE
        io.execute {
            val sess = api.exchangeWebViewSession()
            runOnUiThread {
                if (sess == null) {
                    offlineBanner.visibility = View.VISIBLE
                    offlineBanner.text = "Could not reach ${prefs.serverUrl}.\n\nEnsure Assimilis Desktop Wi-Fi/LAN access is enabled (or check VPS), or use Tab 2 offline."
                    return@runOnUiThread
                }
                val (base, cookie) = sess
                if (!cookie.isNullOrBlank()) {
                    val cm = CookieManager.getInstance()
                    cm.setAcceptCookie(true)
                    cm.setCookie(base, cookie)
                    cm.flush()
                }
                webView.loadUrl("$base/hes")
            }
        }
    }

    private fun triggerTestPopup(mode: String) {
        if (!Settings.canDrawOverlays(this)) {
            Toast.makeText(this, "Grant 'Draw Over Apps' in Tab 3 first!", Toast.LENGTH_LONG).show()
            selectTab(2)
            return
        }
        val hit = HesCrypto.RuleHit(
            ruleId = "test",
            name = if (mode == "hard") "Hard Lock Test" else "Soft Intervention Test",
            mode = mode,
            forceExitApp = false,
            lockSeconds = if (mode == "hard") 10 else 0,
            cooldownSec = 0,
            message = "This live-coded HES WebView overlay draws above every Android app. Tap the badge 5x anytime for emergency escape.",
            questTitle = "20 push-ups right now",
            matched = "manual test"
        )
        HesOverlayService.showPopup(
            context = applicationContext,
            popupId = "test-${System.currentTimeMillis()}",
            title = hit.name,
            mode = mode,
            lockSeconds = hit.lockSeconds,
            html = HesCrypto.buildOfflineReflexHtml(hit),
            verified = true
        )
    }

    private fun refreshRulesDisplay() {
        val rules = prefs.getRules()
        val sb = StringBuilder()
        for (i in 0 until rules.length()) {
            val r = rules.optJSONObject(i) ?: continue
            val state = if (r.optBoolean("enabled", true)) "ON" else "OFF"
            val mode = r.optString("mode", "soft").uppercase()
            sb.append("[$state · $mode] ${r.optString("name")}\n")
        }
        rulesListText.text = if (sb.isEmpty()) "No rules cached yet." else sb.toString().trim()
    }

    private fun hasUsageAccess(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        val mode = appOps.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun hasAccessibilityEnabled(): Boolean {
        val enabled = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return enabled.contains(packageName)
    }

    private fun hasNotificationListener(): Boolean {
        return NotificationManagerCompat.getEnabledListenerPackages(this).contains(packageName)
    }

    private fun hasUnrestrictedBattery(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    private fun refreshPermissionsAndStatus() {
        val mark = { ok: Boolean -> if (ok) "[OK]" else "[NEEDED]" }
        permStatusText.text = buildString {
            append("${mark(Settings.canDrawOverlays(this@MainActivity))} Draw Over Apps (Popups)\n")
            append("${mark(hasAccessibilityEnabled())} Accessibility (URLs + Hard Exit)\n")
            append("${mark(hasUsageAccess())} Usage Access (Screen Time)\n")
            append("${mark(hasNotificationListener())} Notification Access (Bank Alerts)\n")
            append("${mark(hasUnrestrictedBattery())} Unrestricted Battery\n")
            val loc = ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            val mic = ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
            append("${mark(loc)} Location (Gym / Home Places)\n")
            append("${mark(mic)} Microphone (Talk to JARVIS)")
        }
        val pairedStr = if (prefs.isPaired) "PAIRED -> ${prefs.serverUrl}" else "NOT PAIRED"
        syncStatusText.text = "$pairedStr · ${prefs.lastSyncStatus} · Queued journals: ${prefs.getOfflineJournalQueue().length()}"
    }
}
