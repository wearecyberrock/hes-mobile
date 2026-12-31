package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Test

class PlaceRulesTest {
    private val a = PlaceRules.Spot("a", 18.0, -76.8, 100.0)
    private val b = PlaceRules.Spot("b", 18.0, -76.79, 100.0) // about 1,058 m east
    private val all = listOf(a, b)

    @Test fun distance() = assertEquals(1057.5, PlaceRules.metres(18.0, -76.8, 18.0, -76.79), 2.0)

    @Test fun arrivesOnlyInsideAndOnlyWhenTheSignalIsGoodEnough() {
        assertEquals("a", PlaceRules.inside(all, "", 18.0005, -76.8, 20.0))
        assertEquals("", PlaceRules.inside(all, "", 18.0015, -76.8, 20.0)) // 167 m away
        assertEquals("", PlaceRules.inside(all, "", 18.0, -76.8, 200.0)) // too vague
    }

    @Test fun aJumpySignalDoesNotLeave() {
        assertEquals("a", PlaceRules.inside(all, "a", 18.0013, -76.8, 30.0)) // 145 m, still counted in
        assertEquals("", PlaceRules.inside(all, "a", 18.004, -76.8, 30.0))
        assertEquals("b", PlaceRules.inside(all, "a", 18.0, -76.79, 30.0))
    }
}
