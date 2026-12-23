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
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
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
            statusTextView?.text = "[ HES LIVE VISION // ${status.uppercase()} ]"
            replyTextView?.text = text.ifBlank { "Ready. Tap ASK SCREEN to inspect what is on screen." }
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
                setTextColor(Color.parseColor("#00E5FF"))
                textSize = 20f
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.parseColor("#D9070A12"))
                    setStroke((2 * density).toInt(), Color.parseColor(if (liveWatchOn) "#34D399" else "#00E5FF"))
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
                text = "[ HES LIVE VISION // READY ]"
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
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(96)).apply {
                    topMargin = dp(8)
                }
            }
            val replyTv = TextView(ctx).apply {
                text = "Tap ASK SCREEN to read & answer about the active app without switching away."
                setTextColor(Color.parseColor("#E6EDF3"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            }
            replyTextView = replyTv
            scroll.addView(replyTv)
            root.addView(scroll)

            // Optional short question input
            val input = EditText(ctx).apply {
                hint = "Optional question about this screen…"
                setHintTextColor(Color.parseColor("#64748B"))
                setTextColor(Color.parseColor("#E6EDF3"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setSingleLine(true)
                setPadding(dp(10), dp(8), dp(10), dp(8))
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#111827"))
                    setStroke(dp(1), Color.parseColor("#1F2937"))
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(8)
                }
            }
            promptInputView = input
            root.addView(input)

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
                promptInputView?.setText("")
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

    /** Captures live screen + OCR cleanly (hiding the sheet momentarily), enforces Privacy Vault, and sends to Core. */
    private fun triggerVisionAsk(ctx: Context, prompt: String) {
        val fgPkg = AgentAccessibilityService.instance?.rootInActiveWindow?.packageName?.toString().orEmpty()
        if (isProtectedApp(fgPkg)) {
            showReply(ctx, "[PRIVACY VAULT: SCREEN PROTECTED]\nHES never captures screenshots of banking, wallet, authenticator, or password manager apps.", "PROTECTED")
            return
        }
        statusTextView?.text = "[ HES LIVE VISION // CAPTURING… ]"
        replyTextView?.text = "Capturing active screen…"
        sheetView?.visibility = View.INVISIBLE
        orbView?.visibility = View.INVISIBLE

        main.postDelayed({
            HesOcr.ocrScreen { ocrRes ->
                val ocrText = (ocrRes["text"] as? String).orEmpty().trim()
                val svc = AgentAccessibilityService.instance
                if (svc != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    svc.takeScreenshot { b64 ->
                        var savedPath: String? = null
                        if (!b64.isNullOrEmpty()) {
                            runCatching {
                                val bytes = android.util.Base64.decode(b64, android.util.Base64.DEFAULT)
                                val dir = File(ctx.cacheDir, "hes_media").apply { mkdirs() }
                                val f = File(dir, "orb_vision_${System.currentTimeMillis()}.jpg")
                                f.writeBytes(bytes)
                                savedPath = f.absolutePath
                            }
                        }
                        main.post {
                            sheetView?.visibility = View.VISIBLE
                            orbView?.visibility = View.VISIBLE
                            statusTextView?.text = "[ HES LIVE VISION // THINKING… ]"
                            replyTextView?.text = "Analyzing screen with HES Core…"
                            HesChannel.channel?.invokeMethod(
                                "orbVisionAsk",
                                mapOf(
                                    "prompt" to prompt,
                                    "ocr" to ocrText,
                                    "path" to savedPath,
                                    "pkg" to fgPkg,
                                ),
                            )
                        }
                    }
                } else {
                    main.post {
                        sheetView?.visibility = View.VISIBLE
                        orbView?.visibility = View.VISIBLE
                        statusTextView?.text = "[ HES LIVE VISION // THINKING… ]"
                        replyTextView?.text = "Analyzing screen text with HES Core…"
                        HesChannel.channel?.invokeMethod(
                            "orbVisionAsk",
                            mapOf(
                                "prompt" to prompt,
                                "ocr" to ocrText,
                                "path" to null,
                                "pkg" to fgPkg,
                            ),
                        )
                    }
                }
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
                    setStroke((3 * d).toInt(), Color.parseColor("#8800E5FF"))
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
