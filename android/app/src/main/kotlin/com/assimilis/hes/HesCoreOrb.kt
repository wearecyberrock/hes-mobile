package com.assimilis.hes

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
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
 *   with TALK (back and forth by voice), ASK SCREEN, LIVE WATCH, OCR DRAFT, and OPEN CORE.
 * - Long-press -> instant ASK SCREEN capture & reply right over the current app.
 * - Privacy Vault check: refuses screenshots on sensitive/blocked apps (password managers, authenticators, banking).
 */
object HesCoreOrb {
    private val main = Handler(Looper.getMainLooper())
    private var orbView: View? = null
    private var sheetView: View? = null
    private var frame: HesWatchFrame? = null
    private var talkButton: Button? = null
    private var liveButton: Button? = null
    private var ear: SpeechRecognizer? = null
    @Volatile private var talkOn = false
    private var quiet = 0
    private const val KEEP = "core_orb_on"
    private val LISTEN = Any()
    private val enough = setOf("stop", "stop talking", "stop listening", "that's all", "that is all", "goodbye", "bye")
    private var replyTextView: TextView? = null
    private var statusTextView: TextView? = null
    private var promptInputView: EditText? = null
    @Volatile private var userEnabled = false
    @Volatile private var liveWatchOn = false
    private var asked = ""
    private var askedAt = 0L
    private var askPhase = ""

    /** True while a talk is going on, so "Hey HES" keeps its own ear closed. */
    val talking: Boolean get() = talkOn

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
                stopTalk(ctx)
                hideSheetInternal(ctx)
                hideInternal(ctx)
            } else if (orbView == null) {
                showInternal(ctx)
            }
        }
    }

    /** The switch survives an update or a restart: the floating core comes back when HES starts. */
    fun restore(ctx: Context) {
        if (!userEnabled && HesGuard.prefs(ctx).getBoolean(KEEP, false)) show(ctx)
    }

    @SuppressLint("ClickableViewAccessibility")
    fun show(ctx: Context): String? {
        if (!HesWebOverlay.canDraw(ctx)) return "Allow \"Display over other apps\" for HES in Android Settings first."
        userEnabled = true
        HesGuard.prefs(ctx).edit().putBoolean(KEEP, true).apply()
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
            if (bad && !talkOn && q.isNotEmpty() && promptInputView?.text.isNullOrBlank()) promptInputView?.setText(q)
            if (talkOn && status.equals("ANSWERED", true)) say("SPEAKING", "#E879F9")
            refreshFrame(ctx)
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
                setOnTouchListener { _, ev ->
                    if (ev.action == MotionEvent.ACTION_DOWN) {
                        if (talkOn) stopTalk(ctx)
                        sheetFocus(ctx, true)
                    }
                    if (ev.action == MotionEvent.ACTION_UP) {
                        val box = this
                        main.postDelayed({
                            box.requestFocus()
                            (ctx.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager)?.showSoftInput(box, InputMethodManager.SHOW_IMPLICIT)
                        }, 120)
                    }
                    false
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

            val talk = makeBtn("●  TALK", "#7C3AED", "#FFFFFF") { toggleTalk(ctx) }
            talk.layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(42)).apply { topMargin = dp(8) }
            talkButton = talk
            paintTalk()
            root.addView(talk)

            // Action row 1: ASK SCREEN + LIVE WATCH
            row1.addView(makeBtn("ASK SCREEN", "#0284C7", "#FFFFFF") {
                val q = promptInputView?.text?.toString()?.trim().orEmpty()
                triggerVisionAsk(ctx, q.ifEmpty { "What is on my screen right now? Summarize or help me." })
            })
            val liveBtn = makeBtn("LIVE WATCH", "#111827", "#E6EDF3") { toggleLiveWatch(ctx) }
            liveButton = liveBtn
            paintLive()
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
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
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

    /** Done / Send: asks HES what was typed. */
    private fun sendTyped(ctx: Context) {
        if (askedAt != 0L) return // some keyboards send Done twice
        val q = promptInputView?.text?.toString()?.trim().orEmpty()
        if (q.isEmpty()) {
            showReply(ctx, "Type something first, or tap ASK SCREEN.", "READY")
            return
        }
        ask(ctx, q, false)
    }

    /** Asks HES, which may also act on it, as in the Core tab. While LIVE WATCH is on it gets the words on the screen too. */
    private fun ask(ctx: Context, q: String, spoken: Boolean) {
        val svc = AgentAccessibilityService.instance
        if (!begin(ctx, q, "SENDING")) return
        val send = { ocr: String, pkg: String -> deliver(ctx, "orbAsk", mapOf("prompt" to q, "ocr" to ocr, "pkg" to pkg, "spoken" to spoken)) }
        if (!liveWatchOn || svc == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return send("", "")
        main.postDelayed({ // the sheet has let go of the keyboard by now, so this is the app behind it
            val pkg = svc.rootInActiveWindow?.packageName?.toString().orEmpty()
            if (askedAt == 0L) return@postDelayed
            if (pkg.isEmpty() || isProtectedApp(pkg)) send("", "") else look(ctx, svc) { _, ocr, _ -> send(ocr, pkg) }
        }, 120)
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
        sheetFocus(ctx, false)
        orbView?.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        refreshFrame(ctx)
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
        sheetView?.context?.let { stopTalk(it) }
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
        sheetView?.context?.let { refreshFrame(it) }
    }

    /** Takes one picture of the screen, reads its words, enforces the Privacy Vault, and asks HES. */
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
        look(ctx, svc) { path, ocr, why ->
            if (path == null) fail(why) else deliver(ctx, "orbVisionAsk", mapOf("prompt" to prompt, "ocr" to ocr, "path" to path, "pkg" to fgPkg))
        }
    }

    /**
     * One picture of the screen without HES in it: the saved file and its words, or null and why.
     * The sheet always comes back, and nothing is answered for a question that already ended.
     */
    private fun look(ctx: Context, svc: AgentAccessibilityService, seen: (path: String?, ocr: String, why: String) -> Unit) {
        val mine = askedAt
        val hidden = listOfNotNull(sheetView, orbView, frame)
        hidden.forEach { it.visibility = View.INVISIBLE }
        val back = Runnable { hidden.forEach { it.visibility = View.VISIBLE } }
        main.postDelayed(back, 2500)
        main.postDelayed({
            runCatching {
                svc.takeScreenshot { b64 ->
                    main.post {
                        main.removeCallbacks(back)
                        back.run()
                        if (askedAt != mine) return@post
                        if (b64.isNullOrEmpty()) {
                            seen(null, "", "Android did not allow a picture of this screen. Some apps block it. Type your question and press Send instead.")
                            return@post
                        }
                        var saved: String? = null
                        runCatching {
                            val dir = File(ctx.cacheDir, "hes_media").apply { mkdirs() }
                            val f = File(dir, "orb_vision_${System.currentTimeMillis()}.jpg")
                            f.writeBytes(android.util.Base64.decode(b64, android.util.Base64.DEFAULT))
                            saved = f.absolutePath
                        }
                        HesOcr.ocrBase64(b64) { ocr ->
                            main.post { if (askedAt == mine) seen(saved, screenWords(ctx, svc, ocr), "The picture could not be saved.") }
                        }
                    }
                }
            }.onFailure {
                main.removeCallbacks(back)
                back.run()
                if (askedAt == mine) seen(null, "", "The screen could not be captured: ${it.message ?: "unknown reason"}")
            }
        }, 180)
    }

    /**
     * What the app shows: its own words first, then anything only the picture has.
     * The phone's top and bottom bars are left out, or the battery level reads like part of the app.
     */
    private fun screenWords(ctx: Context, svc: AgentAccessibilityService, ocr: Map<String, Any?>): String {
        val app = runCatching { svc.appWords() }.getOrDefault(emptyList())
        val top = barHeight(ctx, "status_bar_height")
        val bottom = ((ocr["height"] as? Int) ?: Int.MAX_VALUE) - barHeight(ctx, "navigation_bar_height")
        val all = app.joinToString("\n")
        val seen = (ocr["blocks"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
            .filter { ((it["bottom"] as? Int) ?: 0) > top && ((it["top"] as? Int) ?: 0) >= top / 2 && ((it["top"] as? Int) ?: 0) < bottom }
            .mapNotNull { it["text"] as? String }
            .filter { it.isNotBlank() && !all.contains(it.trim()) }
        return (app + seen).joinToString("\n").trim()
    }

    @SuppressLint("DiscouragedApi", "InternalInsetResource")
    private fun barHeight(ctx: Context, name: String): Int {
        val id = ctx.resources.getIdentifier(name, "dimen", "android")
        return if (id > 0) ctx.resources.getDimensionPixelSize(id) else 0
    }

    // ── Talking: you speak, HES answers and acts, then it listens again, until you say stop ──

    private fun toggleTalk(ctx: Context) {
        if (talkOn) stopTalk(ctx, "Stopped listening. Tap TALK to go again.") else startTalk(ctx)
    }

    private fun startTalk(ctx: Context, first: String = "") {
        val c = ctx.applicationContext
        if (c.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            showReply(ctx, "HES needs the microphone to hear you. Tap OPEN CORE and press the mic once to allow it.", "NO MIC")
            return
        }
        if (!SpeechRecognizer.isRecognitionAvailable(c)) {
            showReply(ctx, "This phone has no speech recognition. You can type instead.", "NO MIC")
            return
        }
        if (HesChannel.channel == null) {
            showReply(ctx, "HES is asleep. Tap OPEN CORE once, then try again.", "ASLEEP")
            return
        }
        if (sheetView == null) showSheetInternal(ctx)
        talkOn = true
        quiet = 0
        HesWakeWord.setPaused(true) // one ear at a time
        HesChannel.channel?.invokeMethod("orbHush", null)
        paintTalk()
        refreshFrame(ctx)
        if (first.isNotEmpty()) ask(ctx, first, true) else if (askedAt == 0L) listen(ctx)
    }

    private fun stopTalk(ctx: Context, why: String = "") {
        if (!talkOn) return
        talkOn = false
        main.removeCallbacksAndMessages(LISTEN)
        closeEar()
        HesChannel.channel?.invokeMethod("orbHush", null)
        HesWakeWord.setPaused(false)
        paintTalk()
        refreshFrame(ctx)
        if (askedAt == 0L) say("READY", "#A06BF2")
        if (why.isNotEmpty()) replyTextView?.text = why
    }

    /** HES has finished speaking (or the answer was silent): listen for the next thing. */
    fun listenAgain(ctx: Context) {
        main.post { if (talkOn && ear == null && askedAt == 0L) listen(ctx) }
    }

    private fun listen(ctx: Context) {
        closeEar()
        say("LISTENING", "#34D399")
        val sr = runCatching { SpeechRecognizer.createSpeechRecognizer(ctx.applicationContext) }.getOrNull()
        if (sr == null) {
            stopTalk(ctx, "The microphone could not start. Try again.")
            return
        }
        ear = sr
        refreshFrame(ctx)
        sr.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(eventType: Int, params: Bundle?) {}

            override fun onRmsChanged(rmsdB: Float) {
                frame?.level = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f)
            }

            override fun onPartialResults(partialResults: Bundle?) {
                if (ear !== sr) return
                words(partialResults)?.let { replyTextView?.text = "You: $it" }
            }

            override fun onResults(results: Bundle?) {
                if (ear !== sr) return
                closeEar()
                heard(ctx, words(results).orEmpty())
            }

            override fun onError(error: Int) {
                if (ear !== sr) return
                closeEar()
                when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> heard(ctx, "")
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                        stopTalk(ctx, "Android did not let HES use the microphone from here. Turn on HES Phone Control, or tap OPEN CORE and talk there.")
                    SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, SpeechRecognizer.ERROR_SERVER ->
                        stopTalk(ctx, "Speech recognition has no connection right now. You can still type.")
                    else -> if (++quiet >= 3) stopTalk(ctx, "The microphone is busy in another app. Try again in a moment.") else again(ctx, 700)
                }
            }
        })
        runCatching {
            sr.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1800L)
            })
        }.onFailure { stopTalk(ctx, "The microphone could not start: ${it.message ?: "unknown reason"}") }
    }

    private fun words(b: Bundle?): String? =
        b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() }

    private fun heard(ctx: Context, text: String) {
        if (!talkOn) return
        if (text.isEmpty()) {
            if (++quiet >= 3) stopTalk(ctx, "I did not hear anything, so I stopped listening. Tap TALK to go again.") else again(ctx, 300)
            return
        }
        quiet = 0
        if (text.lowercase().trim(' ', '.', '!') in enough) {
            stopTalk(ctx, "Okay. Tap TALK when you need me.")
            return
        }
        ask(ctx, text, true)
    }

    private fun again(ctx: Context, ms: Long) {
        main.postAtTime({ if (talkOn && askedAt == 0L) listen(ctx) }, LISTEN, SystemClock.uptimeMillis() + ms)
    }

    private fun closeEar() {
        val e = ear ?: return
        ear = null
        frame?.level = 0f
        runCatching { e.cancel() }
        runCatching { e.destroy() }
    }

    /** "Hey HES" while it watches: talk right here instead of opening the app. False when the app should open as usual. */
    fun heardWake(ctx: Context, command: String): Boolean {
        if (!liveWatchOn || HesPopupWatch.appVisible) return false
        main.post { if (!talkOn) startTalk(ctx, command) }
        return true
    }

    private fun say(status: String, hex: String) {
        statusTextView?.setTextColor(Color.parseColor(hex))
        statusTextView?.text = "[ HES // $status ]"
    }

    private fun paintTalk() {
        talkButton?.text = if (talkOn) "■  STOP TALKING" else "●  TALK"
        (talkButton?.background as? GradientDrawable)?.setColor(Color.parseColor(if (talkOn) "#B91C1C" else "#7C3AED"))
    }

    private fun paintLive() {
        liveButton?.text = if (liveWatchOn) "LIVE: ON" else "LIVE WATCH"
        (liveButton?.background as? GradientDrawable)?.setColor(Color.parseColor(if (liveWatchOn) "#059669" else "#111827"))
    }

    private fun toggleLiveWatch(ctx: Context) {
        liveWatchOn = !liveWatchOn
        paintLive()
        if (liveWatchOn) {
            refreshFrame(ctx)
            showReply(ctx, "Watching. Say \"Hey HES\", tap TALK or type: HES reads the screen with every question. Banking and password apps stay private.", "LIVE")
        } else {
            refreshFrame(ctx)
            showReply(ctx, "Live Screen Watch OFF.", "READY")
        }
        HesChannel.channel?.invokeMethod("orbLiveWatch", mapOf("on" to liveWatchOn))
        if (orbView != null) showInternal(ctx)
    }

    /** The outline shows while HES watches or talks, and moves the way HES is busy. */
    private fun refreshFrame(ctx: Context) {
        if (!liveWatchOn && !talkOn) {
            val v = frame ?: return
            frame = null
            runCatching { (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v) }
            return
        }
        if (frame == null && HesWebOverlay.canDraw(ctx)) {
            runCatching {
                val v = HesWatchFrame(ctx)
                val p = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.MATCH_PARENT,
                    overlayWindowType(),
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                        WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                        WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                    PixelFormat.TRANSLUCENT,
                ).apply {
                    // Android 12+ blocks taps on the app below when a cover like this is more than 80% solid.
                    alpha = 0.79f
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) fitInsetsTypes = 0 // round the whole screen, bars too
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                    } else {
                        layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                    }
                }
                (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager).addView(v, p)
                frame = v
            }
        }
        frame?.mood = when {
            askedAt != 0L -> HesWatchFrame.Mood.THINKING
            ear != null -> HesWatchFrame.Mood.LISTENING
            talkOn -> HesWatchFrame.Mood.SPEAKING
            else -> HesWatchFrame.Mood.WATCHING
        }
    }

    /** The sheet holds the keyboard only while you type; otherwise HES could not press Send in the app behind it. */
    private fun sheetFocus(ctx: Context, on: Boolean) {
        val v = sheetView ?: return
        val p = v.layoutParams as? WindowManager.LayoutParams ?: return
        val f = if (on) p.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv() else p.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        if (f == p.flags) return
        p.flags = f
        runCatching { (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager).updateViewLayout(v, p) }
    }

    private fun hideSheetInternal(ctx: Context) {
        stopTalk(ctx) // HES never listens with nothing on screen saying so
        val v = sheetView ?: return
        sheetView = null
        replyTextView = null
        statusTextView = null
        promptInputView = null
        talkButton = null
        liveButton = null
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
    }

    fun hide(ctx: Context) {
        userEnabled = false
        HesGuard.prefs(ctx).edit().putBoolean(KEEP, false).apply()
        if (liveWatchOn) HesChannel.channel?.invokeMethod("orbLiveWatch", mapOf("on" to false))
        liveWatchOn = false
        main.post {
            stopTalk(ctx)
            hideSheetInternal(ctx)
            refreshFrame(ctx)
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
