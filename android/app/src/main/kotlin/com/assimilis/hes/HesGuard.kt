package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.app.ActivityManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/**
 * The Focus Shield, running inside the accessibility service so it works while HES is closed.
 * Counts foreground minutes per guarded app (HES day starts 04:00), applies [GuardLadder],
 * draws [SYSTEM] overlays, speaks warnings, closes apps and leaves reports for the Dart side.
 */
class HesGuard(private val service: AccessibilityService) {
    companion object {
        const val PREFS = "hes_guard"
        const val KEY_CONFIG = "config"
        const val KEY_REPORTS = "reports"
        private val IGNORED = setOf("com.android.systemui", "android", "com.assimilis.hes")

        /** Never shielded, whatever the rules say: calls, messages, camera, settings, clock, emergency. */
        fun essential(pkg: String): Boolean {
            val p = pkg.lowercase()
            return p == "com.android.settings" || p.contains("dialer") || p.contains(".camera") || p.contains("emergency") ||
                p.contains("messaging") || p.endsWith(".mms") || p.contains("incallui") || p.contains("contacts") ||
                p.contains("deskclock") || p.contains("settings") || p == "com.android.phone"
        }

        fun prefs(c: Context): SharedPreferences = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        fun dayKey(now: Long = System.currentTimeMillis()): String {
            val c = Calendar.getInstance().apply { timeInMillis = now - 4 * 3600_000L }
            return "%04d-%02d-%02d".format(c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))
        }

        private val agentBypass = java.util.concurrent.ConcurrentHashMap<String, Long>()

        /** Grants a short-lived bypass for [packageName] while HES executes an active user-initiated post or phone task. */
        fun grantAgentBypass(packageName: String, durationMs: Long = 120_000L) {
            if (packageName.isBlank()) return
            agentBypass[packageName] = System.currentTimeMillis() + durationMs.coerceIn(5_000L, 300_000L)
        }

        fun revokeAgentBypass(packageName: String? = null) {
            if (packageName.isNullOrBlank()) agentBypass.clear() else agentBypass.remove(packageName)
        }

        fun isAgentBypassed(pkg: String): Boolean {
            val now = System.currentTimeMillis()
            val wild = agentBypass["*"]
            if (wild != null) {
                if (now <= wild) return true
                agentBypass.remove("*")
            }
            val until = agentBypass[pkg] ?: return false
            if (now > until) {
                agentBypass.remove(pkg)
                return false
            }
            return true
        }

        fun drainReports(c: Context): String {
            val p = prefs(c)
            val raw = p.getString(KEY_REPORTS, "[]") ?: "[]"
            p.edit().putString(KEY_REPORTS, "[]").apply()
            return raw
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val prefs = prefs(service)
    private var current: String? = null
    private var since = 0L
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var overlay: View? = null
    private var screenOn = true

    private val ticker = object : Runnable {
        override fun run() {
            if (!screenOn) return // nobody is using an app; the screen coming on starts it again
            flush()
            current?.let { evaluate(it) }
            handler.postDelayed(this, 15_000)
        }
    }

    fun start() {
        tts = TextToSpeech(service) { ok ->
            ttsReady = ok == TextToSpeech.SUCCESS
            if (ttsReady) tts?.language = Locale.UK
        }
        handler.postDelayed(ticker, 15_000)
    }

    fun stop() {
        handler.removeCallbacks(ticker)
        flush()
        hideOverlay()
        tts?.shutdown()
    }

    fun setScreenOn(on: Boolean) {
        flush()
        screenOn = on
        handler.removeCallbacks(ticker)
        if (on) handler.postDelayed(ticker, 15_000) else current = null
    }

    /** Called for every window change. */
    fun onForeground(pkg: String?) {
        if (pkg == null || pkg in IGNORED || pkg.contains("inputmethod") || pkg.contains("keyboard")) {
            // Our own overlay windows also report as com.assimilis.hes; only the real HES app stops the clock.
            if (pkg == "com.assimilis.hes" && overlay == null) { flush(); current = null }
            return
        }
        if (pkg == current) return
        flush()
        current = pkg
        since = System.currentTimeMillis()
        evaluate(pkg)
        askWhy(pkg)
    }

    // ── "Why are you here?" ──

    private val asked = HashMap<String, Long>()

    /** A shielded app that is not locked opens with one question. At most once in 20 minutes for each app. */
    private fun askWhy(pkg: String) {
        val cfg = config()
        if (!cfg.optBoolean("askWhy", true) || overlay != null || current != pkg || essential(pkg) || isAgentBypassed(pkg)) return
        val rule = ruleFor(cfg, pkg) ?: return
        val now = System.currentTimeMillis()
        if (!rule.enabled || now - (asked[pkg] ?: 0L) < 20 * 60_000L || (cfg.optJSONObject("passesUntil")?.optLong(pkg, 0) ?: 0) > now) return
        asked[pkg] = now
        val used = minutesUsed(pkg)
        fun done(what: String) = reportStep("why_$what", rule, used)
        fullScreen(
            "WHY ARE YOU HERE?", "${rule.label}, ${used.toInt()} minutes today.\nWhat did you come for?", Color.parseColor("#22D3EE"),
            listOf(
                "Something specific (5 min)" to { done("specific"); later(pkg, rule.label, 5) },
                "A break (15 min)" to { done("break"); later(pkg, rule.label, 15) },
                "Just bored. Close it" to { done("bored"); close(pkg); Unit },
            ),
        )
    }

    private fun later(pkg: String, label: String, min: Int) {
        handler.postDelayed({
            if (current == pkg && overlay == null) banner("TIME", "Your $min minutes on $label are over. Got what you came for?", Color.parseColor("#F5B942"), 6000)
        }, min * 60_000L)
    }

    // ── Website shield ──

    private var lastBar = ""
    private var lastBarAt = 0L
    private var lastBlockHost = ""
    private var lastBlockAt = 0L

    /** The address bar's text in [pkg]'s window: known view ids first, then any field named like an address bar. */
    private fun addressBar(pkg: String, root: AccessibilityNodeInfo): String? {
        for (id in WebFilter.URL_BAR_IDS[pkg].orEmpty()) {
            val t = runCatching { root.findAccessibilityNodeInfosByViewId(id) }.getOrNull().orEmpty().firstNotNullOfOrNull { it.text?.toString() }
            if (!t.isNullOrBlank()) return t
        }
        // Unknown browser (or renamed ids): breadth-first look for an "url"/"location"/"omnibox" field.
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var seen = 0
        while (queue.isNotEmpty() && seen < 250) {
            val n = queue.removeFirst()
            seen++
            val id = n.viewIdResourceName?.lowercase() ?: ""
            if ((id.contains("url") || id.contains("location_bar") || id.contains("omnibox") || id.contains("address")) && !n.text.isNullOrBlank()) {
                return n.text.toString()
            }
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
        }
        return null
    }

    /** The address in the browser [pkg], or null. */
    fun siteIn(pkg: String): String? = service.windows.firstNotNullOfOrNull { w -> w.root?.takeIf { it.packageName?.toString() == pkg }?.let { addressBar(pkg, it) } }

    /** Called on browser window changes. Blocks adult sites (on unless turned off) and the player's own list. */
    fun onBrowser(pkg: String, root: AccessibilityNodeInfo?) {
        if (root == null) return
        val now = System.currentTimeMillis()
        if (now - lastBarAt < 350) return
        lastBarAt = now
        val web = config().optJSONObject("web")
        val adult = web?.optBoolean("adult", true) ?: true
        val sites = web?.optJSONArray("sites")?.let { a -> (0 until a.length()).map { a.optString(it) } }.orEmpty()
        if (!adult && sites.isEmpty()) return
        val bar = addressBar(pkg, root) ?: return
        if (bar == lastBar && now - lastBlockAt > 4000) return // nothing new on screen
        lastBar = bar
        val v = WebFilter.check(bar, adult, sites) ?: return
        val host = WebFilter.hostOf(bar) ?: v.match
        // Back out of the page; if it shows up again right away (a fresh tab), go home instead.
        val again = host == lastBlockHost && now - lastBlockAt < 4000
        service.performGlobalAction(if (again) AccessibilityService.GLOBAL_ACTION_HOME else AccessibilityService.GLOBAL_ACTION_BACK)
        lastBlockHost = host
        lastBlockAt = now
        val day = "web:${dayKey()}"
        prefs.edit().putInt(day, prefs.getInt(day, 0) + 1).apply()
        val text = if (v.reason == "adult") "Adult content blocked.\nThat road ends where you started. Do 20 push-ups instead." else "$host is on your block list.\nYou chose this. Hold the line."
        fullScreen("BLOCKED", text, Color.parseColor("#FF3B5C"), "Understood")
        if (!again) speak(if (v.reason == "adult") "Blocked." else "Blocked. You chose this.")
        val arr = runCatching { JSONArray(prefs.getString(KEY_REPORTS, "[]")) }.getOrDefault(JSONArray())
        arr.put(JSONObject().apply {
            put("step", "site_blocked"); put("package", pkg); put("label", if (v.reason == "adult") "adult site" else host)
            put("reason", v.reason); put("minutes", 0); put("at", now)
        })
        while (arr.length() > 200) arr.remove(0)
        prefs.edit().putString(KEY_REPORTS, arr.toString()).apply()
    }

    // ── Usage bookkeeping ──

    private fun usageKey(pkg: String) = "used:${dayKey()}:$pkg"
    private fun stepsKey(pkg: String) = "steps:${dayKey()}:$pkg"

    private fun flush() {
        val pkg = current ?: return
        if (!screenOn) return
        val now = System.currentTimeMillis()
        val add = (now - since).coerceIn(0, 120_000) // never credit more than 2 min per tick
        since = now
        if (add <= 0) return
        prefs.edit().putLong(usageKey(pkg), prefs.getLong(usageKey(pkg), 0) + add).apply()
    }

    fun minutesUsed(pkg: String): Double = prefs.getLong(usageKey(pkg), 0) / 60_000.0

    private fun stepsDone(pkg: String): MutableSet<GuardLadder.Step> =
        (prefs.getStringSet(stepsKey(pkg), emptySet()) ?: emptySet())
            .mapNotNull { runCatching { GuardLadder.Step.valueOf(it) }.getOrNull() }.toMutableSet()

    // ── Config pushed from Dart ──

    private fun config(): JSONObject = runCatching { JSONObject(prefs.getString(KEY_CONFIG, "{}") ?: "{}") }.getOrDefault(JSONObject())

    private fun ruleFor(cfg: JSONObject, pkg: String): GuardLadder.Rule? {
        val rules = cfg.optJSONArray("rules") ?: return null
        for (i in 0 until rules.length()) {
            val r = rules.optJSONObject(i) ?: continue
            if (r.optString("packageName") != pkg) continue
            // A block for a while ends by the clock, also when HES itself is asleep.
            val over = r.optLong("until", 0L).let { it in 1..System.currentTimeMillis() }
            val was = if (over) r.optJSONObject("was") else null
            return GuardLadder.Rule(
                pkg,
                r.optString("label", pkg),
                was?.optString("mode", "dailyLimit") ?: r.optString("mode", "dailyLimit"),
                r.optInt("dailyLimitMin", 30),
                r.optString("bedtimeStart", "23:00"),
                r.optString("bedtimeEnd", "06:00"),
                if (over) was?.optBoolean("enabled", false) ?: false else r.optBoolean("enabled", true),
            )
        }
        return null
    }

    // ── Ladder ──

    private fun evaluate(pkg: String) {
        val cfg = config()
        if (essential(pkg)) return
        if (isAgentBypassed(pkg)) return
        val rule = ruleFor(cfg, pkg) ?: return
        val passUntil = cfg.optJSONObject("passesUntil")?.optLong(pkg, 0) ?: 0
        val now = Calendar.getInstance()
        val steps = stepsDone(pkg)
        val used = minutesUsed(pkg)
        val ctx = GuardLadder.Context(
            minutesUsed = used,
            stepsDone = steps,
            minuteOfDay = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE),
            dailiesCleared = cfg.optBoolean("dailiesCleared", false),
            penaltyZone = cfg.optBoolean("penaltyZone", false),
            passActive = passUntil > System.currentTimeMillis(),
        )
        val step = GuardLadder.decide(rule, ctx) ?: return
        val persona = cfg.optString("persona", "jarvis")
        val limit = GuardLadder.effectiveLimit(rule, ctx.penaltyZone)
        val (tag, text) = GuardLadder.line(step, rule.label, used, limit, persona, rule.mode)

        if (step != GuardLadder.Step.LOCKOUT) {
            steps.add(step)
            prefs.edit().putStringSet(stepsKey(pkg), steps.map { it.name }.toSet()).apply()
        }
        report(step, rule, used)
        when (step) {
            GuardLadder.Step.NOTICE -> banner(tag, text, Color.parseColor("#22D3EE"), 4500)
            GuardLadder.Step.VOICE -> { banner(tag, text, Color.parseColor("#F5B942"), 6000); speak(text) }
            GuardLadder.Step.DEBUFF -> { fullScreen(tag, text, Color.parseColor("#FF3B5C"), "I'll stop") ; speak(text) }
            GuardLadder.Step.CLOSE -> { speak(text); close(pkg); handler.postDelayed({ fullScreen(tag, text, Color.parseColor("#FF3B5C"), "Understood") }, 700) }
            GuardLadder.Step.LOCKOUT -> { close(pkg); handler.postDelayed({ fullScreen(tag, text, Color.parseColor("#FF3B5C"), "Understood") }, 500) }
        }
    }

    private fun report(step: GuardLadder.Step, rule: GuardLadder.Rule, used: Double) = reportStep(step.name.lowercase(), rule, used)

    private fun reportStep(step: String, rule: GuardLadder.Rule, used: Double) {
        // Lockouts can repeat every time the app is opened; keep one report per minute.
        val arr = runCatching { JSONArray(prefs.getString(KEY_REPORTS, "[]")) }.getOrDefault(JSONArray())
        if (step == "lockout" && arr.length() > 0) {
            val last = arr.optJSONObject(arr.length() - 1)
            if (last?.optString("package") == rule.packageName && last.optString("step") == "lockout" &&
                System.currentTimeMillis() - last.optLong("at") < 60_000) return
        }
        arr.put(JSONObject().apply {
            put("step", step)
            put("package", rule.packageName)
            put("label", rule.label)
            put("minutes", used.toInt())
            put("at", System.currentTimeMillis())
        })
        while (arr.length() > 200) arr.remove(0)
        prefs.edit().putString(KEY_REPORTS, arr.toString()).apply()
    }

    fun close(pkg: String): Boolean {
        val home = service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_HOME)
        handler.postDelayed({
            runCatching {
                (service.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).killBackgroundProcesses(pkg)
            }
        }, 800)
        if (current == pkg) { flush(); current = null }
        return home
    }

    private fun speak(text: String) {
        if (ttsReady) tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "hes-guard")
    }

    // ── Overlays (TYPE_ACCESSIBILITY_OVERLAY: no extra permission needed) ──

    private fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), service.resources.displayMetrics).toInt()

    private fun panel(tag: String, text: String, accent: Int): LinearLayout = LinearLayout(service).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(18), dp(14), dp(18), dp(14))
        background = android.graphics.drawable.GradientDrawable().apply {
            setColor(Color.parseColor("#E6070A12"))
            setStroke(dp(2), accent)
        }
        addView(TextView(service).apply {
            this.text = "[ $tag ]"
            setTextColor(accent)
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            letterSpacing = 0.12f
        })
        addView(TextView(service).apply {
            this.text = text
            setTextColor(Color.parseColor("#E6F7FF"))
            typeface = Typeface.MONOSPACE
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setPadding(0, dp(6), 0, 0)
        })
    }

    private fun wm() = service.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private fun hideOverlay() {
        overlay?.let { runCatching { wm().removeView(it) } }
        overlay = null
    }

    private fun banner(tag: String, text: String, accent: Int, ms: Long) {
        handler.post {
            hideOverlay()
            val v = panel(tag, text, accent)
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT,
            ).apply { gravity = Gravity.TOP; y = dp(36); horizontalMargin = 0.04f }
            runCatching { wm().addView(v, lp); overlay = v }
            handler.postDelayed({ if (overlay === v) hideOverlay() }, ms)
        }
    }

    private fun fullScreen(tag: String, text: String, accent: Int, button: String) = fullScreen(tag, text, accent, listOf(button to {}))

    private fun fullScreen(tag: String, text: String, accent: Int, buttons: List<Pair<String, () -> Unit>>) {
        handler.post {
            hideOverlay()
            val root = LinearLayout(service).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setBackgroundColor(Color.parseColor("#D9200008"))
                setPadding(dp(24), dp(24), dp(24), dp(24))
            }
            val p = panel(tag, text, accent)
            for ((label, act) in buttons) p.addView(Button(service).apply {
                this.text = label.uppercase()
                setTextColor(accent)
                setBackgroundColor(Color.TRANSPARENT)
                typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                setOnClickListener { hideOverlay(); act() }
            })
            root.addView(p)
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            )
            runCatching { wm().addView(root, lp); overlay = root }
            handler.postDelayed({ if (overlay === root) hideOverlay() }, 20_000)
        }
    }
}
