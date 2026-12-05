package com.assimilis.hes

import java.util.Calendar
import java.util.TimeZone

/**
 * Daily signals from the phone's own usage log (UsageStatsManager events, which Android keeps for about a week).
 * One record per calendar date D:
 *  - the night that ends on D: sleep estimate = the longest screen-off stretch that ends between D-1 20:00 and
 *    D 14:00 and covers at least an hour of 00:00–06:00 (screen off is a proxy: it reads "phone down", not a sleep
 *    stage), how often the screen came on 00:00–06:00 (night wakes), and screen-on minutes 00:00–05:00;
 *  - the HES day that starts on D at 04:00: screen-on minutes, pickups (screen turned on), unlocks, first pickup
 *    after waking, last use, minutes per app.
 * Pure (no Android types), so it is unit tested on the JVM.
 */
object PhoneSignals {
    const val SCREEN_ON = 15 // UsageEvents.Event.SCREEN_INTERACTIVE
    const val SCREEN_OFF = 16 // SCREEN_NON_INTERACTIVE
    const val UNLOCKED = 18 // KEYGUARD_HIDDEN
    const val MIN_SLEEP_MS = 2 * 3600_000L // a shorter screen-off stretch is a pause, not a night
    const val MAX_SLEEP_MS = 16 * 3600_000L // longer: the phone was off or left somewhere, not a night's sleep

    data class Day(
        val date: String,
        val screenMin: Int,
        val pickups: Int,
        val unlocks: Int,
        val nightMin: Int,
        val nightWakes: Int,
        val firstPickup: Long?,
        val lastUse: Long?,
        val sleepStart: Long?,
        val sleepEnd: Long?,
        val sleepMin: Int?,
        val apps: Map<String, Int>,
        /** False when the log does not reach back far enough to judge this date (first day of the window). */
        val complete: Boolean,
    ) {
        fun toMap(categories: Map<String, Int>): Map<String, Any?> = mapOf(
            "date" to date, "screenMin" to screenMin, "pickups" to pickups, "unlocks" to unlocks, "nightMin" to nightMin, "nightWakes" to nightWakes,
            "firstPickup" to firstPickup, "lastUse" to lastUse, "sleepStart" to sleepStart, "sleepEnd" to sleepEnd,
            "sleepMin" to sleepMin, "apps" to apps, "categories" to categories, "complete" to complete,
        )
    }

    private fun at(date: Calendar, hour: Int, dayOffset: Int = 0): Long =
        (date.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, dayOffset); set(Calendar.HOUR_OF_DAY, hour) }.timeInMillis

    private fun overlap(a0: Long, a1: Long, b0: Long, b1: Long) = maxOf(0L, minOf(a1, b1) - maxOf(a0, b0))

    /** Screen-on intervals from the event log; a log that starts with the screen off means it was on since [from]. */
    fun screenOn(events: List<UsageTime.Ev>, from: Long, now: Long): List<LongArray> {
        val out = ArrayList<LongArray>()
        var on: Long? = null
        var seenAny = false
        for (e in events) {
            if (e.at > now) break
            when (e.type) {
                SCREEN_ON -> { if (on == null) on = e.at; seenAny = true }
                SCREEN_OFF -> {
                    val start = on ?: if (!seenAny) from else null
                    if (start != null && e.at > start) out.add(longArrayOf(start, e.at))
                    on = null
                    seenAny = true
                }
            }
        }
        on?.let { if (now > it) out.add(longArrayOf(it, now)) }
        return out
    }

    /**
     * The last [days] dates up to today, oldest first. [events] in time order, covering [from]..[now]
     * (screen, keyguard and activity events mixed).
     */
    fun days(events: List<UsageTime.Ev>, from: Long, now: Long, days: Int, zone: TimeZone = TimeZone.getDefault()): List<Day> {
        val on = screenOn(events, from, now)
        val today = Calendar.getInstance(zone).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        val out = ArrayList<Day>()
        for (back in days - 1 downTo 0) {
            val d = (today.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, -back) }
            val date = "%04d-%02d-%02d".format(d.get(Calendar.YEAR), d.get(Calendar.MONTH) + 1, d.get(Calendar.DAY_OF_MONTH))

            // The night that ends on this date: the longest finished screen-off stretch (between two uses) that ends
            // between D-1 20:00 and D 14:00. It may have started before 20:00.
            val nightFrom = at(d, 20, -1)
            val nightTo = at(d, 14)
            var sleepStart: Long? = null
            var sleepEnd: Long? = null
            for (i in 1 until on.size) {
                val a = on[i - 1][1]
                val b = on[i][0]
                if (b <= nightFrom || b > nightTo) continue
                if (overlap(a, b, at(d, 0), at(d, 6)) < 3600_000L) continue // an empty evening is not a night
                val len = b - a
                if (len >= MIN_SLEEP_MS && len <= MAX_SLEEP_MS && len > ((sleepEnd ?: 0L) - (sleepStart ?: 0L))) {
                    sleepStart = a; sleepEnd = b
                }
            }
            val nightWakes = on.count { it[0] >= at(d, 0) && it[0] < minOf(at(d, 6), now) } // screen came on 00:00–06:00
            val nightMin = on.sumOf { overlap(it[0], it[1], at(d, 0), minOf(at(d, 5), now)) } / 60_000

            // The HES day that starts here at 04:00.
            val dayFrom = maxOf(at(d, 4), from)
            val dayTo = minOf(at(d, 4, 1), now)
            val screenMs = if (dayTo > dayFrom) on.sumOf { overlap(it[0], it[1], dayFrom, dayTo) } else 0L
            val inDay = events.filter { it.at in dayFrom until dayTo }
            val pickups = inDay.count { it.type == SCREEN_ON }
            val unlocks = inDay.count { it.type == UNLOCKED }
            val wake = sleepEnd ?: dayFrom
            val firstPickup = on.firstOrNull { it[1] > wake && it[0] < dayTo }?.let { maxOf(it[0], wake) }
            val lastUse = on.lastOrNull { it[0] < dayTo && it[1] > dayFrom }?.let { minOf(it[1], dayTo) }
            val apps = if (dayTo > dayFrom) {
                UsageTime.foregroundMs(events.filter { it.type == UsageTime.RESUMED || it.type == UsageTime.PAUSED }
                    .filter { it.at < dayTo }, dayFrom, dayTo)
                    .mapValues { (it.value / 60_000).toInt() }.filterValues { it > 0 }
            } else emptyMap()

            out.add(Day(
                date = date, screenMin = (screenMs / 60_000).toInt(), pickups = pickups, unlocks = unlocks,
                nightMin = nightMin.toInt(), nightWakes = nightWakes, firstPickup = firstPickup, lastUse = lastUse,
                sleepStart = sleepStart, sleepEnd = sleepEnd,
                sleepMin = if (sleepStart != null) ((sleepEnd!! - sleepStart!!) / 60_000).toInt() else null,
                apps = apps, complete = nightFrom >= from,
            ))
        }
        return out
    }

    /** ApplicationInfo.category → a word. Packages that declare nothing fall back to a short list of well-known apps. */
    fun category(pkg: String, declared: Int): String = when (declared) {
        0 -> "games"; 1 -> "audio"; 2 -> "video"; 3 -> "photos"; 4 -> "social"; 5 -> "news"; 6 -> "maps"; 7 -> "productivity"
        else -> KNOWN.entries.firstOrNull { pkg.startsWith(it.key) }?.value ?: "other"
    }

    private val KNOWN = mapOf(
        "com.zhiliaoapp.musically" to "social", "com.ss.android.ugc" to "social", "com.instagram" to "social",
        "com.facebook" to "social", "com.snapchat" to "social", "com.twitter" to "social", "com.reddit" to "social",
        "com.whatsapp" to "messaging", "org.telegram" to "messaging", "com.discord" to "messaging",
        "com.google.android.apps.messaging" to "messaging", "com.google.android.youtube" to "video",
        "com.netflix" to "video", "tv.twitch" to "video", "com.spotify" to "audio", "com.android.chrome" to "browser",
        "org.mozilla" to "browser", "com.duolingo" to "learning", "com.strava" to "fitness",
    )
}
