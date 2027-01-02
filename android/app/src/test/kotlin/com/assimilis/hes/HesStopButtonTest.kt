package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HesStopButtonTest {
    @Test
    fun knowsWhenATapWouldLandOnIt() {
        assertTrue(HesStopButton.covers(0f, 800f, 180f, 90f, 890f))
        assertFalse(HesStopButton.covers(0f, 800f, 180f, 400f, 890f))
        assertFalse(HesStopButton.covers(0f, 800f, 180f, 90f, 1200f))
    }

    @Test
    fun stepsAsideFarEnough() {
        val height = 2400
        for (y in listOf(0, 800, 1199, 1200, 1900)) {
            val to = HesStopButton.aside(y, height)
            assertTrue("from $y to $to", kotlin.math.abs(to - y) > 240 && to in 0..(height - 240))
        }
        assertEquals(1440, HesStopButton.aside(800, height))
    }
}
