package com.ccextractor.ultimate_alarm_clock

import com.ccextractor.ultimate_alarm_clock.AlarmModel
import com.ccextractor.ultimate_alarm_clock.BootReceiver
import com.ccextractor.ultimate_alarm_clock.Current
import com.ccextractor.ultimate_alarm_clock.LocationHelper
import com.ccextractor.ultimate_alarm_clock.SmartControlCombinationService
import com.ccextractor.ultimate_alarm_clock.WeatherFetcherService
import com.ccextractor.ultimate_alarm_clock.WeatherModel
import com.ccextractor.ultimate_alarm_clock.computeLocalAlarmIntervalMillis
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

        val unchangedOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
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
        assertTrue(unchangedOutcome is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val unchangedTimeResult = unchangedOutcome as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertEquals(thursday1000Utc, unchangedTimeResult.triggerAtMillis)
        assertFalse(unchangedTimeResult.scheduleTimeChanged)

        // When remote edit changes time to 11:00 on Monday 09:00, repeat mask still targets Thursday 11:00
        val changedOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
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
        assertTrue(changedOutcome is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val changedTimeResult = changedOutcome as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertEquals(thursday1100Utc, changedTimeResult.triggerAtMillis)
        assertTrue(changedTimeResult.scheduleTimeChanged)
    }

    @Test
    fun fcmRescheduleDistinguishesRetryableLookupFailureFromAbsentMetadata() {
        val utc = TimeZone.getTimeZone("UTC")
        val monday0900Utc = utcMillis(2026, 12, 7, 9, 0)
        val monday1000Utc = utcMillis(2026, 12, 7, 10, 0)

        val lookupFailure = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "10:00",
            days = "0000000",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            isMetadataLookupError = true,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.RetryableLookupFailure, lookupFailure)

        val legacyFallback = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "10:00",
            days = "0000000",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            isMetadataLookupError = false,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertTrue(legacyFallback is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val scheduledFallback = legacyFallback as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertFalse(scheduledFallback.usedFullScheduleMetadata)
        assertEquals(monday1000Utc, scheduledFallback.triggerAtMillis)
    }

    @Test
    fun fcmRescheduleRecoversShiftedBaseTimeOrRequestsFullRefresh() {
        val utc = TimeZone.getTimeZone("UTC")
        val monday0900Utc = utcMillis(2026, 12, 7, 9, 0)
        val tuesday0020Utc = utcMillis(2026, 12, 8, 0, 20)

        // Monday 23:50 base + 30m member offset -> member rings Tuesday 00:20.
        // Remote schedule-only FCM sends shifted newAlarmTime="00:20" without mainAlarmTime.
        val recoveredOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "00:20",
            previousCachedTime = "00:20",
            days = "0100000", // Monday (Sunday-first)
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            offsetMinutes = 30,
            isOffsetBefore = false,
            mainAlarmTime = null,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertTrue(recoveredOutcome is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val recovered = recoveredOutcome as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertEquals(tuesday0020Utc, recovered.triggerAtMillis)
        assertEquals("23:50", recovered.recoveredMainAlarmTime)

        val changedRecoveredOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "00:20",
            previousCachedTime = "08:00",
            days = "0100000", // Monday (Sunday-first)
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            offsetMinutes = 30,
            isOffsetBefore = false,
            mainAlarmTime = null,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertTrue(changedRecoveredOutcome is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val changedRecovered = changedRecoveredOutcome as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertEquals(tuesday0020Utc, changedRecovered.triggerAtMillis)
        assertEquals("23:50", changedRecovered.recoveredMainAlarmTime)
        assertTrue(changedRecovered.scheduleTimeChanged)

        // Target-timezone alarms edited remotely (stale cached targetAlarmTime) or
        // >=1440m multi-day shifts cannot be unambiguously recovered locally.
        val tzUnrecoverable = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "00:20",
            previousCachedTime = "08:00",
            days = "0100000",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 1,
            timezoneId = "America/New_York",
            targetAlarmTime = "23:50",
            targetAlarmDate = "",
            hasScheduleMetadata = true,
            offsetMinutes = 30,
            isOffsetBefore = false,
            mainAlarmTime = null,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh, tzUnrecoverable)

        val multiDayUnrecoverable = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "00:20",
            previousCachedTime = "00:20",
            days = "0100000",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            offsetMinutes = 1440,
            isOffsetBefore = false,
            mainAlarmTime = null,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh, multiDayUnrecoverable)
    }

    @Test
    fun fcmRescheduleDatelessAgainstStaleCachedDateRequestsFullRefreshWhileExplicitPastTriggerConfirmsNone() {
        val utc = TimeZone.getTimeZone("UTC")
        val monday0900Utc = utcMillis(2026, 12, 7, 9, 0)
        val sunday1000Utc = utcMillis(2026, 12, 6, 10, 0)

        val staleCachedDateOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "10:00",
            days = "0000000",
            alarmDate = "2026-12-06",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            payloadAlarmDate = null,
            payloadTriggerAtMs = null,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh, staleCachedDateOutcome)

        val explicitPastTriggerOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "10:00",
            days = "0000000",
            alarmDate = "2026-12-06",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            payloadAlarmDate = null,
            payloadTriggerAtMs = sunday1000Utc,
            nowMillis = monday0900Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.ConfirmedNoOccurrence, explicitPastTriggerOutcome)
    }

    @Test
    fun bootReceiverSnapshotGuardAndArmPlanPreserveTriggerAndGraceWindowIdentity() {
        val baseSnapshot = BootReceiver.Companion.SharedBootSnapshot(
            hasActive = true,
            alarmTime = "10:00",
            alarmId = "shared-1",
            triggerAtMs = 500_000L,
            fcmRescheduled = false,
            syncState = AlarmUtils.SYNC_STATE_CACHE_UPDATED
        )
        assertTrue(
            BootReceiver.isSnapshotUnchanged(
                baseSnapshot,
                baseSnapshot.copy()
            )
        )
        assertFalse(
            BootReceiver.isSnapshotUnchanged(
                baseSnapshot,
                baseSnapshot.copy(alarmTime = "11:00")
            )
        )
        assertFalse(
            BootReceiver.isSnapshotUnchanged(
                baseSnapshot,
                baseSnapshot.copy(triggerAtMs = 600_000L)
            )
        )
        assertFalse(
            BootReceiver.isSnapshotUnchanged(
                baseSnapshot,
                baseSnapshot.copy(fcmRescheduled = true)
            )
        )

        val nowMs = 1_000_000L
        val futureSchedule = com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.SharedBootSchedule(
            intervalToAlarm = 400_000L,
            scheduledTriggerAtMs = 1_500_000L,
            shouldClearCache = false,
            shouldPersistTriggerAtMs = false
        )
        assertEquals(
            Pair(500_000L, 1_500_000L),
            BootReceiver.resolveBootArmPlan(
                futureSchedule,
                nowMs
            )
        )

        val graceTriggerMs = nowMs - 30_000L
        val graceSchedule = com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.SharedBootSchedule(
            intervalToAlarm = 1000L,
            scheduledTriggerAtMs = graceTriggerMs,
            shouldClearCache = false,
            shouldPersistTriggerAtMs = false
        )
        assertEquals(
            Pair(1000L, nowMs + 1000L),
            BootReceiver.resolveBootArmPlan(
                graceSchedule,
                nowMs
            )
        )
    }

    @Test
    fun nativeSharedResyncAndClearCacheGuardRespectFcmAuthorityAndTriggerId() {
        val prefs = InMemorySharedPreferences()
        prefs.edit()
            .putBoolean("flutter.has_active_shared_alarm", true)
            .putString("flutter.shared_alarm_id", "shared-1")
            .putString("flutter.shared_alarm_time", "10:00")
            .putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, 2000L)
            .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
            .putString(
                AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                AlarmUtils.SYNC_STATE_FCM_ARMED
            )
            .apply()

        val missingTimerEval = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 2000L,
            hasNativeTimer = false
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.MISSING_NATIVE_TIMER,
            missingTimerEval.status
        )
        assertTrue(missingTimerEval.needsResync)

        val newerNativeEval = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 1000L,
            hasNativeTimer = true,
            inMemoryAlarmId = "shared-1",
            inMemoryAlarmType = "shared",
            inMemoryTriggerAtMs = 2000L
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            newerNativeEval.status
        )
        assertFalse(newerNativeEval.needsResync)
        assertTrue(newerNativeEval.hasNewerNativeSchedule)
        assertFalse(newerNativeEval.shouldAllowFlutterArm)

        val matchingArmedNeedsResync = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 2000L,
            hasNativeTimer = true,
            inMemoryAlarmId = "shared-1",
            inMemoryAlarmType = "shared",
            inMemoryTriggerAtMs = 2000L
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEEDS_FULL_RESYNC,
            matchingArmedNeedsResync.status
        )
        assertTrue(matchingArmedNeedsResync.needsResync)

        prefs.edit()
            .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, false)
            .putString(
                AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                AlarmUtils.SYNC_STATE_NONE
            )
            .apply()
        val inSyncEval = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 2000L,
            hasNativeTimer = true,
            inMemoryAlarmId = "shared-1",
            inMemoryAlarmType = "shared",
            inMemoryTriggerAtMs = 2000L
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.IN_SYNC,
            inSyncEval.status
        )
        assertFalse(inSyncEval.needsResync)

        prefs.edit()
            .putString(
                AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
            )
            .apply()
        val refreshEval = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 2000L,
            hasNativeTimer = true,
            inMemoryAlarmId = "shared-1",
            inMemoryAlarmType = "shared",
            inMemoryTriggerAtMs = 2000L
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEEDS_FULL_RESYNC,
            refreshEval.status
        )
        assertTrue(refreshEval.needsResync)

        // Clearing with mismatched expectedTriggerAtMs must NOT clobber newer cache.
        val rejectedClear = AlarmUtils.clearSharedAlarmCacheKeysFromPrefs(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 1000L
        )
        assertFalse(rejectedClear)
        assertTrue(prefs.getBoolean("flutter.has_active_shared_alarm", false))

        val acceptedClear = AlarmUtils.clearSharedAlarmCacheKeysFromPrefs(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-1",
            expectedTriggerAtMs = 2000L
        )
        assertTrue(acceptedClear)
        assertFalse(prefs.getBoolean("flutter.has_active_shared_alarm", true))
    }

    @Test
    fun smartControlWeatherOrderIndependentAndStaleLocationTreatedAsIndeterminate() {
        // Order-independent all-weather CSV ("[4, 2, 0, 3, 1]" == all 5 types)
        val allWeatherReordered = SmartControlCombinationService.evaluateWeatherMatch(
            weatherConditionType = 2,
            weatherTypesRaw = "[4, 2, 0, 3, 1]",
            currentWeather = "sunny"
        )
        assertTrue(allWeatherReordered.isRealResult)
        assertTrue(allWeatherReordered.shouldRing)

        val subsetNotMatching = SmartControlCombinationService.evaluateWeatherMatch(
            weatherConditionType = 1,
            weatherTypesRaw = "[4, 2]",
            currentWeather = "sunny"
        )
        assertTrue(subsetNotMatching.isRealResult)
        assertFalse(subsetNotMatching.shouldRing)

        val nowMs = 10_000_000L
        val missingLoc = SmartControlCombinationService.evaluateLocationFix(
            locationConditionType = 1,
            currentFix = null,
            targetLat = 37.7749,
            targetLng = -122.4194,
            nowMillis = nowMs
        )
        assertFalse(missingLoc.isRealResult)

        val untimestampedLoc = SmartControlCombinationService.evaluateLocationFix(
            locationConditionType = 1,
            currentFix = LocationHelper.LocationFix(
                latitude = 37.7749,
                longitude = -122.4194,
                timeMs = 0L
            ),
            targetLat = 37.7749,
            targetLng = -122.4194,
            nowMillis = nowMs
        )
        assertFalse(untimestampedLoc.isRealResult)

        val staleLoc = SmartControlCombinationService.evaluateLocationFix(
            locationConditionType = 1,
            currentFix = LocationHelper.LocationFix(
                latitude = 37.7749,
                longitude = -122.4194,
                timeMs = nowMs - LocationHelper.MAX_LOCATION_AGE_MS - 1L
            ),
            targetLat = 37.7749,
            targetLng = -122.4194,
            nowMillis = nowMs
        )
        assertFalse(staleLoc.isRealResult)

        val decision = SmartControlCombinationService.evaluateCombinationDecision(
            combinationType = 0,
            results = listOf(staleLoc),
            timedOut = false
        )
        assertFalse(decision.recordIgnored)
        assertEquals(
            SmartControlCombinationService.CombinationAction.RING,
            decision.action
        )
    }

    private class InMemorySharedPreferences : android.content.SharedPreferences {
        private val data = mutableMapOf<String, Any?>()

        override fun getAll(): MutableMap<String, *> = data.toMutableMap()
        override fun getString(key: String?, defValue: String?): String? =
            (data[key] as? String) ?: defValue
        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? =
            (data[key] as? Set<String>)?.toMutableSet() ?: defValues
        override fun getInt(key: String?, defValue: Int): Int =
            (data[key] as? Int) ?: defValue
        override fun getLong(key: String?, defValue: Long): Long =
            (data[key] as? Long) ?: defValue
        override fun getFloat(key: String?, defValue: Float): Float =
            (data[key] as? Float) ?: defValue
        override fun getBoolean(key: String?, defValue: Boolean): Boolean =
            (data[key] as? Boolean) ?: defValue
        override fun contains(key: String?): Boolean = data.containsKey(key)
        override fun edit(): android.content.SharedPreferences.Editor = EditorImpl()
        override fun registerOnSharedPreferenceChangeListener(
            listener: android.content.SharedPreferences.OnSharedPreferenceChangeListener?
        ) {}
        override fun unregisterOnSharedPreferenceChangeListener(
            listener: android.content.SharedPreferences.OnSharedPreferenceChangeListener?
        ) {}

        private inner class EditorImpl : android.content.SharedPreferences.Editor {
            private val pending = mutableMapOf<String, Any?>()
            private var clearAll = false

            override fun putString(key: String?, value: String?): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }
            override fun putStringSet(key: String?, values: MutableSet<String>?): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = values?.toSet()
            }
            override fun putInt(key: String?, value: Int): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }
            override fun putLong(key: String?, value: Long): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }
            override fun putFloat(key: String?, value: Float): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }
            override fun putBoolean(key: String?, value: Boolean): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = value
            }
            override fun remove(key: String?): android.content.SharedPreferences.Editor = apply {
                if (key != null) pending[key] = null
            }
            override fun clear(): android.content.SharedPreferences.Editor = apply {
                clearAll = true
            }
            override fun commit(): Boolean {
                apply()
                return true
            }
                override fun apply() {
                if (clearAll) data.clear()
                for ((k, v) in pending) {
                    if (v == null) data.remove(k) else data[k] = v
                }
            }
        }
    }

    @Test
    fun authoritativeFcmPayloadResolvesTimezoneOffsetAndDatedOverrideDirectly() {
        val utc = TimeZone.getTimeZone("UTC")
        val nowMon0800Utc = utcMillis(2026, 12, 7, 8, 0)

        // Monday-first owner [Fri=true] -> Sunday-first "0000010" (Fri index 5), target NY 09:00 + 30m after-offset = 09:30 EST
        val tzOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "09:30",
            previousCachedTime = "08:00",
            days = "",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            nowMillis = nowMon0800Utc,
            localTimeZone = utc,
            hasAuthoritativeSchedule = true,
            payloadDays = "0000010",
            payloadAlarmDate = "",
            payloadRingOn = 0,
            payloadIsTimezoneEnabled = 1,
            payloadTimezoneId = "America/New_York",
            payloadTargetAlarmTime = "09:00",
            payloadTargetAlarmDate = null,
            payloadMainAlarmTime = "14:00",
            payloadOffsetMinutes = 30,
            payloadIsOffsetBefore = false
        )
        assertTrue(tzOutcome is AlarmUtils.FcmRescheduleOutcome.Scheduled)
        val scheduled = tzOutcome as AlarmUtils.FcmRescheduleOutcome.Scheduled
        // Dec 11, 2026 09:30 EST (UTC-5) = Dec 11, 2026 14:30 UTC
        assertEquals(utcMillis(2026, 12, 11, 14, 30), scheduled.triggerAtMillis)
        assertEquals("0000010", scheduled.appliedMetadata?.days)
        assertEquals(30, scheduled.appliedMetadata?.offsetMinutes)

        // Authoritative one-time dated override shifted past midnight via member offset
        val datedOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "00:15",
            previousCachedTime = "23:45",
            days = "",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            nowMillis = nowMon0800Utc,
            localTimeZone = utc,
            hasAuthoritativeSchedule = true,
            payloadDays = "0000000",
            payloadAlarmDate = "2026-12-10",
            payloadRingOn = 1,
            payloadIsTimezoneEnabled = 0,
            payloadTimezoneId = "",
            payloadTargetAlarmTime = null,
            payloadTargetAlarmDate = null,
            payloadMainAlarmTime = "23:45",
            payloadOffsetMinutes = 30,
            payloadIsOffsetBefore = false
        ) as AlarmUtils.FcmRescheduleOutcome.Scheduled
        assertEquals(utcMillis(2026, 12, 11, 0, 15), datedOutcome.triggerAtMillis)
        assertEquals("2026-12-11", datedOutcome.appliedMetadata?.alarmDate)

        // Authoritative one-time already in past confirms no occurrence
        val pastOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "07:00",
            previousCachedTime = "08:00",
            days = "",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            nowMillis = nowMon0800Utc,
            localTimeZone = utc,
            hasAuthoritativeSchedule = true,
            payloadDays = "0000000",
            payloadAlarmDate = "2026-12-07",
            payloadRingOn = 1,
            payloadIsTimezoneEnabled = 0,
            payloadTimezoneId = "",
            payloadTargetAlarmTime = null,
            payloadTargetAlarmDate = null,
            payloadMainAlarmTime = "07:00",
            payloadOffsetMinutes = 0,
            payloadIsOffsetBefore = true
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.ConfirmedNoOccurrence, pastOutcome)

        // Authoritative timezone alarm with invalid timezone requests full refresh instead of local fallback
        val invalidTzOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "09:00",
            previousCachedTime = "08:00",
            days = "",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = false,
            nowMillis = nowMon0800Utc,
            localTimeZone = utc,
            hasAuthoritativeSchedule = true,
            payloadDays = "1111111",
            payloadAlarmDate = "",
            payloadRingOn = 0,
            payloadIsTimezoneEnabled = 1,
            payloadTimezoneId = "Invalid/NoSuchZone",
            payloadTargetAlarmTime = "09:00",
            payloadTargetAlarmDate = null,
            payloadMainAlarmTime = "09:00",
            payloadOffsetMinutes = 0,
            payloadIsOffsetBefore = true
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh, invalidTzOutcome)
    }

    @Test
    fun legacyTimeOnlyPushWithCachedDateOverrideRequiresFullRefreshEvenForRepeatingAlarm() {
        val utc = TimeZone.getTimeZone("UTC")
        val nowMon0800Utc = utcMillis(2026, 12, 7, 8, 0)
        val outcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = "10:00",
            previousCachedTime = "09:00",
            days = "1111111",
            alarmDate = "2026-12-10",
            ringOn = 1,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            hasScheduleMetadata = true,
            payloadAlarmDate = null,
            payloadTriggerAtMs = null,
            nowMillis = nowMon0800Utc,
            localTimeZone = utc
        )
        assertEquals(AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh, outcome)
    }

    @Test
    fun executeAlarmRegistrationReturnsTrueEvenIfSuccessDiagnosticsThrow() {
        val ok = AlarmUtils.executeAlarmRegistration(
            register = { },
            onRegisteredDiagnostic = { throw RuntimeException("SQLite log table locked") },
            onFailureDiagnostic = { }
        )
        assertTrue(ok)

        val fail = AlarmUtils.executeAlarmRegistration(
            register = { throw SecurityException("Exact alarm denied") },
            onRegisteredDiagnostic = { },
            onFailureDiagnostic = { throw RuntimeException("SQLite log write also failed") }
        )
        assertFalse(fail)
    }

    @Test
    fun evaluateCacheUpdateAuthorizationAndServerTimestampProtectFcmAuthority() {
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 600_000L
            )
        )
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.ALLOW_METADATA_ENRICH_KEEP_FCM,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 500_000L
            )
        )
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.ALLOW_UPDATE,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = false,
                incomingId = "shared-b",
                incomingTriggerAtMs = 700_000L
            )
        )

        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 600_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                fcmArmGeneration = 2L,
                authoritativeFetchFcmArmGen = 1L
            )
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEEDS_FULL_RESYNC,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 600_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                fcmArmGeneration = 2L,
                authoritativeFetchFcmArmGen = 2L
            )
        )
    }

    @Test
    fun locationHelperSelectBetterFreshFixRanksByElapsedNanosOverWallClockJump() {
        val olderWallHigher = LocationHelper.LocationFix(
            latitude = 10.0,
            longitude = 20.0,
            timeMs = 1_000_900_000L,
            elapsedRealtimeNanos = 100_000_000_000L,
            accuracyMeters = 5f
        )
        val newerWallLower = LocationHelper.LocationFix(
            latitude = 11.0,
            longitude = 21.0,
            timeMs = 1_000_100_000L,
            elapsedRealtimeNanos = 500_000_000_000L,
            accuracyMeters = 15f
        )
        val chosen = LocationHelper.selectBetterFreshFix(olderWallHigher, newerWallLower)
        assertEquals(11.0, chosen.latitude, 0.0001)

        val sameElapsedBetterAcc = newerWallLower.copy(latitude = 12.0, accuracyMeters = 4f)
        val tieBroken = LocationHelper.selectBetterFreshFix(chosen, sameElapsedBetterAcc)
        assertEquals(12.0, tieBroken.latitude, 0.0001)

        val legacyOld = LocationHelper.LocationFix(
            latitude = 1.0,
            longitude = 2.0,
            timeMs = 1_000_000L,
            elapsedRealtimeNanos = 0L,
            accuracyMeters = 5f
        )
        val legacyNew = LocationHelper.LocationFix(
            latitude = 3.0,
            longitude = 4.0,
            timeMs = 2_000_000L,
            elapsedRealtimeNanos = 0L,
            accuracyMeters = 20f
        )
        assertEquals(3.0, LocationHelper.selectBetterFreshFix(legacyOld, legacyNew).latitude, 0.0001)
    }

    @Test
    fun smartControlWeatherClassifierAndMatcherShareExpectedThresholds() {
        assertEquals("stormy", SmartControlCombinationService.classifyWeather(1.2, 50, 45.0))
        assertEquals("rainy", SmartControlCombinationService.classifyWeather(0.5, 90, 10.0))
        assertEquals("cloudy", SmartControlCombinationService.classifyWeather(0.0, 65, 10.0))
        assertEquals("windy", SmartControlCombinationService.classifyWeather(0.0, 20, 25.0))
        assertEquals("sunny", SmartControlCombinationService.classifyWeather(0.0, 10, 5.0))

        // CANCEL_WHEN_MATCH (2) with all 5 types selected allows alarm to ring
        val allTypes = SmartControlCombinationService.evaluateWeatherMatch(
            weatherConditionType = 2,
            weatherTypesRaw = "[0,1,2,3,4]",
            currentWeather = "rainy"
        )
        assertTrue(allTypes.shouldRing)

        // CANCEL_WHEN_MATCH (2) with specific rainy match cancels alarm
        val cancelRainy = SmartControlCombinationService.evaluateWeatherMatch(
            weatherConditionType = 2,
            weatherTypesRaw = "[2]",
            currentWeather = "rainy"
        )
        assertFalse(cancelRainy.shouldRing)
    }

    @Test
    fun executeAlarmRegistrationIsolatesPostRegistrationActionFromDiagnosticsFailure() {
        var actionCalled = false
        var diagnosticCalled = false
        assertTrue(
            AlarmUtils.executeAlarmRegistration(
                register = { },
                onRegisteredAction = { actionCalled = true },
                onRegisteredDiagnostic = {
                    diagnosticCalled = true
                    throw RuntimeException("SQLite log error")
                }
            )
        )
        assertTrue(actionCalled)
        assertTrue(diagnosticCalled)

        var diagnosticAfterActionFailure = false
        assertTrue(
            AlarmUtils.executeAlarmRegistration(
                register = { },
                onRegisteredAction = { throw IllegalStateException("activity monitor failed") },
                onRegisteredDiagnostic = { diagnosticAfterActionFailure = true }
            )
        )
        assertTrue(diagnosticAfterActionFailure)
    }

    @Test
    fun sameTriggerScheduleVersionAndGenerationProtectFcmRevisionAcrossMetadataChanges() {
        val monThuKey = AlarmUtils.canonicalScheduleMetadataKey(
            days = "0100100",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            mainAlarmTime = "08:00",
            offsetMinutes = 0,
            isOffsetBefore = true
        )
        val thuOnlyKey = AlarmUtils.canonicalScheduleMetadataKey(
            days = "0000100",
            alarmDate = "",
            ringOn = 0,
            isTimezoneEnabled = 0,
            timezoneId = "",
            targetAlarmTime = null,
            targetAlarmDate = null,
            mainAlarmTime = "08:00",
            offsetMinutes = 0,
            isOffsetBefore = true
        )

        // Same triggerAtMs (both next Mon/Thu and Thu-only could fall on Thu 08:00),
        // stale scheduleVersion or differing weekday mask must be blocked.
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 500_000L,
                previousScheduleVersion = 2L,
                incomingScheduleVersion = 1L,
                previousHasScheduleMetadata = true,
                previousScheduleMetadataKey = thuOnlyKey,
                incomingScheduleMetadataKey = monThuKey
            )
        )
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 500_000L,
                previousScheduleVersion = 2L,
                incomingScheduleVersion = null,
                previousHasScheduleMetadata = true,
                previousScheduleMetadataKey = thuOnlyKey,
                incomingScheduleMetadataKey = thuOnlyKey
            )
        )
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 500_000L,
                previousScheduleVersion = 2L,
                incomingScheduleVersion = 2L,
                previousHasScheduleMetadata = true,
                previousScheduleMetadataKey = thuOnlyKey,
                incomingScheduleMetadataKey = monThuKey
            )
        )
        assertEquals(
            AlarmUtils.CacheUpdateAuthorization.ALLOW_METADATA_ENRICH_KEEP_FCM,
            AlarmUtils.evaluateCacheUpdateAuthorization(
                previousActive = true,
                previousId = "shared-a",
                previousTriggerAtMs = 500_000L,
                previousSyncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasNativeTimer = true,
                incomingId = "shared-a",
                incomingTriggerAtMs = 500_000L,
                previousScheduleVersion = 2L,
                incomingScheduleVersion = 2L,
                previousHasScheduleMetadata = true,
                previousScheduleMetadataKey = thuOnlyKey,
                incomingScheduleMetadataKey = thuOnlyKey
            )
        )

        // computeNativeSharedResyncStatus must also protect same-trigger FCM-armed revision.
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 500_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                fcmArmGeneration = 2L,
                authoritativeFetchFcmArmGen = 2L,
                cachedScheduleVersion = 2L,
                incomingScheduleVersion = 1L
            )
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 500_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                fcmArmGeneration = 2L,
                authoritativeFetchFcmArmGen = 1L,
                cachedScheduleVersion = 2L,
                incomingScheduleVersion = null
            )
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEEDS_FULL_RESYNC,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED,
                fcmRescheduledFlag = true,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 500_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                fcmArmGeneration = 2L,
                authoritativeFetchFcmArmGen = 1L,
                cachedScheduleVersion = 2L,
                incomingScheduleVersion = 3L
            )
        )
    }

    @Test
    fun overlappingFetchWatermarksAndClearGenerationBlockStaleCommits() {
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_NONE,
                fcmRescheduledFlag = false,
                hasActiveCache = true,
                cachedAlarmId = "shared-a",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 450_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "shared-a",
                inMemoryAlarmType = "shared",
                inMemoryTriggerAtMs = 500_000L,
                armedFetchWatermarkForAlarm = 5L,
                activeArmedFetchGen = 3L,
                authoritativeFetchGeneration = 4L
            )
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_NONE,
                fcmRescheduledFlag = false,
                hasActiveCache = true,
                cachedAlarmId = "shared-b",
                cachedTriggerAtMs = 500_000L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 450_000L,
                hasNativeTimer = true,
                inMemoryAlarmId = "shared-b",
                inMemoryAlarmType = "shared",
                inMemoryTriggerAtMs = 500_000L,
                armedFetchWatermarkForAlarm = null,
                activeArmedFetchGen = 5L,
                authoritativeFetchGeneration = 4L
            )
        )
        assertEquals(
            AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE,
            AlarmUtils.computeNativeSharedResyncStatus(
                syncState = AlarmUtils.SYNC_STATE_NONE,
                fcmRescheduledFlag = false,
                hasActiveCache = false,
                cachedAlarmId = "",
                cachedTriggerAtMs = -1L,
                expectedAlarmId = "shared-a",
                expectedTriggerAtMs = 450_000L,
                hasNativeTimer = false,
                inMemoryAlarmId = "",
                inMemoryAlarmType = "",
                inMemoryTriggerAtMs = -1L,
                lastClearFetchGen = 6L,
                authoritativeFetchGeneration = 5L
            )
        )
    }

    @Test
    fun fcmPushRevisionGateEnforcesVersionOrderingAndDuplicateSkip() {
        assertEquals(
            AlarmUtils.FcmRevisionDecision.NEEDS_SERVER_REFRESH,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = true,
                payloadScheduleVersion = null,
                cachedScheduleVersion = 2L,
                hasNativeTimer = true,
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED
            )
        )
        assertEquals(
            AlarmUtils.FcmRevisionDecision.REJECT_STALE,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = true,
                payloadScheduleVersion = 1L,
                cachedScheduleVersion = 2L,
                hasNativeTimer = true,
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED
            )
        )
        assertEquals(
            AlarmUtils.FcmRevisionDecision.SKIP_ALREADY_APPLIED,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = true,
                payloadScheduleVersion = 2L,
                cachedScheduleVersion = 2L,
                hasNativeTimer = true,
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED
            )
        )
        assertEquals(
            AlarmUtils.FcmRevisionDecision.PROCEED_AUTHORITATIVE,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = true,
                payloadScheduleVersion = 2L,
                cachedScheduleVersion = 2L,
                hasNativeTimer = false,
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED
            )
        )
        assertEquals(
            AlarmUtils.FcmRevisionDecision.PROCEED_AUTHORITATIVE,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = true,
                payloadScheduleVersion = 2L,
                cachedScheduleVersion = 2L,
                hasNativeTimer = true,
                syncState = AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
            )
        )
        assertEquals(
            AlarmUtils.FcmRevisionDecision.NEEDS_SERVER_REFRESH,
            AlarmUtils.evaluateFcmPushRevisionGate(
                hasAuthoritativeSchedule = false,
                payloadScheduleVersion = 3L,
                cachedScheduleVersion = 2L,
                hasNativeTimer = true,
                syncState = AlarmUtils.SYNC_STATE_FCM_ARMED
            )
        )
    }

    @Test
    fun bootSnapshotAndCacheClearEnforceGenerationAndVersionGuards() {
        val initial = BootReceiver.Companion.SharedBootSnapshot(
            hasActive = true,
            alarmTime = "08:00",
            alarmId = "shared-a",
            triggerAtMs = 500_000L,
            fcmRescheduled = false,
            syncState = AlarmUtils.SYNC_STATE_NONE,
            cacheGeneration = 4L
        )
        assertTrue(BootReceiver.isSnapshotUnchanged(initial, initial.copy()))
        assertFalse(BootReceiver.isSnapshotUnchanged(initial, initial.copy(cacheGeneration = 5L)))

        val prefs = InMemorySharedPreferences()
        prefs.edit()
            .putBoolean("flutter.has_active_shared_alarm", true)
            .putString("flutter.shared_alarm_id", "shared-a")
            .putString("flutter.shared_alarm_time", "08:00")
            .putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, 500_000L)
            .putLong(AlarmUtils.PREF_SHARED_ALARM_CACHE_GENERATION, 4L)
            .putLong(AlarmUtils.PREF_SHARED_ALARM_FCM_ARM_GENERATION, 2L)
            .putLong(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION, 3L)
            .putString(AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE, AlarmUtils.SYNC_STATE_FCM_ARMED)
            .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
            .apply()

        val sameTriggerStaleEval = AlarmUtils.evaluateNativeSharedResync(
            sharedPreferences = prefs,
            expectedAlarmId = "shared-a",
            expectedTriggerAtMs = 500_000L,
            hasNativeTimer = true,
            authoritativeFetchFcmArmGen = 2L,
            incomingScheduleVersion = 2L
        )
        assertEquals(AlarmUtils.NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE, sameTriggerStaleEval.status)

        assertFalse(
            AlarmUtils.clearSharedAlarmCacheKeysFromPrefs(
                sharedPreferences = prefs,
                expectedAlarmId = "shared-a",
                expectedCacheGeneration = 3L
            )
        )
        assertFalse(
            AlarmUtils.clearSharedAlarmCacheKeysFromPrefs(
                sharedPreferences = prefs,
                expectedAlarmId = "shared-a",
                expectedScheduleVersion = 2L
            )
        )
        assertTrue(prefs.getBoolean("flutter.has_active_shared_alarm", false))

        assertTrue(
            AlarmUtils.clearSharedAlarmCacheKeysFromPrefs(
                sharedPreferences = prefs,
                expectedAlarmId = "shared-a",
                expectedCacheGeneration = 4L,
                expectedScheduleVersion = 3L
            )
        )
        assertFalse(prefs.getBoolean("flutter.has_active_shared_alarm", true))
        assertEquals(5L, prefs.getLong(AlarmUtils.PREF_SHARED_ALARM_CACHE_GENERATION, 0L))
    }

    @Test
    fun locationHelperProviderWaitTrackerReleasesEarlyOnFixOrWhenAllProvidersTerminate() {
        var releaseCount = 0
        val earlyFixTracker = LocationHelper.Companion.ProviderWaitTracker(2) { releaseCount += 1 }
        assertTrue(earlyFixTracker.hasPendingWithoutResult())
        val fix = LocationHelper.LocationFix(
            latitude = 37.77,
            longitude = -122.41,
            timeMs = 1_000_000L,
            elapsedRealtimeNanos = 50_000_000_000L,
            accuracyMeters = 10f
        )
        earlyFixTracker.onFreshFix(fix)
        assertEquals(1, releaseCount)
        assertFalse(earlyFixTracker.hasPendingWithoutResult())
        assertEquals(37.77, earlyFixTracker.bestResult()?.latitude ?: 0.0, 0.0001)
        earlyFixTracker.onProviderTerminated()
        assertEquals(1, releaseCount)

        var emptyReleaseCount = 0
        val noFixTracker = LocationHelper.Companion.ProviderWaitTracker(2) { emptyReleaseCount += 1 }
        noFixTracker.onProviderTerminated()
        assertEquals(0, emptyReleaseCount)
        assertTrue(noFixTracker.hasPendingWithoutResult())
        noFixTracker.onProviderTerminated()
        assertEquals(1, emptyReleaseCount)
        assertFalse(noFixTracker.hasPendingWithoutResult())
        assertNull(noFixTracker.bestResult())
    }

    @Test
    fun smartControlWeatherResponseValidationRejectsNullFieldsAndAcceptsZeros() {
        val nullModelEval = SmartControlCombinationService.evaluateWeatherResponse(
            weatherModel = null,
            weatherConditionType = 2,
            weatherTypesRaw = "[0]"
        )
        assertFalse(nullModelEval.isRealResult)
        assertTrue(nullModelEval.shouldRing)

        val partialEval = SmartControlCombinationService.evaluateWeatherResponse(
            weatherModel = WeatherModel(
                current = Current(rain = null, cloudCover = 10, windSpeed10m = 5.0)
            ),
            weatherConditionType = 2,
            weatherTypesRaw = "[0]"
        )
        assertFalse(partialEval.isRealResult)
        assertTrue(partialEval.shouldRing)

        val sunnyZeroEval = SmartControlCombinationService.evaluateWeatherResponse(
            weatherModel = WeatherModel(
                current = Current(rain = 0.0, cloudCover = 0, windSpeed10m = 0.0)
            ),
            weatherConditionType = 2,
            weatherTypesRaw = "[0]"
        )
        assertTrue(sunnyZeroEval.isRealResult)
        assertFalse(sunnyZeroEval.shouldRing)
    }

    @Test
    fun weatherServiceRequestCoordinatorAndBoundedIgnoreRetryBehaveDeterministically() {
        val stoppedIds = mutableListOf<Int>()
        val coordinator = WeatherFetcherService.Companion.MainThreadRequestCoordinator { stoppedIds.add(it) }
        coordinator.registerStart(1)
        coordinator.registerStart(2)
        assertNull(coordinator.finish(2))
        assertTrue(coordinator.hasPending())
        assertEquals(2, coordinator.finish(1))
        assertFalse(coordinator.hasPending())
        assertEquals(listOf(2), stoppedIds)

        val scheduledAttempts = mutableListOf<Int>()
        var attempts = 0
        assertFalse(
            WeatherFetcherService.persistIgnoredWithBoundedRetry(
                maxAttempts = 3,
                persistAttempt = {
                    attempts += 1
                    false
                },
                scheduleNextAttempt = { nextAttempt ->
                    scheduledAttempts.add(nextAttempt)
                    assertFalse(
                        WeatherFetcherService.persistIgnoredWithBoundedRetry(
                            attempt = nextAttempt,
                            maxAttempts = 3,
                            persistAttempt = {
                                attempts += 1
                                false
                            },
                            scheduleNextAttempt = { deeperAttempt ->
                                scheduledAttempts.add(deeperAttempt)
                                assertFalse(
                                    WeatherFetcherService.persistIgnoredWithBoundedRetry(
                                        attempt = deeperAttempt,
                                        maxAttempts = 3,
                                        persistAttempt = {
                                            attempts += 1
                                            false
                                        },
                                        scheduleNextAttempt = {
                                            throw AssertionError("Must not retry beyond maxAttempts")
                                        }
                                    )
                                )
                            }
                        )
                    )
                }
            )
        )
        assertEquals(3, attempts)
        assertEquals(listOf(2, 3), scheduledAttempts)
    }

    @Test
    fun localAlarmIntervalHandlesDstTransitionsWithoutDayDrift() {
        val nyTz = TimeZone.getTimeZone("America/New_York")
        // Spring forward on Sunday Mar 14, 2027 (EDT begins at 02:00 -> 03:00).
        // Saturday Mar 13, 2027 23:00 EST (2027-03-14 04:00 UTC) -> Sunday 08:00 EDT (2027-03-14 12:00 UTC) is 8h.
        val beforeSpringMidnightUtc = utcMillis(2027, 3, 14, 4, 0)
        val springAlarm = AlarmModel(
            id = 1,
            minutesSinceMidnight = 480,
            alarmTime = "08:00",
            days = "0000000",
            isOneTime = 1,
            activityMonitor = 0,
            activityInterval = 0,
            isWeatherEnabled = 0,
            weatherTypes = "[]",
            weatherConditionType = 2,
            activityConditionType = 2,
            isLocationEnabled = 0,
            locationConditionType = 2,
            location = "",
            alarmDate = "2027-03-14",
            alarmId = "local-spring",
            ringOn = 1
        )
        assertEquals(
            8L * 60L * 60_000L,
            computeLocalAlarmIntervalMillis(
                alarm = springAlarm,
                nowMillis = beforeSpringMidnightUtc,
                localTimeZone = nyTz
            )
        )

        // Fall back on Sunday Nov 1, 2026 (EST begins at 02:00):
        // Nov 1, 2026 00:30 EDT (04:30 UTC) -> Nov 1, 2026 07:00 EST (12:00 UTC) is 7h 30m.
        val beforeFallBackUtc = utcMillis(2026, 11, 1, 4, 30)
        val fallAlarm = springAlarm.copy(
            minutesSinceMidnight = 420,
            alarmTime = "07:00",
            alarmDate = "2026-11-01",
            alarmId = "local-fall"
        )
        assertEquals(
            (7L * 60L + 30L) * 60_000L,
            computeLocalAlarmIntervalMillis(
                alarm = fallAlarm,
                nowMillis = beforeFallBackUtc,
                localTimeZone = nyTz
            )
        )
    }
}
