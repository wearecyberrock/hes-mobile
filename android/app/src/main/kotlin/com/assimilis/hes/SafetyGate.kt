package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * On-device confirmation for risky phone-control actions.
 *
 * The check lives here, in the native AccessibilityService, so no model output, prompt or Dart code
 * can skip it. A risky action (send, pay, buy, delete, transfer, ... or anything inside a banking or
 * payment app) shows an Allow / Deny card drawn by the service itself (TYPE_ACCESSIBILITY_OVERLAY).
 * Nothing happens until the person taps Allow. Deny, or no answer within 60 s, refuses the action.
 *
 * AUTO MODE (owner's per-action opt-ins in HES): before HES runs one action of a kind the owner turned on
 * (send, comment, like, post, tools), Dart asks for a [grant]: that kind only, a few taps, a few minutes,
 * inside the target app. Taps of that kind then pass without the card. Money and delete taps are never
 * covered, not even by full allow, and the kill switch ([setKilled]) drops every grant and full allow.
 */
object SafetyGate {

    private val moneyWords = listOf(
        "pay", "payment", "buy", "purchase", "order", "checkout", "check out", "place order",
        "transfer", "withdraw", "deposit", "donate"
    )
    private val deleteWords = listOf(
        "delete", "remove", "erase", "wipe", "reset", "uninstall", "clear data", "factory", "format", "empty trash"
    )
    /** What kind of action a risky word is, for auto-mode grants. */
    private val kindWords = mapOf(
        "send" to listOf("send", "reply all", "forward"),
        "post" to listOf("post", "publish", "share", "tweet"),
        "like" to listOf("subscribe"),
        "call" to listOf("call"),
        "account" to listOf("sign out", "log out", "unsubscribe", "accept", "authorize", "authorise", "approve"),
        "tools" to listOf("confirm", "submit")
    )

    private val riskyWords = moneyWords + deleteWords + kindWords.values.flatten()

    private fun hits(text: String, w: String) = Regex("(^|[^a-z])" + Regex.escape(w) + "([^a-z]|$)").containsMatchIn(text)

    /** The kinds a tap on [label] in [packageName] belongs to: money, delete, send, comment, post, like, call, account, tools. */
    fun kindsOf(label: String?, packageName: String?): Set<String> {
        val out = mutableSetOf<String>()
        val pkg = packageName?.lowercase().orEmpty()
        if (pkg.isNotEmpty() && pkg != "com.assimilis.hes" && moneyPackages.any { pkg.contains(it) }) out.add("money")
        val text = label?.lowercase()?.trim().orEmpty()
        if (text.isEmpty()) return out
        if (moneyWords.any { hits(text, it) }) out.add("money")
        if (deleteWords.any { hits(text, it) }) out.add("delete")
        for ((kind, words) in kindWords) if (words.any { hits(text, it) }) out.add(kind)
        // A comment box's button says Post or Send.
        if ("post" in out || "send" in out) out.add("comment")
        return out
    }

    private class Grant(val kinds: Set<String>, val until: Long, var taps: Int, val packages: List<String>)
    private val grants = mutableListOf<Grant>()

    /** Lets [taps] taps of [kinds] pass for [seconds] (inside [packages] if any). Ignored while killed. */
    fun grant(context: android.content.Context, kinds: Collection<String>, seconds: Int, taps: Int, packages: List<String>) {
        if (isKilled(context)) return
        val safe = kinds.filter { it != "money" && it != "delete" }.toSet()
        if (safe.isEmpty()) return
        synchronized(grants) {
            grants.add(Grant(safe, android.os.SystemClock.elapsedRealtime() + seconds.coerceIn(5, 900) * 1000L, taps.coerceIn(1, 40), packages))
        }
    }

    fun revokeAll() = synchronized(grants) { grants.clear() }

    private fun useGrant(kinds: Set<String>, pkg: String?): Boolean {
        if (kinds.isEmpty() || "money" in kinds || "delete" in kinds) return false
        val now = android.os.SystemClock.elapsedRealtime()
        synchronized(grants) {
            grants.removeAll { it.until < now || it.taps <= 0 }
            val g = grants.firstOrNull { gr ->
                gr.kinds.any { it in kinds } && (gr.packages.isEmpty() || (pkg != null && gr.packages.any { p -> pkg == p || pkg.startsWith("$p.") }))
            } ?: return false
            g.taps--
            return true
        }
    }

    private const val KEY_KILLED = "auto_killed"

    fun isKilled(context: android.content.Context): Boolean =
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).getBoolean(KEY_KILLED, false)

    fun setKilled(context: android.content.Context, on: Boolean) {
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).edit().putBoolean(KEY_KILLED, on).apply()
        if (on) revokeAll()
    }

    /** Whether a tap of [kinds] in [pkg] may go ahead without the card right now. Money and delete: never. */
    fun passes(context: android.content.Context, kinds: Set<String>, pkg: String?): Boolean {
        if ("money" in kinds || "delete" in kinds || isKilled(context)) return false
        return isFullAllow(context) || useGrant(kinds, pkg)
    }

    /** Package-name fragments of banking, payment, wallet and trading apps. */
    private val moneyPackages = listOf(
        "bank", "pay", "wallet", "money", "cash", "finance", "credit", "venmo", "zelle", "revolut",
        "wise", "monzo", "chime", "coinbase", "binance", "crypto", "kraken", "robinhood", "trading",
        "invest", "stripe", "western", "remit", "lynk", "scotia", "ncb", "jmmb", "sagicor"
    )

    private val main = Handler(Looper.getMainLooper())
    private var showing: View? = null

    private const val PREFS = "assimilis_safety"
    private const val KEY_FULL_ALLOW = "full_allow"

    /** Full allow mode: the owner turned prompts off, so every action runs without asking. */
    fun isFullAllow(context: android.content.Context): Boolean =
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).getBoolean(KEY_FULL_ALLOW, false)

    fun setFullAllow(context: android.content.Context, on: Boolean) {
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE).edit().putBoolean(KEY_FULL_ALLOW, on).apply()
    }

    fun riskyReason(label: String?, packageName: String?): String? {
        val pkg = packageName?.lowercase().orEmpty()
        if (pkg.isNotEmpty() && pkg != "com.assimilis.hes" && moneyPackages.any { pkg.contains(it) }) {
            return "This is a banking or payment app ($pkg)."
        }
        val text = label?.lowercase()?.trim().orEmpty()
        if (text.isEmpty()) return null
        val hit = riskyWords.firstOrNull { w -> hits(text, w) }
        return hit?.let { "The button or field says \"${label!!.take(60)}\"." }
    }

    /**
     * Run [action] only after the person allows it. [onDenied] runs if they deny or don't answer.
     * [kinds] / [pkg] let an auto-mode grant (or full allow) skip the card; money and delete never skip it.
     * Must be called on the main thread.
     */
    fun confirm(
        service: AccessibilityService,
        what: String,
        why: String,
        action: () -> Unit,
        onDenied: () -> Unit,
        kinds: Set<String> = emptySet(),
        pkg: String? = null
    ) {
        if (passes(service, kinds, pkg)) { action(); return }
        if (kinds.isEmpty() && !isKilled(service) && isFullAllow(service)) { action(); return }
        dismiss(service)
        val wm = service.getSystemService(android.content.Context.WINDOW_SERVICE) as WindowManager
        var answered = false

        fun dp(v: Int) = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), service.resources.displayMetrics
        ).toInt()

        val card = LinearLayout(service).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(18), dp(20), dp(14))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#171b26"))
                cornerRadius = dp(18).toFloat()
                setStroke(dp(2), Color.parseColor("#3d8c6e"))
            }
        }
        card.addView(TextView(service).apply {
            text = "Assimilis wants to: $what"
            setTextColor(Color.WHITE)
            textSize = 17f
        })
        card.addView(TextView(service).apply {
            text = "$why\nAllow only if you asked for this."
            setTextColor(Color.parseColor("#b8c4d6"))
            textSize = 14f
            setPadding(0, dp(8), 0, dp(12))
        })
        val row = LinearLayout(service).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
        }
        val deny = Button(service).apply {
            text = "Deny"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#3a2230"))
        }
        val allow = Button(service).apply {
            text = "Allow"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#3d8c6e"))
        }
        row.addView(deny)
        row.addView(View(service), LinearLayout.LayoutParams(dp(12), 1))
        row.addView(allow)
        card.addView(row)

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.BOTTOM
            x = 0
            y = dp(48)
            horizontalMargin = 0.04f
        }

        val timeout = Runnable {
            if (!answered) { answered = true; dismiss(service); onDenied() }
        }
        allow.setOnClickListener {
            if (answered) return@setOnClickListener
            answered = true
            main.removeCallbacks(timeout)
            dismiss(service)
            // Let the overlay leave the screen before the gesture lands underneath it.
            main.postDelayed({ action() }, 250)
        }
        deny.setOnClickListener {
            if (answered) return@setOnClickListener
            answered = true
            main.removeCallbacks(timeout)
            dismiss(service)
            onDenied()
        }

        try {
            wm.addView(card, params)
            showing = card
            main.postDelayed(timeout, 60_000)
        } catch (e: Exception) {
            // If the card can't be shown, refuse rather than act unconfirmed.
            answered = true
            onDenied()
        }
    }

    private fun dismiss(service: AccessibilityService) {
        val v = showing ?: return
        showing = null
        try {
            (service.getSystemService(android.content.Context.WINDOW_SERVICE) as WindowManager).removeView(v)
        } catch (_: Exception) {
        }
    }
}
