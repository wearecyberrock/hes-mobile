package com.assimilis.hes

import com.assimilis.hes.AlertLadder.Outcome
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar

class AlertLadderTest {
    private fun at(h: Int, m: Int = 0, day: Int = 14): Long = Calendar.getInstance().apply {
        clear()
        set(2026, Calendar.DECEMBER, day, h, m, 0) // 14 Dec 2026 is a Monday
    }.timeInMillis

    private val min = 60_000L

    @Test fun ignoringBringsItBackSoonerAndHarder() {
        val s = AlertLadder.Spec(every = 120, minGap = 10, maxLevel = 3, style = "banner", wait = 0)
        var st = AlertLadder.State()
        val now = at(12)
        st = AlertLadder.after(s, st, Outcome.IGNORED, now)
        assertEquals(1, st.level)
        assertEquals(now + 60 * min, st.next) // 120 × 0.5
        assertEquals("card", AlertLadder.style(s, st.level))
        st = AlertLadder.after(s, st, Outcome.IGNORED, now)
        assertEquals(now + 30 * min, st.next)
        assertEquals("full", AlertLadder.style(s, st.level))
        st = AlertLadder.after(s, st, Outcome.IGNORED, now)
        st = AlertLadder.after(s, st, Outcome.IGNORED, now)
        assertEquals(3, st.level) // capped
        assertEquals(now + 15 * min, st.next) // 120 × 0.125, above the 10 min floor
        assertEquals(4, st.ignored)
        assertEquals(15, AlertLadder.wait(s, 3))
        assertTrue(AlertLadder.speaks(3, false, true))
        assertFalse(AlertLadder.speaks(1, false, true))
    }

    @Test fun doneResetsTheLevel() {
        val s = AlertLadder.Spec(every = 60)
        val now = at(12)
        val st = AlertLadder.after(s, AlertLadder.State(level = 3, streak = 3, pending = true), Outcome.DONE, now)
        assertEquals(0, st.level)
        assertEquals(0, st.streak)
        assertFalse(st.pending)
        assertEquals(now + 60 * min, st.next)
    }

    @Test fun oneTimePopupsEndWhenDoneAndReturnWhenIgnored() {
        val s = AlertLadder.Spec(every = 0, after = 15, minGap = 5)
        val now = at(12)
        assertTrue(AlertLadder.after(s, AlertLadder.State(), Outcome.DONE, now).ended)
        val ig = AlertLadder.after(s, AlertLadder.State(), Outcome.IGNORED, now)
        assertFalse(ig.ended)
        assertTrue(ig.pending)
        assertEquals(now + (7.5 * min).toLong(), ig.next)
        val gone = AlertLadder.after(s.copy(after = 0), AlertLadder.State(), Outcome.IGNORED, now)
        assertTrue(gone.ended)
    }

    @Test fun doneForTheDayWaitsForTomorrowsWindow() {
        val s = AlertLadder.Spec(every = 60, from = 8 * 60, to = 22 * 60, doneMode = "day")
        val st = AlertLadder.after(s, AlertLadder.State(), Outcome.DONE, at(12))
        assertEquals(at(8, 0, 15), st.next)
    }

    @Test fun timesOutsideTheWindowMoveToItsOpening() {
        val s = AlertLadder.Spec(every = 60, from = 8 * 60, to = 22 * 60)
        assertEquals(at(8, 0, 15), AlertLadder.fit(s, at(23)))
        assertEquals(at(12), AlertLadder.fit(s, at(12)))
        val night = AlertLadder.Spec(from = 22 * 60, to = 6 * 60)
        assertTrue(AlertLadder.allowed(night, at(23)))
        assertTrue(AlertLadder.allowed(night, at(3)))
        assertFalse(AlertLadder.allowed(night, at(12)))
    }

    @Test fun daysAreRespected() {
        val weekend = AlertLadder.Spec(days = setOf(6, 7))
        assertEquals(at(0, 0, 19), AlertLadder.fit(weekend, at(12))) // Monday → Saturday 00:00
    }

    @Test fun untilStopsIt() {
        val s = AlertLadder.Spec(every = 60, until = at(12, 20))
        val st = AlertLadder.after(s, AlertLadder.State(), Outcome.IGNORED, at(12))
        assertTrue(st.ended)
        assertEquals(0L, st.next)
    }

    @Test fun snoozeKeepsTheLevel() {
        val s = AlertLadder.Spec(every = 60)
        val st = AlertLadder.after(s, AlertLadder.State(level = 2), Outcome.SNOOZE, at(12), snoozeMin = 10)
        assertEquals(2, st.level)
        assertEquals(at(12, 10), st.next)
    }

    @Test fun withoutEscalationNothingGrows() {
        val s = AlertLadder.Spec(every = 30, escalate = false, style = "banner", wait = 3)
        val st = AlertLadder.after(s, AlertLadder.State(), Outcome.IGNORED, at(12))
        assertEquals(0, st.level)
        assertEquals(at(12, 30), st.next)
        assertEquals("banner", AlertLadder.style(s, 5))
        assertEquals(3, AlertLadder.wait(s, 5))
    }
}
