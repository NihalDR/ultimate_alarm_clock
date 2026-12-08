package com.ccextractor.ultimate_alarm_clock

import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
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

    @Test
    fun targetZoneAmbiguousNewYorkFallBackWallTimeFollowsCalendarOverlapPolicy() {
        val nowMillis = utcMillis(2026, 11, 1, 5, 0) // 01:00 EDT
        val expectedMillis = Calendar.getInstance(TimeZone.getTimeZone("America/New_York")).apply {
            clear()
            set(2026, Calendar.NOVEMBER, 1, 1, 30, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        val interval = AlarmUtils.computeTargetZoneIntervalMillis(
            days = "0000000",
            ringOn = 1,
            isTimezoneEnabled = 1,
            timezoneId = "America/New_York",
            targetAlarmTime = "01:30",
            targetAlarmDate = "2026-11-01",
            nowMillis = nowMillis
        )

        assertNotNull(interval)
        assertEquals(expectedMillis - nowMillis, interval)
    }

    @Test
    fun localDatedOverrideUsesEffectiveDateAndTimeWithoutDoubleOffset() {
        // Mon 23:30 base + 120m -> effective Tue 01:30 (`alarmDate="2026-12-08"`, `alarmTime="01:30"`)
        val utc = TimeZone.getTimeZone("UTC")
        val tuesday0015Utc = utcMillis(2026, 12, 8, 0, 15)
        val tuesday0130Utc = utcMillis(2026, 12, 8, 1, 30)
        val tuesday0200Utc = utcMillis(2026, 12, 8, 2, 0)
        val nextTuesday0130Utc = utcMillis(2026, 12, 15, 1, 30)

        // Before effective Tue 01:30: must schedule Tue 01:30 (NOT Wed 01:30!)
        val overrideInterval = AlarmUtils.computeNextOccurrenceIntervalMillis(
            alarmTime = "01:30",
            days = "0100000", // Mon
            alarmDate = "2026-12-08",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            nowMillis = tuesday0015Utc,
            localTimeZone = utc,
            mainAlarmTime = "23:30",
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertEquals(tuesday0130Utc - tuesday0015Utc, overrideInterval)

        // After Tue 01:30: falls back to Mon 23:30 + 120m = next Tue 01:30
        val nextWeekInterval = AlarmUtils.computeNextOccurrenceIntervalMillis(
            alarmTime = "01:30",
            days = "0100000",
            alarmDate = "2026-12-08",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            nowMillis = tuesday0200Utc,
            localTimeZone = utc,
            mainAlarmTime = "23:30",
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertEquals(nextTuesday0130Utc - tuesday0200Utc, nextWeekInterval)
    }

    @Test
    fun datedTargetZoneOneTimeCrossingMidnightSurvivesAfterMidnightBeforeOffsetFire() {
        // Mon 23:30 UTC one-time alarm with +120m offset -> Tue 01:30 UTC
        val tuesday0015Utc = utcMillis(2026, 12, 8, 0, 15)
        val tuesday0130Utc = utcMillis(2026, 12, 8, 1, 30)
        val tuesday0200Utc = utcMillis(2026, 12, 8, 2, 0)

        val intervalBeforeFire = AlarmUtils.computeTargetZoneIntervalMillis(
            days = "0000000",
            ringOn = 1,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "23:30",
            targetAlarmDate = "2026-12-07",
            nowMillis = tuesday0015Utc,
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertEquals(tuesday0130Utc - tuesday0015Utc, intervalBeforeFire)

        val intervalAfterFire = AlarmUtils.computeTargetZoneIntervalMillis(
            days = "0000000",
            ringOn = 1,
            isTimezoneEnabled = 1,
            timezoneId = "UTC",
            targetAlarmTime = "23:30",
            targetAlarmDate = "2026-12-07",
            nowMillis = tuesday0200Utc,
            offsetMinutes = 120,
            isOffsetBefore = false
        )
        assertNull(intervalAfterFire)
    }

    @Test
    fun weeklyMondayAlarmWithBeforeOffsetRecoversFollowingSundayWhenRecoveredLateSunday() {
        // Monday 00:30 UTC - 120m = Sunday 22:30 UTC.
        // Recovering Sun 2026-12-06 23:00 UTC must find next Sun 2026-12-13 22:30 UTC (from Mon 2026-12-14, i=8).
        val utc = TimeZone.getTimeZone("UTC")
        val sunday2300Utc = utcMillis(2026, 12, 6, 23, 0)
        val nextSunday2230Utc = utcMillis(2026, 12, 13, 22, 30)

        val interval = AlarmUtils.computeNextOccurrenceIntervalMillis(
            alarmTime = "22:30",
            days = "0100000", // Mon
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            nowMillis = sunday2300Utc,
            localTimeZone = utc,
            mainAlarmTime = "00:30",
            offsetMinutes = 120,
            isOffsetBefore = true
        )

        assertEquals(nextSunday2230Utc - sunday2300Utc, interval)
    }

    @Test
    fun legacySharedAlarmWithoutMetadataPreservesDailyFallbackOnSecondRebootPastGraceWindow() {
        val utc = TimeZone.getTimeZone("UTC")
        val reboot1 = utcMillis(2026, 12, 7, 7, 0)
        val reboot1Expected = utcMillis(2026, 12, 7, 8, 0)

        val schedule1 = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = -1L,
            nowMillis = reboot1,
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
        assertFalse(schedule1.shouldClearCache)
        assertTrue(schedule1.shouldPersistTriggerAtMs)
        assertEquals(reboot1Expected, schedule1.scheduledTriggerAtMs)

        // Reboot #2 at 10:00 (2h after saved 08:00 trigger, beyond 1h grace) still without metadata
        val reboot2 = utcMillis(2026, 12, 7, 10, 0)
        val nextMorning = utcMillis(2026, 12, 8, 8, 0)
        val schedule2 = AlarmUtils.computeSharedAlarmBootSchedule(
            triggerAtMs = schedule1.scheduledTriggerAtMs,
            nowMillis = reboot2,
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
        assertFalse(schedule2.shouldClearCache)
        assertTrue(schedule2.shouldPersistTriggerAtMs)
        assertEquals(nextMorning - reboot2, schedule2.intervalToAlarm)
        assertEquals(nextMorning, schedule2.scheduledTriggerAtMs)
    }

    @Test
    fun bootSharedAlarmRetryDelayIsBounded() {
        assertEquals(15_000L, BootReceiver.computeBootRetryDelayMs(0))
        assertEquals(30_000L, BootReceiver.computeBootRetryDelayMs(1))
        assertEquals(45_000L, BootReceiver.computeBootRetryDelayMs(2))
        assertNull(BootReceiver.computeBootRetryDelayMs(3))
        assertNull(BootReceiver.computeBootRetryDelayMs(4))
    }

    @Test
    fun nativeScheduleFirePlanHandlesFutureLateTransitAndStaleRequestsWithoutLeadDelay() {
        val occurrence = utcMillis(2026, 12, 7, 8, 0)

        // Future occurrence arms directly at explicit occurrence
        val futureNow = occurrence - 60_000L
        val futurePlan = AlarmUtils.resolveNativeScheduleFirePlan(
            explicitTriggerAtMs = occurrence,
            intervalToAlarm = 60_000L,
            nowMillis = futureNow
        )
        assertNotNull(futurePlan)
        assertEquals(occurrence, futurePlan!!.scheduledTriggerAtMs)
        assertEquals(occurrence, futurePlan.fireAtMillis)

        // Delivered 5s late (within 5m transit grace): fires immediately, never adds 60s lead time
        val lateNow = occurrence + 5_000L
        val latePlan = AlarmUtils.resolveNativeScheduleFirePlan(
            explicitTriggerAtMs = occurrence,
            intervalToAlarm = 60_000L,
            nowMillis = lateNow
        )
        assertNotNull(latePlan)
        assertEquals(occurrence, latePlan!!.scheduledTriggerAtMs)
        assertEquals(lateNow + 1000L, latePlan.fireAtMillis)

        // Delivered > 5m late: discarded cleanly
        val staleNow = occurrence + 6L * 60_000L
        val stalePlan = AlarmUtils.resolveNativeScheduleFirePlan(
            explicitTriggerAtMs = occurrence,
            intervalToAlarm = 60_000L,
            nowMillis = staleNow
        )
        assertNull(stalePlan)
    }

    @Test
    fun smartControlCombinationRecordsIgnoreOnlyWhenAllRealChecksFail() {
        val realPass = SmartControlCombinationService.ConditionEvaluation(
            shouldRing = true,
            isRealResult = true,
            reason = "real pass"
        )
        val realFail = SmartControlCombinationService.ConditionEvaluation(
            shouldRing = false,
            isRealResult = true,
            reason = "real fail"
        )
        val unavailable = SmartControlCombinationService.ConditionEvaluation(
            shouldRing = true,
            isRealResult = false,
            reason = "unavailable"
        )

        // Timed out -> always fail-safe RING, never record ignore
        val timeoutDecision = SmartControlCombinationService.evaluateCombinationDecision(
            combinationType = 0,
            results = listOf(realFail),
            timedOut = true
        )
        assertEquals(SmartControlCombinationService.CombinationAction.RING, timeoutDecision.action)
        assertFalse(timeoutDecision.recordIgnored)

        // Missing / non-real result -> always fail-safe RING, never record ignore
        val unavailableDecision = SmartControlCombinationService.evaluateCombinationDecision(
            combinationType = 0,
            results = listOf(realFail, unavailable),
            timedOut = false
        )
        assertEquals(SmartControlCombinationService.CombinationAction.RING, unavailableDecision.action)
        assertFalse(unavailableDecision.recordIgnored)

        // All real checks finished and AND fails -> CANCEL and record ignore
        val realCancel = SmartControlCombinationService.evaluateCombinationDecision(
            combinationType = 0,
            results = listOf(realPass, realFail),
            timedOut = false
        )
        assertEquals(SmartControlCombinationService.CombinationAction.CANCEL, realCancel.action)
        assertTrue(realCancel.recordIgnored)

        // Weather evaluation matches WeatherFetcherService rules cleanly
        val weatherMatchCancel = SmartControlCombinationService.evaluateWeatherMatch(
            weatherConditionType = 2, // cancel when match
            weatherTypesRaw = "[2]", // rainy
            currentWeather = "rainy"
        )
        assertTrue(weatherMatchCancel.isRealResult)
        assertFalse(weatherMatchCancel.shouldRing)
    }

    @Test
    fun fcmRescheduleUsesFullRepeatScheduleInsteadOfSameDayDailyTime() {
        // Thursday-only 10:00 UTC shared alarm receiving FCM on Monday 2026-12-07 09:00 UTC
        val utc = TimeZone.getTimeZone("UTC")
        val monday0900Utc = utcMillis(2026, 12, 7, 9, 0)
        val thursday1000Utc = utcMillis(2026, 12, 10, 10, 0)
        val thursday1100Utc = utcMillis(2026, 12, 10, 11, 0)

        val unchangedTimeResult = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "10:00",
            days = "0000100", // Thursday (Sunday-first)
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertNotNull(unchangedTimeResult)
        assertEquals(thursday1000Utc, unchangedTimeResult!!.triggerAtMillis)
        assertFalse(unchangedTimeResult.scheduleTimeChanged)

        // When remote edit changes time to 11:00 on Monday 09:00, repeat mask still targets Thursday 11:00
        val changedTimeResult = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "11:00",
            previousCachedTime = "10:00",
            days = "0000100",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertNotNull(changedTimeResult)
        assertEquals(thursday1100Utc, changedTimeResult!!.triggerAtMillis)
        assertTrue(changedTimeResult.scheduleTimeChanged)
    }
}
