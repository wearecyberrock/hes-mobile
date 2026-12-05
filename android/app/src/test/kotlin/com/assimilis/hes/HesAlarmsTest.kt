package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.Calendar

class HesAlarmsTest {
    private fun at(y: Int, mo: Int, d: Int, h: Int, mi: Int) = Calendar.getInstance().apply {
        clear(); set(y, mo - 1, d, h, mi, 0)
    }.timeInMillis

    @Test fun oneShotDoesNotRepeat() {
        assertNull(HesAlarms.nextRepeat(at(2026, 12, 7, 6, 30), "", at(2026, 12, 7, 6, 31)))
    }

    @Test fun weekdaysSkipTheWeekend() {
        // Fri 11 Dec 2026 06:30 rang; next weekday alarm is Mon 14 Dec 06:30.
        val next = HesAlarms.nextRepeat(at(2026, 12, 11, 6, 30), "1,2,3,4,5", at(2026, 12, 11, 6, 31))
        assertEquals(at(2026, 12, 14, 6, 30), next)
    }

    @Test fun dailyRepeatsTomorrow() {
        val next = HesAlarms.nextRepeat(at(2026, 12, 5, 7, 0), "1,2,3,4,5,6,7", at(2026, 12, 5, 7, 1))
        assertEquals(at(2026, 12, 6, 7, 0), next)
    }

    @Test fun sundayIsSeven() {
        // Sat 5 Dec 2026; Sunday-only alarm is Sun 6 Dec.
        val next = HesAlarms.nextRepeat(at(2026, 12, 5, 9, 0), "7", at(2026, 12, 5, 9, 1))
        assertEquals(at(2026, 12, 6, 9, 0), next)
    }
}
