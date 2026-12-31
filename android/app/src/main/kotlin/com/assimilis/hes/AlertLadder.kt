package com.assimilis.hes

import java.util.Calendar
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Timing and escalation for HES popups (unit-tested in AlertLadderTest). No Android calls.
 *
 * Each time a popup is ignored (closed without doing it, timed out, or "doing it wrong", like opening a watched
 * app) its level goes up, to [Spec.maxLevel] at most:
 *   - it comes back sooner: the gap is `every` (or `after` for a one-time popup) × factor^level, never under minGap;
 *   - it looks harder: banner → card → full screen;
 *   - its buttons wait longer before they work (+5 s a level), it vibrates from level 1 and speaks from level 2.
 * Doing it (a "done" button) drops it back to level 0.
 */
object AlertLadder {
    val STYLES = listOf("banner", "card", "full")

    enum class Outcome { DONE, IGNORED, SNOOZE, WRONG }

    data class Spec(
        val every: Int = 0, // minutes between popups; 0 = one time
        val after: Int = 15, // minutes before an ignored one-time popup comes back; 0 = it does not
        val escalate: Boolean = true,
        val factor: Double = 0.5,
        val minGap: Int = 5, // minutes: never closer than this
        val maxLevel: Int = 3,
        val style: String = "card",
        val wait: Int = 0, // seconds before the buttons work
        val days: Set<Int> = emptySet(), // ISO weekdays (Mon = 1); empty = every day
        val from: Int = 0, // minute of the day the window opens
        val to: Int = 0, // minute of the day it closes; from == to = all day
        val doneMode: String = "", // ack | day | end ("" = ack when repeating, end when one time)
        val until: Long = 0, // stop after this time (ms); 0 = never
    )

    data class State(
        val level: Int = 0,
        val ignored: Int = 0, // ignored in total
        val streak: Int = 0, // ignored in a row
        val next: Long = 0, // when it shows next; 0 = not scheduled
        val ended: Boolean = false,
        val pending: Boolean = false, // shown and not done yet: watched apps count as doing it wrong
    )

    fun doneMode(s: Spec): String = when (s.doneMode) {
        "ack", "day", "end" -> s.doneMode
        else -> if (s.every > 0) "ack" else "end"
    }

    /** Minutes until it comes back at [level]. */
    fun gapMin(s: Spec, level: Int): Double {
        val base = (if (s.every > 0) s.every else s.after).toDouble()
        if (!s.escalate || level <= 0) return max(1.0, base)
        return max(max(1.0, s.minGap.toDouble()), base * s.factor.coerceIn(0.1, 1.0).pow(level))
    }

    fun style(s: Spec, level: Int): String {
        val i = STYLES.indexOf(s.style).let { if (it < 0) 1 else it }
        return STYLES[if (s.escalate) min(2, i + level) else i]
    }

    fun wait(s: Spec, level: Int): Int = if (s.escalate) min(120, s.wait + 5 * level) else s.wait

    fun vibrates(level: Int, asked: Boolean): Boolean = asked || level >= 1

    fun speaks(level: Int, asked: Boolean, escalate: Boolean): Boolean = asked || (escalate && level >= 2)

    /** Whether [t] is inside the allowed days and hours. */
    fun allowed(s: Spec, t: Long): Boolean {
        val c = Calendar.getInstance().apply { timeInMillis = t }
        val iso = ((c.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        if (s.days.isNotEmpty() && iso !in s.days) return false
        if (s.from == s.to) return true
        val m = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        return if (s.from < s.to) m in s.from until s.to else m >= s.from || m < s.to
    }

    /** The first allowed time at or after [t] (within 8 days), or 0 when there is none or it is past [Spec.until]. */
    fun fit(s: Spec, t: Long): Long {
        if (s.until in 1 until t) return 0
        if (allowed(s, t)) return t
        val c = Calendar.getInstance().apply {
            timeInMillis = t
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        // Walk to each window opening ahead of t.
        repeat(9) {
            c.set(Calendar.HOUR_OF_DAY, s.from / 60)
            c.set(Calendar.MINUTE, s.from % 60)
            if (c.timeInMillis >= t && allowed(s, c.timeInMillis)) {
                return if (s.until in 1 until c.timeInMillis) 0 else c.timeInMillis
            }
            c.add(Calendar.DAY_OF_MONTH, 1)
        }
        return 0
    }

    /** The start of the next day's window after [now] (for "done for today"). */
    fun nextDay(s: Spec, now: Long): Long {
        val c = Calendar.getInstance().apply {
            timeInMillis = now
            add(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, s.from / 60)
            set(Calendar.MINUTE, s.from % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return fit(s, c.timeInMillis)
    }

    /** The state after the owner answered (or did not). [snoozeMin] is used for SNOOZE. */
    fun after(s: Spec, st: State, o: Outcome, now: Long, snoozeMin: Int = 10): State = when (o) {
        Outcome.DONE -> when (doneMode(s)) {
            "end" -> st.copy(level = 0, streak = 0, next = 0, ended = true, pending = false)
            "day" -> nextDay(s, now).let { st.copy(level = 0, streak = 0, next = it, ended = it == 0L, pending = false) }
            else -> {
                val n = if (s.every > 0) fit(s, now + (gapMin(s, 0) * 60_000).toLong()) else 0L
                st.copy(level = 0, streak = 0, next = n, ended = n == 0L, pending = false)
            }
        }
        Outcome.IGNORED, Outcome.WRONG -> {
            val lv = if (s.escalate) min(s.maxLevel, st.level + 1) else st.level
            val comesBack = s.every > 0 || s.after > 0
            val n = if (comesBack) fit(s, now + (gapMin(s, lv) * 60_000).toLong()) else 0L
            st.copy(level = lv, ignored = st.ignored + 1, streak = st.streak + 1, next = n, ended = n == 0L, pending = n != 0L)
        }
        Outcome.SNOOZE -> {
            val n = fit(s, now + snoozeMin.coerceIn(1, 240) * 60_000L)
            st.copy(next = n, ended = n == 0L, pending = true)
        }
    }
}
