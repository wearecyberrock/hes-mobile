package com.assimilis.hes

/**
 * Foreground time per package from raw usage events, clipped to the HES day.
 * `queryAndAggregateUsageStats` works in whole-day buckets that start at midnight (or earlier on some phones),
 * so it can count yesterday's or 00:00–04:00 time. Summing resume/pause pairs is exact for the window.
 */
object UsageTime {
    const val RESUMED = 1 // UsageEvents.Event.ACTIVITY_RESUMED (MOVE_TO_FOREGROUND before API 29)
    const val PAUSED = 2 // UsageEvents.Event.ACTIVITY_PAUSED (MOVE_TO_BACKGROUND)

    data class Ev(val pkg: String, val cls: String, val type: Int, val at: Long)

    /** Milliseconds in the foreground per package between [start] and [now]. Events must be in time order. */
    fun foregroundMs(events: Iterable<Ev>, start: Long, now: Long): Map<String, Long> {
        val open = HashMap<String, Long>() // "pkg/cls" -> resumed at
        val seen = HashSet<String>()
        val out = HashMap<String, Long>()
        fun add(pkg: String, ms: Long) { if (ms > 0) out[pkg] = (out[pkg] ?: 0) + ms }
        for (e in events) {
            if (e.at > now) break
            val key = "${e.pkg}/${e.cls}"
            when (e.type) {
                RESUMED -> if (key !in open) open[key] = maxOf(e.at, start)
                PAUSED -> {
                    val from = open.remove(key) ?: if (key !in seen) start else null // in front since before the window
                    if (from != null) add(e.pkg, e.at - from)
                }
            }
            seen.add(key)
        }
        for ((key, from) in open) add(key.substringBefore('/'), now - from) // still in front
        return out
    }
}
