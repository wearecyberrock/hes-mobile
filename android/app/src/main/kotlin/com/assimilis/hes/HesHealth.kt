package com.assimilis.hes

import android.app.Activity
import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.RestingHeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.AggregateGroupByPeriodRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.Duration
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.Period
import java.time.ZoneId
import kotlinx.coroutines.runBlocking

/** Reads sleep, workouts, steps and resting heart from Health Connect. Read only, and never synced (HesSnapshot.shareableExt). */
object HesHealth {
    val PERMISSIONS = setOf(
        HealthPermission.getReadPermission(SleepSessionRecord::class),
        HealthPermission.getReadPermission(ExerciseSessionRecord::class),
        HealthPermission.getReadPermission(StepsRecord::class),
        HealthPermission.getReadPermission(RestingHeartRateRecord::class),
    )

    fun available(c: Context) = HealthConnectClient.getSdkStatus(c) == HealthConnectClient.SDK_AVAILABLE

    /** Opens Android's own permission page. Null when it opened, else why not. */
    fun ask(a: Activity): String? {
        if (!available(a)) return "Install or update Health Connect from the Play Store first."
        return runCatching {
            a.startActivity(PermissionController.createRequestPermissionResultContract().createIntent(a, PERMISSIONS))
            null
        }.getOrElse { "Health Connect did not open: ${it.message}" }
    }

    /** Blocking: call it off the main thread. */
    fun read(c: Context, days: Int): Map<String, Any?> {
        if (!available(c)) return mapOf("ok" to false, "why" to "Health Connect is not on this phone.")
        val client = HealthConnectClient.getOrCreate(c)
        return runBlocking {
            val ok = client.permissionController.getGrantedPermissions()
            if (ok.none { it in PERMISSIONS }) return@runBlocking mapOf("ok" to false, "why" to "Allow HES to read Health Connect first (Growth, CONNECT).")
            fun may(p: kotlin.reflect.KClass<out androidx.health.connect.client.records.Record>) = HealthPermission.getReadPermission(p) in ok
            val zone = ZoneId.systemDefault()
            // A HES day runs from 4 in the morning, so the night belongs to the day it starts.
            val from = LocalDateTime.of(java.time.LocalDate.now(zone).minusDays(days.toLong()), LocalTime.of(4, 0))
            val range = TimeRangeFilter.between(from, LocalDateTime.now(zone))
            fun day(t: java.time.Instant) = t.atZone(zone).minusHours(4).toLocalDate().toString()
            val out = sortedMapOf<String, HashMap<String, Any?>>()
            fun of(d: String) = out.getOrPut(d) { hashMapOf("date" to d) }
            val workouts = ArrayList<Map<String, Any?>>()
            if (may(SleepSessionRecord::class)) {
                for (r in client.readRecords(ReadRecordsRequest(SleepSessionRecord::class, range)).records) {
                    // counted on the day they wake up, like the phone's own sleep number
                    val m = of(day(r.endTime))
                    m["sleep"] = ((m["sleep"] as? Long) ?: 0L) + Duration.between(r.startTime, r.endTime).toMinutes()
                }
            }
            if (may(ExerciseSessionRecord::class)) {
                for (r in client.readRecords(ReadRecordsRequest(ExerciseSessionRecord::class, range)).records) {
                    val min = Duration.between(r.startTime, r.endTime).toMinutes()
                    val m = of(day(r.startTime))
                    m["workoutMin"] = ((m["workoutMin"] as? Long) ?: 0L) + min
                    val name = r.title ?: ExerciseSessionRecord.EXERCISE_TYPE_INT_TO_STRING_MAP[r.exerciseType]?.replace('_', ' ') ?: "Workout"
                    workouts.add(mapOf("id" to r.metadata.id, "name" to name.replaceFirstChar { it.uppercase() }, "min" to min, "at" to r.startTime.toEpochMilli()))
                }
            }
            if (may(StepsRecord::class)) {
                for (g in client.aggregateGroupByPeriod(AggregateGroupByPeriodRequest(setOf(StepsRecord.COUNT_TOTAL), range, Period.ofDays(1)))) {
                    g.result[StepsRecord.COUNT_TOTAL]?.let { of(g.startTime.toLocalDate().toString())["steps"] = it }
                }
            }
            if (may(RestingHeartRateRecord::class)) {
                for (r in client.readRecords(ReadRecordsRequest(RestingHeartRateRecord::class, range)).records) of(day(r.time))["heart"] = r.beatsPerMinute
            }
            mapOf("ok" to true, "days" to out.values.toList(), "workouts" to workouts)
        }
    }
}
