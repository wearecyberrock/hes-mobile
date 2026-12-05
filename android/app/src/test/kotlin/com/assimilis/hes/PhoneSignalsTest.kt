package com.assimilis.hes

import com.assimilis.hes.PhoneSignals.SCREEN_OFF
import com.assimilis.hes.PhoneSignals.SCREEN_ON
import com.assimilis.hes.PhoneSignals.UNLOCKED
import com.assimilis.hes.UsageTime.Ev
import com.assimilis.hes.UsageTime.PAUSED
import com.assimilis.hes.UsageTime.RESUMED
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class PhoneSignalsTest {
    private val utc = TimeZone.getTimeZone("UTC")

    /** 2026-12-[day] hh:mm UTC */
    private fun t(day: Int, h: Int, m: Int = 0): Long =
        Calendar.getInstance(utc).apply { clear(); set(2026, Calendar.DECEMBER, day, h, m) }.timeInMillis

    private fun on(at: Long) = Ev("android", "", SCREEN_ON, at)
    private fun off(at: Long) = Ev("android", "", SCREEN_OFF, at)

    // Dec 1 evening use, a good night, a normal day, then a late night with a broken sleep.
    private val events = listOf(
        on(t(1, 21)), off(t(1, 23, 30)),
        on(t(2, 7)), Ev("android", "", UNLOCKED, t(2, 7)),
        Ev("com.instagram.android", "Feed", RESUMED, t(2, 7, 1)), Ev("com.instagram.android", "Feed", PAUSED, t(2, 7, 31)),
        off(t(2, 8)),
        on(t(2, 12)), off(t(2, 12, 10)),
        on(t(2, 23)), Ev("com.zhiliaoapp.musically", "Main", RESUMED, t(2, 23, 5)),
        Ev("com.zhiliaoapp.musically", "Main", PAUSED, t(3, 1, 25)), off(t(3, 1, 30)),
        on(t(3, 3)), off(t(3, 3, 15)),
        on(t(3, 6)), off(t(3, 6, 30)),
    ).sortedBy { it.at }

    private val days = PhoneSignals.days(events, from = t(1, 0), now = t(3, 12), days = 3, zone = utc)

    @Test fun oneRecordPerDateOldestFirst() {
        assertEquals(listOf("2026-12-01", "2026-12-02", "2026-12-03"), days.map { it.date })
        assertFalse("the log does not reach the night before Dec 1", days[0].complete)
        assertTrue(days[1].complete)
    }

    @Test fun goodNightIsTheScreenOffStretch() {
        val d = days[1]
        assertEquals(t(1, 23, 30), d.sleepStart)
        assertEquals(t(2, 7), d.sleepEnd)
        assertEquals(450, d.sleepMin)
        assertEquals(0, d.nightMin)
        assertEquals(0, d.nightWakes)
    }

    @Test fun dayTotals() {
        val d = days[1] // Dec 2 04:00 → Dec 3 04:00
        assertEquals(60 + 10 + 150 + 15, d.screenMin)
        assertEquals(4, d.pickups)
        assertEquals(1, d.unlocks)
        assertEquals(t(2, 7), d.firstPickup)
        assertEquals(t(3, 3, 15), d.lastUse)
        assertEquals(30, d.apps["com.instagram.android"])
        assertEquals(140, d.apps["com.zhiliaoapp.musically"])
    }

    @Test fun lateNightAndBrokenSleep() {
        val d = days[2]
        // 12:10 → 23:00 on Dec 2 is longer, but it is an empty afternoon, not a night.
        assertEquals(t(3, 3, 15), d.sleepStart)
        assertEquals(t(3, 6), d.sleepEnd)
        assertEquals(165, d.sleepMin)
        assertEquals(90 + 15, d.nightMin) // 00:00–01:30 and 03:00–03:15
        assertEquals(1, d.nightWakes) // the screen came on at 03:00 (06:00 is morning)
    }

    @Test fun noNightWhenThePhoneWasNeverPutDown() {
        val busy = listOf(on(t(1, 20)), off(t(2, 9))) // on all night
        assertNull(PhoneSignals.days(busy, t(1, 0), t(2, 12), 1, utc)[0].sleepMin)
    }

    @Test fun phoneOffForDaysIsNotSleep() {
        val away = listOf(on(t(1, 0)), off(t(1, 1)), on(t(2, 8)), off(t(2, 9)))
        assertNull(PhoneSignals.days(away, t(1, 0), t(2, 12), 1, utc)[0].sleepMin)
    }

    @Test fun logThatStartsWithScreenOffMeansItWasOn() {
        val iv = PhoneSignals.screenOn(listOf(off(t(1, 0, 20)), on(t(1, 1)), off(t(1, 1, 5))), t(1, 0), t(1, 2))
        assertEquals(listOf(t(1, 0) to t(1, 0, 20), t(1, 1) to t(1, 1, 5)), iv.map { it[0] to it[1] })
    }

    @Test fun categories() {
        assertEquals("social", PhoneSignals.category("com.zhiliaoapp.musically", -1))
        assertEquals("games", PhoneSignals.category("com.some.game", 0))
        assertEquals("other", PhoneSignals.category("com.example.bank", -1))
    }
}
