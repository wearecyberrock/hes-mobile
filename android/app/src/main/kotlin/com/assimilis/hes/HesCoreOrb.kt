package com.assimilis.hes

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs

/**
 * Floating translucent HES "Core Orb" + Gemini-style Live Screen-Vision Mini-Sheet over any Android app.
 * - Drag anywhere along the screen edge; auto-hides while HES itself is foregrounded.
 * - Tap once -> expands translucent Manhwa HUD mini-sheet over the active app (no app switch!)
 *   with ASK SCREEN, LIVE WATCH, OCR DRAFT, and OPEN CORE.
 * - Long-press -> instant ASK SCREEN capture & reply right over the current app.
 * - Privacy Vault check: refuses screenshots on sensitive/blocked apps (password managers, authenticators, banking).
 */
object HesCoreOrb {
    private val main = Handler(Looper.getMainLooper())
    private var orbView: View? = null
    private var sheetView: View? = null
    private var borderView: View? = null
    private var replyTextView: TextView? = null
    private var statusTextView: TextView? = null
    private var promptInputView: EditText? = null
    @Volatile private var userEnabled = false
    @Volatile private var liveWatchOn = false
    private var asked = ""
    private var askedAt = 0L
    private var askPhase = ""

    val isShowing: Boolean get() = userEnabled || orbView != null

    private val blockedHints = listOf(
        "1password", "bitwarden", "keepass", "lastpass", "dashlane", "authenticator", "authy",
        "wallet", "paypal", "venmo", "cashapp", "bank", "chase", "wellsfargo", "revolut", "wise",
        "keyguard", "biometric", "credential"
    )

    private fun isProtectedApp(pkg: String): Boolean {
        val low = pkg.lowercase()
        return low.isNotEmpty() && blockedHints.any { low.contains(it) }
    }

    /** Auto-hides the floating orb while HES itself is foregrounded so it never covers right-edge HES controls. */
    fun onAppVisibilityChanged(ctx: Context, visible: Boolean) {
        if (!userEnabled) return
        main.post {
            if (visible) {
                hideSheetInternal(ctx)
                hideInternal(ctx)
            } else if (orbView == null) {
                showInternal(ctx)
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    fun show(ctx: Context): String? {
        if (!HesWebOverlay.canDraw(ctx)) return "Allow \"Display over other apps\" for HES in Android Settings first."
        userEnabled = true
        main.post {
            if (HesPopupWatch.appVisible) {
                hideInternal(ctx)
            } else {
                showInternal(ctx)
            }
        }
        return null
    }

    /** Updates the floating mini-sheet with Core's live answer (or opens the sheet if hidden while outside HES). */
    fun showReply(ctx: Context, text: String, status: String = "READY") {
        main.post {
            if (sheetView == null && !HesPopupWatch.appVisible && HesWebOverlay.canDraw(ctx)) {
                showSheetInternal(ctx)
            }
            if (status.equals("THINKING", true)) return@post // the ticker already says so, with the seconds
            val q = asked
            if (askedAt != 0L) settle()
            val bad = status.equals("ERROR", true)
            statusTextView?.setTextColor(Color.parseColor(if (bad) "#F87171" else if (status.equals("ANSWERED", true)) "#34D399" else "#A06BF2"))
            statusTextView?.text = "[ HES // ${status.uppercase()} ]"
            replyTextView?.text = (if (q.isEmpty()) "" else "You: $q\n\n") + text.ifBlank { "Ready. Type a question, or tap ASK SCREEN." }
            if (bad && q.isNotEmpty() && promptInputView?.text.isNullOrBlank()) promptInputView?.setText(q)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun showInternal(ctx: Context) {
        hideInternal(ctx)
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val density = ctx.resources.displayMetrics.density
            val size = (48 * density).toInt()
            val type = overlayWindowType()
            val params = WindowManager.LayoutParams(
                size,
                size,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.END
                x = (8 * density).toInt()
                y = (220 * density).toInt()
            }

            val orb = TextView(ctx).apply {
                text = "◈"
                gravity = Gravity.CENTER
                setTextColor(Color.parseColor("#A06BF2"))
                textSize = 20f
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.parseColor("#D9070A12"))
                    setStroke((2 * density).toInt(), Color.parseColor(if (liveWatchOn) "#34D399" else "#A06BF2"))
                }
                elevation = 10 * density
            }

            var startX = 0
            var startY = 0
            var downRawX = 0f
            var downRawY = 0f
            var downTime = 0L
            var longPressed = false
            val longPressRunner = Runnable {
                longPressed = true
                showSheetInternal(ctx)
                triggerVisionAsk(ctx, "Analyze what is on my screen and help me.")
            }

            orb.setOnTouchListener { _, ev ->
                when (ev.action) {
                    MotionEvent.ACTION_DOWN -> {
                        startX = params.x
                        startY = params.y
                        downRawX = ev.rawX
                        downRawY = ev.rawY
                        downTime = System.currentTimeMillis()
                        longPressed = false
                        main.postDelayed(longPressRunner, 550)
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (downRawX - ev.rawX).toInt()
                        val dy = (ev.rawY - downRawY).toInt()
                        if (abs(dx) > 12 || abs(dy) > 12) {
                            main.removeCallbacks(longPressRunner)
                        }
                        params.x = (startX + dx).coerceAtLeast(0)
                        params.y = (startY + dy).coerceAtLeast(40)
                        runCatching { wm.updateViewLayout(orb, params) }
                        true
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        main.removeCallbacks(longPressRunner)
                        val moved = abs(downRawX - ev.rawX) > 16 || abs(ev.rawY - downRawY) > 16
                        val elapsed = System.currentTimeMillis() - downTime
                        if (!moved && !longPressed && elapsed < 520) {
                            if (sheetView != null) {
                                hideSheetInternal(ctx)
                            } else {
                                showSheetInternal(ctx)
                            }
                        }
                        true
                    }
                    else -> false
                }
            }

            wm.addView(orb, params)
            orbView = orb
        }
    }

    private fun showSheetInternal(ctx: Context) {
        hideSheetInternal(ctx)
        if (!HesWebOverlay.canDraw(ctx)) return
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val d = ctx.resources.displayMetrics.density
            val dp = { v: Int -> (v * d).toInt() }
            val maxW = (ctx.resources.displayMetrics.widthPixels * 0.92f).toInt().coerceAtMost(dp(380))

            val root = LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(14), dp(12), dp(14), dp(12))
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#EE0B101B"))
                    setStroke(dp(1), Color.parseColor("#A06BF2"))
                    cornerRadius = dp(12).toFloat()
                }
                elevation = dp(14).toFloat()
            }

            // Header row
            val header = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val statusTv = TextView(ctx).apply {
                text = "[ HES // READY ]"
                setTextColor(Color.parseColor("#A06BF2"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
                typeface = Typeface.MONOSPACE
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            }
            statusTextView = statusTv
            val closeBtn = TextView(ctx).apply {
                text = "✕"
                setTextColor(Color.parseColor("#94A3B8"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                setPadding(dp(10), dp(2), dp(4), dp(2))
                setOnClickListener { hideSheetInternal(ctx) }
            }
            header.addView(statusTv)
            header.addView(closeBtn)
            root.addView(header)

            // Reply display area
            val scroll = ScrollView(ctx).apply {
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(140)).apply {
                    topMargin = dp(8)
                }
            }
            val replyTv = TextView(ctx).apply {
                text = "Type a question and press Send. ASK SCREEN also shows HES what is on your screen."
                setTextColor(Color.parseColor("#E6EDF3"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            }
            replyTextView = replyTv
            scroll.addView(replyTv)
            root.addView(scroll)

            // The question: Done on the keyboard or the arrow sends it
            val input = EditText(ctx).apply {
                hint = "Ask HES anything…"
                setHintTextColor(Color.parseColor("#64748B"))
                setTextColor(Color.parseColor("#E6EDF3"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setSingleLine(true)
                imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
                setOnEditorActionListener { _, action, ev ->
                    val enter = ev != null && ev.keyCode == KeyEvent.KEYCODE_ENTER
                    if (action == EditorInfo.IME_ACTION_SEND || action == EditorInfo.IME_ACTION_DONE || action == EditorInfo.IME_ACTION_GO || (enter && ev?.action == KeyEvent.ACTION_DOWN)) {
                        sendTyped(ctx)
                        true
                    } else {
                        enter
                    }
                }
                setPadding(dp(10), dp(8), dp(10), dp(8))
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#111827"))
                    setStroke(dp(1), Color.parseColor("#1F2937"))
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(0, dp(42), 1f)
            }
            promptInputView = input
            val sendBtn = TextView(ctx).apply {
                text = "➤"
                contentDescription = "Send"
                gravity = Gravity.CENTER
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#7C3AED"))
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(dp(48), dp(42)).apply { marginStart = dp(6) }
                setOnClickListener { sendTyped(ctx) }
            }
            root.addView(LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(8) }
                addView(input)
                addView(sendBtn)
            })

            // Action row 1: ASK SCREEN + LIVE WATCH
            val row1 = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(8)
                }
            }
            fun makeBtn(label: String, bgHex: String, fgHex: String, onClick: () -> Unit): Button = Button(ctx).apply {
                text = label
                isAllCaps = true
                setTextColor(Color.parseColor(fgHex))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.MONOSPACE
                background = GradientDrawable().apply {
                    setColor(Color.parseColor(bgHex))
                    setStroke(dp(1), Color.parseColor("#A06BF2"))
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(0, dp(38), 1f).apply {
                    marginEnd = dp(6)
                }
                setOnClickListener { onClick() }
            }

            row1.addView(makeBtn("ASK SCREEN", "#0284C7", "#FFFFFF") {
                val q = promptInputView?.text?.toString()?.trim().orEmpty()
                triggerVisionAsk(ctx, q.ifEmpty { "What is on my screen right now? Summarize or help me." })
            })
            val liveBtn = makeBtn(if (liveWatchOn) "LIVE: ON" else "LIVE WATCH", if (liveWatchOn) "#059669" else "#111827", "#E6EDF3") {
                toggleLiveWatch(ctx)
            }
            (liveBtn.layoutParams as LinearLayout.LayoutParams).marginEnd = 0
            row1.addView(liveBtn)
            root.addView(row1)

            // Action row 2: OCR DRAFT + OPEN CORE
            val row2 = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(6)
                }
            }
            row2.addView(makeBtn("OCR DRAFT", "#111827", "#A06BF2") {
                hideSheetInternal(ctx)
                main.postDelayed({
                    HesOcr.ocrScreen { res ->
                        val text = (res["text"] as? String).orEmpty().trim()
                        if (text.isNotEmpty()) {
                            HesChannel.pendingShared = mapOf(
                                "path" to null,
                                "text" to "Help me with this screen text:\n$text",
                                "mime" to "text/plain",
                            )
                        }
                        launchHes(ctx)
                        main.post { HesChannel.channel?.invokeMethod("sharedInput", null) }
                    }
                }, 220)
            })
            val openBtn = makeBtn("OPEN CORE", "#111827", "#E6EDF3") {
                hideSheetInternal(ctx)
                launchHes(ctx)
                HesChannel.channel?.invokeMethod("orbTap", null)
            }
            (openBtn.layoutParams as LinearLayout.LayoutParams).marginEnd = 0
            row2.addView(openBtn)
            root.addView(row2)

            val params = WindowManager.LayoutParams(
                maxW,
                WindowManager.LayoutParams.WRAP_CONTENT,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                y = dp(40)
                softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
            }

            wm.addView(root, params)
            sheetView = root
        }
    }

    // ── Asking: one question at a time, and the sheet always says where it is ──

    /** Done / Send: asks HES what was typed, without the screen. HES may also act on it, as in the Core tab. */
    private fun sendTyped(ctx: Context) {
        if (askedAt != 0L) return // some keyboards send Done twice
        val q = promptInputView?.text?.toString()?.trim().orEmpty()
        if (q.isEmpty()) {
            showReply(ctx, "Type something first, or tap ASK SCREEN.", "READY")
            return
        }
        if (!begin(ctx, q, "SENDING")) return
        deliver(ctx, "orbAsk", mapOf("prompt" to q))
    }

    /** False when an earlier question is still being answered. */
    private fun begin(ctx: Context, question: String, phase: String): Boolean {
        if (askedAt != 0L) {
            replyTextView?.text = "Still on your last question. One moment…"
            return false
        }
        asked = question
        askedAt = System.currentTimeMillis()
        askPhase = phase
        promptInputView?.let { v ->
            v.setText("")
            v.clearFocus()
            (ctx.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager)?.hideSoftInputFromWindow(v.windowToken, 0)
        }
        orbView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        replyTextView?.text = "You: $question"
        main.removeCallbacks(ticker)
        main.post(ticker)
        return true
    }

    /** Counts the seconds while HES works, so silence never looks like a dead button. */
    private val ticker = object : Runnable {
        override fun run() {
            if (askedAt == 0L) return
            val sec = (System.currentTimeMillis() - askedAt) / 1000
            statusTextView?.setTextColor(Color.parseColor("#FBBF24"))
            statusTextView?.text = "[ HES // $askPhase${".".repeat((sec % 3).toInt() + 1)} ${sec}s ]"
            if (sec >= 90) {
                fail("No answer after 90 seconds. Open the Core to see if it is still working, or try again.")
                return
            }
            main.postDelayed(this, 500)
        }
    }

    private fun deliver(ctx: Context, method: String, args: Map<String, Any?>) {
        val ch = HesChannel.channel
        if (ch == null) {
            fail("HES is asleep. Tap OPEN CORE once, then ask again.")
            return
        }
        askPhase = "THINKING"
        ch.invokeMethod(method, args, object : MethodChannel.Result {
            override fun success(result: Any?) {}
            override fun error(code: String, message: String?, details: Any?) = fail("HES could not take that: ${message ?: code}")
            override fun notImplemented() = fail("HES is still starting. Tap OPEN CORE once, then ask again.")
        })
    }

    /** Says what went wrong and puts the question back, ready to send again. */
    private fun fail(why: String) {
        val q = asked
        settle()
        statusTextView?.setTextColor(Color.parseColor("#F87171"))
        statusTextView?.text = "[ HES // NOT SENT ]"
        replyTextView?.text = why
        if (promptInputView?.text.isNullOrBlank() && q.isNotEmpty()) {
            promptInputView?.setText(q)
            promptInputView?.setSelection(q.length)
        }
    }

    private fun settle() {
        askedAt = 0L
        asked = ""
        main.removeCallbacks(ticker)
        sheetView?.visibility = View.VISIBLE
        orbView?.visibility = View.VISIBLE
    }

    /** Takes one picture of the screen (hiding the sheet for a moment), reads its words, enforces the Privacy Vault, and asks HES. */
    private fun triggerVisionAsk(ctx: Context, prompt: String) {
        val svc = AgentAccessibilityService.instance
        val fgPkg = svc?.rootInActiveWindow?.packageName?.toString().orEmpty()
        if (isProtectedApp(fgPkg)) {
            showReply(ctx, "[PRIVACY VAULT: SCREEN PROTECTED]\nHES never captures screenshots of banking, wallet, authenticator, or password manager apps.", "PROTECTED")
            return
        }
        if (svc == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            showReply(ctx, "HES cannot see the screen yet. Turn on HES Phone Control: open HES, System, Permissions. You can still type a question and press Send.", "NO SCREEN")
            return
        }
        if (!begin(ctx, prompt, "LOOKING")) return
        val mine = askedAt
        sheetView?.visibility = View.INVISIBLE
        orbView?.visibility = View.INVISIBLE
        val back = Runnable {
            sheetView?.visibility = View.VISIBLE
            orbView?.visibility = View.VISIBLE
        }
        main.postDelayed(back, 2500) // whatever happens to the capture, the sheet comes back
        main.postDelayed({
            runCatching {
                svc.takeScreenshot { b64 ->
                    main.post {
                        main.removeCallbacks(back)
                        back.run()
                        if (askedAt != mine) return@post
                        if (b64.isNullOrEmpty()) {
                            fail("Android did not allow a picture of this screen. Some apps block it. Type your question and press Send instead.")
                            return@post
                        }
                        var savedPath: String? = null
                        runCatching {
                            val dir = File(ctx.cacheDir, "hes_media").apply { mkdirs() }
                            val f = File(dir, "orb_vision_${System.currentTimeMillis()}.jpg")
                            f.writeBytes(android.util.Base64.decode(b64, android.util.Base64.DEFAULT))
                            savedPath = f.absolutePath
                        }
                        HesOcr.ocrBase64(b64) { ocr ->
                            main.post {
                                if (askedAt == mine) {
                                    deliver(ctx, "orbVisionAsk", mapOf("prompt" to prompt, "ocr" to (ocr["text"] as? String).orEmpty().trim(), "path" to savedPath, "pkg" to fgPkg))
                                }
                            }
                        }
                    }
                }
            }.onFailure {
                main.removeCallbacks(back)
                fail("The screen could not be captured: ${it.message ?: "unknown reason"}")
            }
        }, 180)
    }

    private fun toggleLiveWatch(ctx: Context) {
        liveWatchOn = !liveWatchOn
        if (liveWatchOn) {
            showLiveBorder(ctx)
            showReply(ctx, "Live Screen Watch ON. Speak or tap ASK SCREEN anytime.", "LIVE")
        } else {
            hideLiveBorder(ctx)
            showReply(ctx, "Live Screen Watch OFF.", "READY")
        }
        HesChannel.channel?.invokeMethod("orbLiveWatch", mapOf("on" to liveWatchOn))
        if (orbView != null) showInternal(ctx)
    }

    private fun showLiveBorder(ctx: Context) {
        hideLiveBorder(ctx)
        if (!HesWebOverlay.canDraw(ctx)) return
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val d = ctx.resources.displayMetrics.density
            val v = View(ctx).apply {
                background = GradientDrawable().apply {
                    setColor(Color.TRANSPARENT)
                    setStroke((3 * d).toInt(), Color.parseColor("#88A06BF2"))
                }
            }
            val p = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                overlayWindowType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT,
            )
            wm.addView(v, p)
            borderView = v
        }
    }

    private fun hideLiveBorder(ctx: Context) {
        val v = borderView ?: return
        borderView = null
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
    }

    private fun hideSheetInternal(ctx: Context) {
        val v = sheetView ?: return
        sheetView = null
        replyTextView = null
        statusTextView = null
        promptInputView = null
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
    }

    fun hide(ctx: Context) {
        userEnabled = false
        liveWatchOn = false
        main.post {
            hideSheetInternal(ctx)
            hideLiveBorder(ctx)
            hideInternal(ctx)
        }
    }

    private fun hideInternal(ctx: Context) {
        val v = orbView ?: return
        orbView = null
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
    }

    private fun overlayWindowType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

    private fun launchHes(ctx: Context) {
        runCatching {
            val i = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            }
            if (i != null) ctx.startActivity(i)
        }
    }
}
