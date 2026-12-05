package com.assimilis.hes

import com.assimilis.hes.UsageTime.Ev
import com.assimilis.hes.UsageTime.PAUSED
import com.assimilis.hes.UsageTime.RESUMED
import org.junit.Assert.assertEquals
import org.junit.Test

class UsageTimeTest {
    private val min = 60_000L
    private val start = 1_000_000_000L

    @Test fun sumsResumePausePairs() {
        val r = UsageTime.foregroundMs(
            listOf(
                Ev("tiktok", "Main", RESUMED, start + 1 * min), Ev("tiktok", "Main", PAUSED, start + 11 * min),
                Ev("tiktok", "Main", RESUMED, start + 20 * min), Ev("tiktok", "Main", PAUSED, start + 25 * min),
            ),
            start, start + 60 * min,
        )
        assertEquals(15 * min, r["tiktok"])
    }

    @Test fun appStillOpenCountsUntilNow() {
        val r = UsageTime.foregroundMs(listOf(Ev("yt", "Watch", RESUMED, start + 50 * min)), start, start + 60 * min)
        assertEquals(10 * min, r["yt"])
    }

    @Test fun openedBeforeTheDayStartsCountsFromFourAm() {
        val r = UsageTime.foregroundMs(listOf(Ev("ig", "Feed", PAUSED, start + 7 * min)), start, start + 60 * min)
        assertEquals(7 * min, r["ig"])
    }

    @Test fun switchingActivitiesInsideOneAppIsNotLost() {
        // B resumes before A pauses; B then runs 20 more minutes.
        val r = UsageTime.foregroundMs(
            listOf(
                Ev("app", "A", RESUMED, start), Ev("app", "B", RESUMED, start + 10 * min),
                Ev("app", "A", PAUSED, start + 10 * min), Ev("app", "B", PAUSED, start + 30 * min),
            ),
            start, start + 60 * min,
        )
        assertEquals(30 * min, r["app"])
    }

    @Test fun strayPauseAfterARealSessionIsIgnored() {
        val r = UsageTime.foregroundMs(
            listOf(Ev("x", "A", RESUMED, start + 5 * min), Ev("x", "A", PAUSED, start + 10 * min), Ev("x", "A", PAUSED, start + 40 * min)),
            start, start + 60 * min,
        )
        assertEquals(5 * min, r["x"])
    }
}
