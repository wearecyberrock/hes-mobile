package com.assimilis.hes

import android.view.accessibility.AccessibilityEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BatteryRulesTest {
    @Test
    fun theMicrophoneRestsOnlyInTheDarkWithoutACharger() {
        assertTrue(HesWakeWord.rests(lit = false, charging = false, always = false))
        assertFalse(HesWakeWord.rests(lit = true, charging = false, always = false))
        assertFalse(HesWakeWord.rests(lit = false, charging = true, always = false))
        assertFalse(HesWakeWord.rests(lit = false, charging = false, always = true))
    }

    @Test
    fun wokenOnlyForWhatIsNeeded() {
        assertEquals(AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED, AgentAccessibilityService.eventTypes(recording = false, browser = false))
        assertTrue(AgentAccessibilityService.eventTypes(recording = false, browser = true) and AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED != 0)
        assertEquals(AccessibilityEvent.TYPES_ALL_MASK, AgentAccessibilityService.eventTypes(recording = true, browser = false))
    }
}
