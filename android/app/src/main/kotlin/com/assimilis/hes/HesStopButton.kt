package com.assimilis.hes

import android.annotation.SuppressLint
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.TextView
import kotlin.math.abs

/**
 * The round STOP button that floats over every app while HES works the phone. One tap ends the job; it can be dragged
 * out of the way. It is an accessibility overlay, so the navigator does not see it, and when a tap of the navigator
 * would land on it, it steps aside first.
 */
object HesStopButton {
    private const val SIZE_DP = 60
    private const val QUIET_MS = 6 * 60_000L
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private var view: TextView? = null
    private var at: WindowManager.LayoutParams? = null
    private val gone = Runnable { hide() }

    private fun wm(s: AgentAccessibilityService) = s.getSystemService(android.content.Context.WINDOW_SERVICE) as WindowManager

    fun show() {
        main.post { appear() }
    }

    fun hide() {
        main.post { vanish() }
    }

    private fun appear() {
        val s = AgentAccessibilityService.instance ?: return
        main.removeCallbacks(gone)
        main.postDelayed(gone, QUIET_MS) // never left behind by a job that died
        if (view == null) add(s)
    }

    private fun vanish() {
        main.removeCallbacks(gone)
        val v = view ?: return
        view = null
        at = null
        AgentAccessibilityService.instance?.let { s -> runCatching { wm(s).removeView(v) } }
    }

    private fun stop() {
        hide()
        AgentAccessibilityService.instance?.let { HesLive.show(it, null, "") }
        HesChannel.channel?.let { runCatching { it.invokeMethod("stopTask", null) } }
    }

    @SuppressLint("ClickableViewAccessibility", "SetTextI18n")
    private fun add(s: AgentAccessibilityService) {
        val d = s.resources.displayMetrics
        val size = (SIZE_DP * d.density).toInt()
        val p = WindowManager.LayoutParams(
            size, size, WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (6 * d.density).toInt()
            y = d.heightPixels / 3
        }
        val v = TextView(s).apply {
            text = "■\nSTOP"
            gravity = Gravity.CENTER
            textSize = 11f
            setLineSpacing(0f, 0.9f)
            setTextColor(Color.WHITE)
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            contentDescription = "Stop HES"
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#E6B3202E"))
                setStroke((2 * d.density).toInt(), Color.parseColor("#B79CFF"))
            }
        }
        var downX = 0f; var downY = 0f; var fromX = 0; var fromY = 0; var moved = false
        v.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = e.rawX; downY = e.rawY; fromX = p.x; fromY = p.y; moved = false }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX; val dy = e.rawY - downY
                    if (moved || abs(dx) + abs(dy) > 14 * d.density) {
                        moved = true
                        p.x = (fromX + dx).toInt().coerceIn(0, d.widthPixels - size)
                        p.y = (fromY + dy).toInt().coerceIn(0, d.heightPixels - size)
                        runCatching { wm(s).updateViewLayout(v, p) }
                    }
                }
                MotionEvent.ACTION_UP -> if (!moved) stop()
            }
            true
        }
        runCatching { wm(s).addView(v, p); view = v; at = p }
    }

    /** Milliseconds the navigator has to wait before it touches (x, y): 0, or a moment when the button steps aside. */
    fun makeRoom(x: Float, y: Float): Long {
        val s = AgentAccessibilityService.instance ?: return 0
        val v = view ?: return 0
        val p = at ?: return 0
        val d = s.resources.displayMetrics
        val pad = 8 * d.density
        if (!covers(p.x - pad, p.y - pad, p.width + 2 * pad, x, y)) return 0
        main.post {
            p.y = aside(p.y, d.heightPixels)
            runCatching { wm(s).updateViewLayout(v, p) }
        }
        return 200
    }

    fun covers(left: Float, top: Float, size: Float, x: Float, y: Float) = x >= left && x <= left + size && y >= top && y <= top + size

    /** The other half of the screen. */
    fun aside(y: Int, height: Int) = if (y < height / 2) height * 3 / 5 else height / 4
}
