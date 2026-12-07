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
    fun missingSharedTimestampWithoutMetadataPreservesLegacyDailyFallback() {
        val mondayMillis = utcMillis(2026, 12, 7, 7, 0)
        val utc = TimeZone.getTimeZone("UTC")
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
            hasScheduleMetadata = false,
            localTimeZone = utc
        )

        assertFalse(schedule.shouldClearCache)
        assertTrue(schedule.shouldPersistTriggerAtMs)
        assertEquals(60L * 60_000L, schedule.intervalToAlarm)
        assertEquals(utcMillis(2026, 12, 7, 8, 0), schedule.scheduledTriggerAtMs)
    }

    @Test
    fun missingSharedTimestampWithoutMetadataAndInvalidTimeClearsCacheSafely() {
        val mondayMillis = utcMillis(2026, 12, 7, 7, 0)
        val schedule = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = mondayMillis,
            fallbackAlarmTime = "invalid",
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
        assertFalse(schedule.isRetryableLookupError)
        assertEquals(-1L, schedule.intervalToAlarm)
    }

    @Test
    fun transientMetadataLookupFailureRetainsSharedCacheForRetry() {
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
            hasScheduleMetadata = false,
            isMetadataLookupError = true
        )

        assertFalse(schedule.shouldClearCache)
        assertTrue(schedule.isRetryableLookupError)
        assertEquals(-1L, schedule.intervalToAlarm)
    }

    @Test
    fun expiredDateOnlyAlarmReturnsNullInsteadOfRollingOverToTomorrow() {
        val monday1000Utc = utcMillis(2026, 12, 7, 10, 0)
        val monday0700Utc = utcMillis(2026, 12, 7, 7, 0)
        val monday0800Utc = utcMillis(2026, 12, 7, 8, 0)
        val nextMonday0800Utc = utcMillis(2026, 12, 14, 8, 0)

        // Expired date-only target-zone alarm must NOT roll over into Tuesday 08:00
        assertEquals(
            null,
            AlarmUtils.computeTargetZoneIntervalMillis(
                days = "0000000",
                ringOn = 1,
                isTimezoneEnabled = 1,
                timezoneId = "UTC",
                targetAlarmTime = "08:00",
                targetAlarmDate = "2026-12-07",
                nowMillis = monday1000Utc
            )
        )
        assertEquals(
            null,
            AlarmUtils.computeNextOccurrenceIntervalMillis(
                alarmTime = "08:00",
                days = "0000000",
                alarmDate = "2026-12-07",
                ringOn = 1,
                isTimezoneEnabled = 1,
                timezoneId = "UTC",
                targetAlarmTime = "08:00",
                targetAlarmDate = "2026-12-07",
                nowMillis = monday1000Utc
            )
        )
        // Before 08:00 same day still schedules 08:00
        assertEquals(
            monday0800Utc - monday0700Utc,
            AlarmUtils.computeTargetZoneIntervalMillis(
                days = "0000000",
                ringOn = 1,
                isTimezoneEnabled = 1,
                timezoneId = "UTC",
                targetAlarmTime = "08:00",
                targetAlarmDate = "2026-12-07",
                nowMillis = monday0700Utc
            )
        )
        // Repeating Monday alarm falls back to next Monday
        assertEquals(
            nextMonday0800Utc - monday1000Utc,
            AlarmUtils.computeTargetZoneIntervalMillis(
                days = "0100000", // Mon (Sunday-first)
                ringOn = 1,
                isTimezoneEnabled = 1,
                timezoneId = "UTC",
                targetAlarmTime = "08:00",
                targetAlarmDate = "2026-12-07",
                nowMillis = monday1000Utc
            )
        )
    }

    @Test
    fun repeatingSharedAlarmCrossingMidnightWithMemberOffsetSchedulesShiftedWeekdayOnBoot() {
        // Base repeat: Monday 23:30 UTC, member offset +120m -> Tuesday 01:30 UTC
        val tuesday0015Utc = utcMillis(2026, 12, 8, 0, 15)
        val tuesday0130Utc = utcMillis(2026, 12, 8, 1, 30)
        val monday0100Utc = utcMillis(2026, 12, 7, 1, 0)
        val utc = TimeZone.getTimeZone("UTC")

        // On Tuesday 00:15 UTC (before member's shifted 01:30), must find Monday base +120m = Tue 01:30
        val scheduleAfterMidnight = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = tuesday0015Utc,
            fallbackAlarmTime = "01:30",
            days = "0100000", // Mon only (Sunday-first)
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "23:30",
            targetAlarmDate = "",
            hasScheduleMetadata = true,
            localTimeZone = utc,
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertFalse(scheduleAfterMidnight.shouldClearCache)
        assertEquals(tuesday0130Utc - tuesday0015Utc, scheduleAfterMidnight.intervalToAlarm)
        assertEquals(tuesday0130Utc, scheduleAfterMidnight.scheduledTriggerAtMs)

        // On Monday 01:00 UTC, must NOT fire Monday 01:30; must schedule Tuesday 01:30
        val scheduleMondayMorning = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = monday0100Utc,
            fallbackAlarmTime = "01:30",
            days = "0100000",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "23:30",
            targetAlarmDate = "",
            hasScheduleMetadata = true,
            localTimeZone = utc,
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertEquals(tuesday0130Utc - monday0100Utc, scheduleMondayMorning.intervalToAlarm)
        assertEquals(tuesday0130Utc, scheduleMondayMorning.scheduledTriggerAtMs)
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
