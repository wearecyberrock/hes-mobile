package com.assimilis.hes

/**
 * Pure decision logic for the Focus Shield warning ladder (unit-tested in GuardLadderTest).
 *
 * Daily-limit apps escalate as time is used:
 *   50% → NOTICE (soft [SYSTEM] banner)
 *   80% → VOICE (Jarvis says it out loud)
 *   100% → DEBUFF (full-screen red overlay, 2 minutes of grace)
 *   100% + 2 min → CLOSE (sent home and closed, penalty quest)
 *   reopened after a close the same day → LOCKOUT (closed on sight)
 * "Until quests done", "bedtime" and "always" rules lock out straight away while they apply.
 * In the Penalty Zone every limit is halved. A bought pass suspends the ladder for that app.
 */
object GuardLadder {
    enum class Step { NOTICE, VOICE, DEBUFF, CLOSE, LOCKOUT }

    const val GRACE_MIN = 2.0

    data class Rule(
        val packageName: String,
        val label: String,
        val mode: String, // dailyLimit | untilQuestsDone | bedtime | always
        val dailyLimitMin: Int,
        val bedtimeStart: String,
        val bedtimeEnd: String,
        val enabled: Boolean,
    )

    data class Context(
        val minutesUsed: Double,
        val stepsDone: Set<Step>,
        val minuteOfDay: Int,
        val dailiesCleared: Boolean,
        val penaltyZone: Boolean,
        val passActive: Boolean,
    )

    fun hm(s: String): Int {
        val p = s.split(":")
        return (p.getOrNull(0)?.toIntOrNull() ?: 0) * 60 + (p.getOrNull(1)?.toIntOrNull() ?: 0)
    }

    fun inWindow(minute: Int, start: Int, end: Int): Boolean =
        if (start <= end) minute in start until end else minute >= start || minute < end

    fun effectiveLimit(r: Rule, penaltyZone: Boolean): Double =
        (if (penaltyZone) r.dailyLimitMin / 2.0 else r.dailyLimitMin.toDouble()).coerceAtLeast(1.0)

    /** The step to take now, or null. Each daily-limit step fires once per day. */
    fun decide(r: Rule, c: Context): Step? {
        if (!r.enabled || c.passActive) return null
        val hardLock = when (r.mode) {
            "always" -> true
            "untilQuestsDone" -> !c.dailiesCleared
            "bedtime" -> inWindow(c.minuteOfDay, hm(r.bedtimeStart), hm(r.bedtimeEnd))
            else -> false
        }
        if (hardLock) return Step.LOCKOUT
        if (r.mode != "dailyLimit") return null

        if (Step.CLOSE in c.stepsDone) return Step.LOCKOUT
        val limit = effectiveLimit(r, c.penaltyZone)
        val used = c.minutesUsed
        return when {
            used >= limit + GRACE_MIN -> Step.CLOSE
            used >= limit && Step.DEBUFF !in c.stepsDone -> Step.DEBUFF
            used >= limit * 0.8 && Step.VOICE !in c.stepsDone && Step.DEBUFF !in c.stepsDone -> Step.VOICE
            used >= limit * 0.5 && Step.NOTICE !in c.stepsDone && Step.VOICE !in c.stepsDone && Step.DEBUFF !in c.stepsDone -> Step.NOTICE
            else -> null
        }
    }

    /** What the System says at each step, in the chosen persona. */
    fun line(step: Step, label: String, used: Double, limit: Double, persona: String, mode: String): Pair<String, String> {
        val left = (limit - used).coerceAtLeast(0.0).toInt()
        val u = used.toInt()
        return when (persona) {
            "constellation" -> when (step) {
                Step.NOTICE -> "STAR STREAM" to "[The constellations notice] $u min on $label. $left min of story left."
                Step.VOICE -> "SUB-SCENARIO WARNING" to "The constellations grow restless. $label ends in $left minutes."
                Step.DEBUFF -> "PROBABILITY DEBUFF" to "Limit reached. 2 minutes before the Dokkaebi seal $label."
                Step.CLOSE -> "SCENARIO FAILED" to "$label has been sealed. Clear your penalty to earn it back."
                Step.LOCKOUT -> "DOKKAEBI LOCK" to lockText(label, mode)
            }
            "solo" -> when (step) {
                Step.NOTICE -> "SYSTEM" to "$label: $u minutes used. $left remaining."
                Step.VOICE -> "SYSTEM // WARNING" to "Warning. $label limit in $left minutes."
                Step.DEBUFF -> "SYSTEM // DEBUFF" to "Limit reached. $label closes in 2 minutes."
                Step.CLOSE -> "PENALTY" to "$label closed. Penalty quest issued."
                Step.LOCKOUT -> "ACCESS DENIED" to lockText(label, mode)
            }
            else -> when (step) {
                Step.NOTICE -> "ASSIMILIS // ADVISORY" to "Sir, $u minutes on $label. $left left today."
                Step.VOICE -> "ASSIMILIS // WARNING" to "Sir, $left minutes left on $label. Time to wrap up."
                Step.DEBUFF -> "ASSIMILIS // DEBUFF" to "That's your limit for $label. Closing it in two minutes."
                Step.CLOSE -> "ASSIMILIS // GUARD" to "I've closed $label for you. A penalty quest will win it back."
                Step.LOCKOUT -> "ASSIMILIS // SHIELD" to lockText(label, mode)
            }
        }
    }

    private fun lockText(label: String, mode: String) = when (mode) {
        "untilQuestsDone" -> "$label is locked until today's daily quests are cleared."
        "bedtime" -> "$label is locked for the night. Sleep is a stat."
        "always" -> "$label is sealed by your Pact."
        else -> "$label is sealed for today. Clear the penalty quest or buy a pass."
    }
}
