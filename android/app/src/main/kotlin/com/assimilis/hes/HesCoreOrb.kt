package com.assimilis.hes

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import kotlin.math.abs

/**
 * Floating translucent HES "Core Orb" edge button over any Android app.
 * - Drag anywhere along the screen edge
 * - Tap once -> opens HES Core chat
 * - Long-press -> captures & OCRs the current screen offline and opens HES with the extracted screen text!
 */
object HesCoreOrb {
    private val main = Handler(Looper.getMainLooper())
    private var orbView: View? = null

    val isShowing: Boolean get() = orbView != null

    @SuppressLint("ClickableViewAccessibility")
    fun show(ctx: Context): String? {
        if (!HesWebOverlay.canDraw(ctx)) return "Allow \"Display over other apps\" for HES in Android Settings first."
        main.post {
            hideInternal(ctx)
            runCatching {
                val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val density = ctx.resources.displayMetrics.density
                val size = (46 * density).toInt()
                val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                } else {
                    @Suppress("DEPRECATION")
                    WindowManager.LayoutParams.TYPE_PHONE
                }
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
                        setColor(Color.parseColor("#CC070A12"))
                        setStroke((2 * density).toInt(), Color.parseColor("#00E5FF"))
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
                    HesOcr.ocrScreen { res ->
                        val text = (res["text"] as? String).orEmpty().trim()
                        if (text.isNotEmpty()) {
                            HesChannel.pendingShared = mapOf(
                                "path" to null,
                                "text" to "Read & help with my screen:\n$text",
                                "mime" to "text/plain",
                            )
                        }
                        launchHes(ctx)
                        main.post { HesChannel.channel?.invokeMethod("sharedInput", null) }
                    }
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
                            main.postDelayed(longPressRunner, 600)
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
                            if (!moved && !longPressed && elapsed < 550) {
                                launchHes(ctx)
                                HesChannel.channel?.invokeMethod("orbTap", null)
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
        return null
    }

    fun hide(ctx: Context) {
        main.post { hideInternal(ctx) }
    }

    private fun hideInternal(ctx: Context) {
        val v = orbView ?: return
        orbView = null
        runCatching {
            val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeView(v)
        }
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
