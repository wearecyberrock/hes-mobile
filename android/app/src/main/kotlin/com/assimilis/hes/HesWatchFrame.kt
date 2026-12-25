package com.assimilis.hes

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.SweepGradient
import android.os.Build
import android.os.SystemClock
import android.view.RoundedCorner
import android.view.View
import kotlin.math.PI
import kotlin.math.sin

/**
 * The outline around the whole screen while HES is watching or talking: violet light running round the edge, with
 * hologram corners. Each mood moves differently, so a glance says what HES is doing. It never takes a touch.
 */
class HesWatchFrame(context: Context) : View(context) {
    enum class Mood(val a: Int, val b: Int, val secondsRound: Float) {
        WATCHING(0xFFA06BF2.toInt(), 0xFF38BDF8.toInt(), 9f),
        LISTENING(0xFF34D399.toInt(), 0xFFA06BF2.toInt(), 4f),
        THINKING(0xFFFBBF24.toInt(), 0xFFA06BF2.toInt(), 1.6f),
        SPEAKING(0xFFE879F9.toInt(), 0xFFA06BF2.toInt(), 3f),
    }

    var mood = Mood.WATCHING
        set(v) {
            if (field == v) return
            field = v
            sweep = null
            invalidate()
        }

    /** How loud you are while HES listens, 0 to 1: the light swells with your voice. */
    var level = 0f

    private val d = resources.displayMetrics.density
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }
    private val scan = Paint()
    private val box = RectF()
    private val turn = Matrix()
    private var sweep: SweepGradient? = null
    private var angle = 0f
    private var swell = 0f
    private var last = SystemClock.uptimeMillis()

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        sweep = null
    }

    private fun corner(): Float {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            rootWindowInsets?.getRoundedCorner(RoundedCorner.POSITION_TOP_LEFT)?.radius?.let { return it.toFloat() }
        }
        return 28 * d
    }

    override fun onDraw(canvas: Canvas) {
        if (width == 0 || height == 0) return
        val now = SystemClock.uptimeMillis()
        val step = ((now - last) / 1000f).coerceAtMost(0.1f)
        last = now
        angle = (angle + 360f * step / mood.secondsRound) % 360f
        swell += (level - swell) * (step * 9f).coerceAtMost(1f)
        val t = (now % 60_000L) / 1000f
        val breath = 0.5f + 0.5f * sin(t * 2 * PI.toFloat() / (if (mood == Mood.SPEAKING) 0.75f else 3f))

        val clear = Color.TRANSPARENT
        val dimA = (mood.a and 0x00FFFFFF) or 0x40000000
        val s = sweep ?: SweepGradient(
            width / 2f, height / 2f,
            intArrayOf(clear, dimA, mood.a, Color.WHITE, clear, dimA, mood.b, clear),
            floatArrayOf(0f, 0.18f, 0.36f, 0.40f, 0.42f, 0.66f, 0.9f, 1f),
        ).also { sweep = it }
        turn.setRotate(angle, width / 2f, height / 2f)
        s.setLocalMatrix(turn)

        // A steady thin line first, then the running light: wide and faint, down to thin and bright.
        val round = corner()
        line.shader = null
        ring(canvas, round, 1.2f * d, mood.a, 70 + (50 * breath).toInt())
        line.shader = s
        val glow = 1f + 0.35f * breath + 1.6f * swell
        ring(canvas, round, 15f * d * glow, Color.WHITE, 34)
        ring(canvas, round, 8f * d * glow, Color.WHITE, 75)
        ring(canvas, round, 2.6f * d, Color.WHITE, 255)

        corners(canvas, round, breath)
        if (mood == Mood.THINKING) scanLine(canvas, t)
        // Quiet watching needs fewer frames than a live talk: easier on the battery.
        postInvalidateDelayed(if (mood == Mood.WATCHING) 50L else 25L)
    }

    private fun ring(canvas: Canvas, round: Float, w: Float, color: Int, alpha: Int) {
        line.strokeWidth = w
        line.color = color
        line.alpha = alpha
        val in_ = 1.3f * d
        box.set(in_, in_, width - in_, height - in_)
        canvas.drawRoundRect(box, round, round, line)
    }

    private fun corners(canvas: Canvas, round: Float, breath: Float) {
        val gap = 9f * d + 2f * d * breath
        val long = 20f * d
        val arc = (round - gap).coerceAtLeast(10f * d)
        mark.strokeWidth = 1.8f * d
        mark.color = mood.a
        mark.alpha = 150 + (100 * breath).toInt()
        for (i in 0 until 4) {
            canvas.save()
            canvas.scale(if (i % 2 == 0) 1f else -1f, if (i < 2) 1f else -1f, width / 2f, height / 2f)
            box.set(gap, gap, gap + 2 * arc, gap + 2 * arc)
            canvas.drawArc(box, 180f, 90f, false, mark)
            canvas.drawLine(gap + arc, gap, gap + arc + long, gap, mark)
            canvas.drawLine(gap, gap + arc, gap, gap + arc + long, mark)
            canvas.restore()
        }
    }

    /** A soft band of light down the screen while HES reads it. */
    private fun scanLine(canvas: Canvas, t: Float) {
        val tall = 90f * d
        val y = (t % 2.2f) / 2.2f * (height + tall) - tall
        scan.shader = LinearGradient(0f, y, 0f, y + tall, Color.TRANSPARENT, (mood.b and 0x00FFFFFF) or 0x38000000, Shader.TileMode.CLAMP)
        canvas.drawRect(0f, y, width.toFloat(), y + tall, scan)
        mark.strokeWidth = 1.2f * d
        mark.color = mood.b
        mark.alpha = 170
        canvas.drawLine(14f * d, y + tall, width - 14f * d, y + tall, mark)
    }
}
