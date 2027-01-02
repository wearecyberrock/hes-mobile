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

    private fun day(month: Int, d: Int, h: Int, m: Int = 0): Long = java.util.Calendar.getInstance().apply {
        clear(); set(2027, month - 1, d, h, m, 0)
    }.timeInMillis

    @Test fun `a daily one keeps its hour however late it is answered`() {
        val s = AlertLadder.Spec(every = 1440, anchor = day(1, 4, 8))
        val st = AlertLadder.State(next = day(1, 4, 8))
        assertEquals(day(1, 5, 8), AlertLadder.after(s, st, AlertLadder.Outcome.DONE, day(1, 4, 10, 30)).next)
        assertEquals(day(1, 4, 8, 25), AlertLadder.after(s, st, AlertLadder.Outcome.SNOOZE, day(1, 4, 8, 15)).next)
    }

    @Test fun `weekdays at seven is seven on Monday too, never midnight`() {
        val s = AlertLadder.Spec(every = 1440, days = setOf(1, 2, 3, 4, 5), anchor = day(1, 4, 7))
        assertEquals(day(1, 11, 7), AlertLadder.after(s, AlertLadder.State(), AlertLadder.Outcome.DONE, day(1, 8, 7, 5)).next) // Friday
        val monday = s.copy(days = setOf(1))
        assertEquals(day(1, 11, 7), AlertLadder.after(monday, AlertLadder.State(), AlertLadder.Outcome.DONE, day(1, 4, 7, 1)).next)
    }

    @Test fun `ignored, it tries again soon and then waits for its next day`() {
        val s = AlertLadder.Spec(every = 1440, after = 15, minGap = 5, anchor = day(1, 4, 8))
        var st = AlertLadder.State(next = day(1, 4, 8))
        var now = day(1, 4, 8)
        st = AlertLadder.after(s, st, AlertLadder.Outcome.IGNORED, now)
        assertEquals(now + 15 * 60_000L, st.next)
        repeat(AlertLadder.TRIES) { now = st.next; st = AlertLadder.after(s, st, AlertLadder.Outcome.IGNORED, now) }
        assertEquals(day(1, 5, 8), st.next)
        assertTrue(!st.ended)
    }

    @Test fun `once a month, also in a short month, and every other day`() {
        val s = AlertLadder.Spec(every = 1440, monthDay = 31, anchor = day(1, 31, 9))
        assertEquals(day(2, 28, 9), AlertLadder.regular(s, day(1, 31, 9, 2)))
        assertEquals(day(3, 31, 9), AlertLadder.regular(s, day(2, 28, 9, 2)))
        val other = AlertLadder.Spec(every = 2880, anchor = day(1, 4, 9))
        assertEquals(day(1, 6, 9), AlertLadder.regular(other, day(1, 4, 9, 30)))
        assertEquals(day(1, 8, 9), AlertLadder.regular(other, day(1, 6, 23)))
    }

    @Test fun `an update puts a drifted time right, and a missed one shows soon`() {
        val s = AlertLadder.Spec(every = 1440, days = setOf(1, 2, 3, 4, 5), anchor = day(1, 4, 7))
        val now = day(1, 9, 12) // Saturday
        assertEquals(day(1, 11, 7), AlertLadder.restored(s, AlertLadder.State(next = day(1, 11, 0)), now))
        assertEquals(day(1, 8, 7, 31), AlertLadder.restored(s, AlertLadder.State(next = day(1, 8, 7)), day(1, 8, 7, 30)))
        assertEquals(day(1, 11, 7), AlertLadder.restored(s, AlertLadder.State(next = day(1, 7, 7)), now))
    }
}
