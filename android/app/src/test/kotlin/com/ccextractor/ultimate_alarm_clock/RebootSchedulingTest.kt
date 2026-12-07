package com.ccextractor.ultimate_alarm_clock

import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class RebootSchedulingTest {
    private fun utcMillis(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int
    ): Long {
        return Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(year, month - 1, day, hour, minute, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
    }

    @Test
    fun targetZoneDistinguishesRepeatedLocalFallBackHourOnBoot() {
        // Nov 1, 2026 in America/New_York: 05:30 UTC (EDT 01:30) and 06:30 UTC (EST 01:30)
        val nowMillis = utcMillis(2026, 11, 1, 5, 0) // 01:00 EDT
        val earlyInterval = AlarmUtils.computeTargetZoneIntervalMillis(
            days = "0000000",
            ringOn = 1,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "05:30",
            targetAlarmDate = "2026-11-01",
            nowMillis = nowMillis
        )
        val lateInterval = AlarmUtils.computeTargetZoneIntervalMillis(
            days = "0000000",
            ringOn = 1,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "06:30",
            targetAlarmDate = "2026-11-01",
            nowMillis = nowMillis
        )
        assertNotNull(earlyInterval)
        assertNotNull(lateInterval)
        assertEquals(30L * 60_000L, earlyInterval)
        assertEquals(90L * 60_000L, lateInterval)
    }

    @Test
    fun missingSharedTimestampSchedulesCorrectWeekdayInsteadOfNextDailyTime() {
        // Monday Dec 7, 2026 07:00 UTC; Thursday-only alarm at 08:00 UTC
        // Sunday-first days string: Sun=0, Mon=1, Tue=2, Wed=3, Thu=4, Fri=5, Sat=6
        val mondayMillis = utcMillis(2026, 12, 7, 7, 0)
        val thursdayMillis = utcMillis(2026, 12, 10, 8, 0)
        val utc = TimeZone.getTimeZone("UTC")

        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = mondayMillis,
            fallbackAlarmTime = "08:00",
            days = "0000100", // Thursday only
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            localTimeZone = utc
        )

        assertFalse(schedule.shouldClearCache)
        assertTrue(schedule.shouldPersistTriggerAtMs)
        assertEquals(thursdayMillis - mondayMillis, schedule.intervalToAlarm)
        assertEquals(thursdayMillis, schedule.scheduledTriggerAtMs)
    }

    @Test
    fun missingSharedTimestampWithoutMetadataClearsLegacyCacheSafely() {
        val mondayMillis = utcMillis(2026, 12, 7, 7, 0)
        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = mondayMillis,
            fallbackAlarmTime = "08:00",
            days = "0000000",
            alarmDate = null,
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false
        )

        assertTrue(schedule.shouldClearCache)
        assertEquals(-1L, schedule.intervalToAlarm)
    }

    @Test
    fun expiredSharedTimestampWithinGraceWindowPreservesOriginalTriggerForLateRing() {
        val scheduledMillis = utcMillis(2026, 12, 7, 8, 0)
        val rebootMillis = utcMillis(2026, 12, 7, 8, 15) // 15m late (<= 60m grace)

        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = scheduledMillis,
            nowMillis = rebootMillis,
            fallbackAlarmTime = "08:00",
            days = "0000000",
            alarmDate = "2026-12-07",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true
        )

        assertFalse(schedule.shouldClearCache)
        assertEquals(1000L, schedule.intervalToAlarm)
        assertEquals(scheduledMillis, schedule.scheduledTriggerAtMs)
    }

    @Test
    fun expiredRepeatingSharedTimestampAdvancesToNextEnabledWeekday() {
        // Missed Monday 08:00 UTC by 3 hours -> should advance to Thursday 08:00 UTC
        val missedMondayMillis = utcMillis(2026, 12, 7, 8, 0)
        val rebootMillis = utcMillis(2026, 12, 7, 11, 0)
        val nextThursdayMillis = utcMillis(2026, 12, 10, 8, 0)
        val utc = TimeZone.getTimeZone("UTC")

        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = missedMondayMillis,
            nowMillis = rebootMillis,
            fallbackAlarmTime = "08:00",
            days = "0100100", // Mon & Thu (Sunday-first)
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            localTimeZone = utc
        )

        assertFalse(schedule.shouldClearCache)
        assertTrue(schedule.shouldPersistTriggerAtMs)
        assertEquals(nextThursdayMillis - rebootMillis, schedule.intervalToAlarm)
        assertEquals(nextThursdayMillis, schedule.scheduledTriggerAtMs)
    }

    @Test
    fun expiredOneTimeSharedTimestampBeyondGraceWindowClearsCache() {
        val missedMillis = utcMillis(2026, 12, 7, 8, 0)
        val rebootMillis = utcMillis(2026, 12, 7, 11, 0)

        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = missedMillis,
            nowMillis = rebootMillis,
            fallbackAlarmTime = "08:00",
            days = "0000000",
            alarmDate = "2026-12-07",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true
        )

        assertTrue(schedule.shouldClearCache)
        assertEquals(-1L, schedule.intervalToAlarm)
    }

    @Test
    fun databaseHelperVersionMatchesFlutterSqliteVersion7() {
        assertEquals(7, DatabaseHelper.DATABASE_VERSION)
    }
}
