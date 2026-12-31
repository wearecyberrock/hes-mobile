package com.assimilis.hes

import com.assimilis.hes.CallRules.Do
import org.junit.Assert.assertEquals
import org.junit.Test

class CallRulesTest {
    private val r = CallRules.Rules(on = true, unknown = "silent", numbers = listOf("876 555 0100"))

    @Test fun nothingIsStoppedUntilItIsOn() = assertEquals(Do.RING, CallRules.decide(CallRules.Rules(false), "", 10, 0))

    @Test fun hiddenAndListedNumbersAreBlocked() {
        assertEquals(Do.BLOCK, CallRules.decide(r, "", 10, 0))
        assertEquals(Do.BLOCK, CallRules.decide(r, "+18765550100", 10, 9))
        assertEquals(Do.SILENT, CallRules.decide(r, "+18765550101", 10, 0))
    }

    @Test fun aContactRingsUnlessTheyBlockedIt() {
        val strict = CallRules.Rules(on = true, unknown = "block", numbers = listOf("8765550100"))
        assertEquals(Do.RING, CallRules.decide(strict, "+18765550101", 10, 0, known = true))
        assertEquals(Do.BLOCK, CallRules.decide(strict, "+18765550100", 10, 0, known = true))
    }

    @Test fun aSecondCallWithinFiveMinutesRings() {
        assertEquals(Do.RING, CallRules.decide(r, "+18765550101", 400_000, 200_000))
        assertEquals(Do.SILENT, CallRules.decide(r, "+18765550101", 900_000, 200_000))
    }

    @Test fun aShortNumberNeverMatchesTheEndOfAnother() = assertEquals(Do.SILENT, CallRules.decide(r, "0100", 10, 0))
}
