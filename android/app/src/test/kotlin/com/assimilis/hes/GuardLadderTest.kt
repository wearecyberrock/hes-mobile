package com.assimilis.hes

import com.assimilis.hes.GuardLadder.Step
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardLadderTest {
    private fun rule(mode: String = "dailyLimit", limit: Int = 20, enabled: Boolean = true) =
        GuardLadder.Rule("com.zhiliaoapp.musically", "TikTok", mode, limit, "23:00", "06:00", enabled)

    private fun ctx(used: Double, done: Set<Step> = emptySet(), minute: Int = 12 * 60, cleared: Boolean = false, penalty: Boolean = false, pass: Boolean = false) =
        GuardLadder.Context(used, done, minute, cleared, penalty, pass)

    @Test fun climbsTheLadderOnceEach() {
        val r = rule()
        assertNull(GuardLadder.decide(r, ctx(9.0)))
        assertEquals(Step.NOTICE, GuardLadder.decide(r, ctx(10.0)))
        assertNull(GuardLadder.decide(r, ctx(12.0, setOf(Step.NOTICE))))
        assertEquals(Step.VOICE, GuardLadder.decide(r, ctx(16.0, setOf(Step.NOTICE))))
        assertEquals(Step.DEBUFF, GuardLadder.decide(r, ctx(20.0, setOf(Step.NOTICE, Step.VOICE))))
        assertNull(GuardLadder.decide(r, ctx(21.0, setOf(Step.NOTICE, Step.VOICE, Step.DEBUFF))))
        assertEquals(Step.CLOSE, GuardLadder.decide(r, ctx(22.0, setOf(Step.NOTICE, Step.VOICE, Step.DEBUFF))))
    }

    @Test fun reopeningAfterACloseIsALockout() {
        assertEquals(Step.LOCKOUT, GuardLadder.decide(rule(), ctx(1.0, setOf(Step.CLOSE))))
    }

    @Test fun jumpingPastSeveralStepsTakesTheHighestOnly() {
        assertEquals(Step.DEBUFF, GuardLadder.decide(rule(), ctx(20.5)))
    }

    @Test fun penaltyZoneHalvesTheLimit() {
        assertEquals(Step.DEBUFF, GuardLadder.decide(rule(), ctx(10.0, setOf(Step.NOTICE, Step.VOICE), penalty = true)))
    }

    @Test fun passAndDisabledRulesDoNothing() {
        assertNull(GuardLadder.decide(rule(), ctx(99.0, pass = true)))
        assertNull(GuardLadder.decide(rule(enabled = false), ctx(99.0)))
    }

    @Test fun hardModes() {
        assertEquals(Step.LOCKOUT, GuardLadder.decide(rule("always"), ctx(0.0)))
        assertEquals(Step.LOCKOUT, GuardLadder.decide(rule("untilQuestsDone"), ctx(0.0)))
        assertNull(GuardLadder.decide(rule("untilQuestsDone"), ctx(0.0, cleared = true)))
        assertEquals(Step.LOCKOUT, GuardLadder.decide(rule("bedtime"), ctx(0.0, minute = 23 * 60 + 30)))
        assertEquals(Step.LOCKOUT, GuardLadder.decide(rule("bedtime"), ctx(0.0, minute = 5 * 60)))
        assertNull(GuardLadder.decide(rule("bedtime"), ctx(0.0, minute = 7 * 60)))
    }

    @Test fun linesMentionTheApp() {
        for (p in listOf("solo", "constellation", "jarvis")) for (s in Step.values()) {
            assertTrue(GuardLadder.line(s, "TikTok", 10.0, 20.0, p, "dailyLimit").second.contains("TikTok"))
        }
    }

    @Test fun essentialsAreNeverGuarded() {
        for (p in listOf("com.google.android.dialer", "com.google.android.apps.messaging", "com.android.settings", "com.sec.android.app.camera", "com.google.android.deskclock")) {
            assertTrue(p, HesGuard.essential(p))
        }
        assertTrue(!HesGuard.essential("com.zhiliaoapp.musically"))
        assertTrue(!HesGuard.essential("com.instagram.android"))
    }
}
