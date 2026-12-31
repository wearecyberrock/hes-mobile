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

class TriggerRulesTest {
    private val mom = mapOf("from" to "Mom Family", "message" to "Pick up the Car keys", "app" to "WhatsApp")

    @Test fun wordsOfAMessage() {
        assertEquals(true, TriggerRules.words("mom", "car keys", "whatsapp", mom))
        assertEquals(true, TriggerRules.words("", "", "", emptyMap()))
        assertEquals(false, TriggerRules.words("dad", "", "", mom))
        assertEquals(false, TriggerRules.words("mom", "dinner", "", mom))
        assertEquals(true, TriggerRules.words("", "exam", "", mapOf("event" to "Maths Exam")))
    }

    @Test fun hoursAndDays() {
        assertEquals(true, TriggerRules.time(-1, -1, emptyList(), 600, 3))
        assertEquals(false, TriggerRules.time(480, 1050, emptyList(), 1050, 3))
        assertEquals(true, TriggerRules.time(1320, 360, emptyList(), 30, 3)) // over midnight
        assertEquals(false, TriggerRules.time(-1, -1, listOf(1, 2), 600, 3))
    }

    @Test fun fillsTheWords() {
        assertEquals("Mom Family wrote: Pick up the Car keys", TriggerRules.fill("{from} wrote: {message}", mom))
        assertEquals("Get ready for", TriggerRules.fill("Get ready for {event}", emptyMap()))
        assertEquals("{else}", TriggerRules.fill("{else}", mom))
    }
}
