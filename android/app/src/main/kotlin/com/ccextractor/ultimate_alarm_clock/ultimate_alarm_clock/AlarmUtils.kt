package com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import android.annotation.SuppressLint
import com.ccextractor.ultimate_alarm_clock.AlarmReceiver
import com.ccextractor.ultimate_alarm_clock.DatabaseHelper
import com.ccextractor.ultimate_alarm_clock.MainActivity
import com.ccextractor.ultimate_alarm_clock.ScreenMonitorService
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import java.text.SimpleDateFormat
import java.util.*
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

data class SharedBootSchedule(
    val intervalToAlarm: Long,
    val scheduledTriggerAtMs: Long,
    val shouldClearCache: Boolean,
    val shouldPersistTriggerAtMs: Boolean,
    val isRetryableLookupError: Boolean = false
)

object AlarmUtils {
    const val PREF_SHARED_ALARM_TRIGGER_AT_MS = "flutter.shared_alarm_trigger_at_ms"
    const val PREF_SHARED_ALARM_DAYS = "flutter.shared_alarm_days"
    const val PREF_SHARED_ALARM_DATE = "flutter.shared_alarm_date"
    const val PREF_SHARED_ALARM_RING_ON = "flutter.shared_alarm_ring_on"
    const val PREF_SHARED_ALARM_IS_TZ_ENABLED = "flutter.shared_alarm_is_timezone_enabled"
    const val PREF_SHARED_ALARM_TZ_ID = "flutter.shared_alarm_timezone_id"
    const val PREF_SHARED_ALARM_TARGET_TIME = "flutter.shared_alarm_target_time"
    const val PREF_SHARED_ALARM_TARGET_DATE = "flutter.shared_alarm_target_date"
    const val PREF_SHARED_ALARM_MAIN_TIME = "flutter.shared_alarm_main_time"
    const val PREF_SHARED_ALARM_OFFSET_MINUTES = "flutter.shared_alarm_offset_minutes"
    const val PREF_SHARED_ALARM_OFFSET_BEFORE = "flutter.shared_alarm_offset_before"
    const val PREF_SHARED_ALARM_FCM_RESCHEDULED = "flutter.shared_alarm_fcm_rescheduled"
    const val PREF_SHARED_ALARM_NATIVE_SYNC_STATE = "flutter.shared_alarm_native_sync_state"
    const val PREF_SHARED_ALARM_FCM_ARMED_AT_MS = "flutter.shared_alarm_fcm_armed_at_ms"
    const val PREF_SHARED_ALARM_CACHE_GENERATION = "flutter.shared_alarm_cache_generation"
    const val PREF_SHARED_ALARM_FCM_ARM_GENERATION = "flutter.shared_alarm_fcm_arm_generation"
    const val PREF_SHARED_ALARM_NEXT_FETCH_SEQ = "flutter.shared_alarm_next_fetch_seq"
    const val PREF_SHARED_ALARM_ARMED_FETCH_GEN = "flutter.shared_alarm_armed_fetch_gen"
    const val PREF_SHARED_ALARM_FETCH_WATERMARKS = "flutter.shared_alarm_fetch_watermarks"
    const val PREF_SHARED_ALARM_LAST_CLEAR_FETCH_GEN = "flutter.shared_alarm_last_clear_fetch_gen"
    const val PREF_SHARED_ALARM_SCHEDULE_REVISION = "flutter.shared_alarm_schedule_revision"
    const val PREF_SHARED_ALARM_USER_ID = "flutter.shared_alarm_user_id"
    const val PREF_PENDING_IGNORED_ALARMS = "flutter.pending_ignored_alarms"

    const val SYNC_STATE_NONE = "none"
    const val SYNC_STATE_CACHE_UPDATED = "cache_updated"
    const val SYNC_STATE_FCM_ARMED = "fcm_armed"
    const val SYNC_STATE_NEEDS_FULL_REFRESH = "needs_full_refresh"

    data class FcmAuthoritativeSchedule(
        val days: String,
        val alarmDate: String?,
        val ringOn: Int,
        val isTimezoneEnabled: Int,
        val timezoneId: String,
        val targetAlarmTime: String?,
        val targetAlarmDate: String?,
        val mainAlarmTime: String?,
        val offsetMinutes: Int,
        val isOffsetBefore: Boolean,
        val scheduleVersion: Long? = null
    )

    sealed class FcmRescheduleOutcome {
        data class Scheduled(
            val triggerAtMillis: Long,
            val usedFullScheduleMetadata: Boolean,
            val scheduleTimeChanged: Boolean,
            val recoveredMainAlarmTime: String? = null,
            val appliedMetadata: FcmAuthoritativeSchedule? = null
        ) : FcmRescheduleOutcome()

        object ConfirmedNoOccurrence : FcmRescheduleOutcome()
        object RetryableLookupFailure : FcmRescheduleOutcome()
        object NeedsFullRefresh : FcmRescheduleOutcome()
    }

    enum class CacheUpdateAuthorization {
        ALLOW_UPDATE,
        ALLOW_METADATA_ENRICH_KEEP_FCM,
        BLOCKED_FCM_PROTECTED
    }

    enum class NativeSharedSyncStatus {
        IN_SYNC,
        MISSING_NATIVE_TIMER,
        NEEDS_FULL_RESYNC,
        NEWER_NATIVE_SCHEDULE
    }

    data class NativeSharedResyncEvaluation(
        val status: NativeSharedSyncStatus,
        val cachedAlarmId: String,
        val cachedTriggerAtMs: Long,
        val cacheGeneration: Long = 0L,
        val fcmArmGeneration: Long = 0L
    ) {
        val needsResync: Boolean
            get() = status == NativeSharedSyncStatus.MISSING_NATIVE_TIMER ||
                status == NativeSharedSyncStatus.NEEDS_FULL_RESYNC
        val shouldAllowFlutterArm: Boolean
            get() = status != NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
        val hasNewerNativeSchedule: Boolean
            get() = status == NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
    }

    enum class FcmRevisionDecision {
        PROCEED_AUTHORITATIVE,
        NEEDS_SERVER_REFRESH,
        REJECT_STALE,
        SKIP_ALREADY_APPLIED
    }

    data class SharedFetchBaseline(
        val cacheGeneration: Long,
        val fcmArmGeneration: Long,
        val fetchGeneration: Long
    )

    internal fun bumpSharedCacheGeneration(
        sharedPreferences: android.content.SharedPreferences,
        editor: android.content.SharedPreferences.Editor
    ): Long {
        val next = sharedPreferences.getLong(PREF_SHARED_ALARM_CACHE_GENERATION, 0L) + 1L
        editor.putLong(PREF_SHARED_ALARM_CACHE_GENERATION, next)
        return next
    }

    internal fun bumpFcmArmGeneration(
        sharedPreferences: android.content.SharedPreferences,
        editor: android.content.SharedPreferences.Editor
    ): Long {
        val next = sharedPreferences.getLong(PREF_SHARED_ALARM_FCM_ARM_GENERATION, 0L) + 1L
        editor.putLong(PREF_SHARED_ALARM_FCM_ARM_GENERATION, next)
        return next
    }

    fun beginSharedAlarmFetch(
        sharedPreferences: android.content.SharedPreferences,
        reserveFetchSeq: Boolean = true
    ): SharedFetchBaseline {
        synchronized(sharedCacheLock) {
            val cacheGen = sharedPreferences.getLong(PREF_SHARED_ALARM_CACHE_GENERATION, 0L)
            val fcmArmGen = sharedPreferences.getLong(PREF_SHARED_ALARM_FCM_ARM_GENERATION, 0L)
            val fetchGen = if (reserveFetchSeq) {
                val next = sharedPreferences.getLong(PREF_SHARED_ALARM_NEXT_FETCH_SEQ, 0L) + 1L
                sharedPreferences.edit()
                    .putLong(PREF_SHARED_ALARM_NEXT_FETCH_SEQ, next)
                    .apply()
                next
            } else {
                sharedPreferences.getLong(PREF_SHARED_ALARM_NEXT_FETCH_SEQ, 0L)
            }
            return SharedFetchBaseline(
                cacheGeneration = cacheGen,
                fcmArmGeneration = fcmArmGen,
                fetchGeneration = fetchGen
            )
        }
    }

    internal fun readAlarmFetchWatermark(
        sharedPreferences: android.content.SharedPreferences,
        alarmId: String
    ): Long? {
        if (alarmId.isEmpty()) return null
        val raw = sharedPreferences.getString(PREF_SHARED_ALARM_FETCH_WATERMARKS, null) ?: return null
        return try {
            val obj = JSONObject(raw)
            if (obj.has(alarmId)) obj.optLong(alarmId, -1L).takeIf { it > 0L } else null
        } catch (_: Exception) {
            null
        }
    }

    internal fun writeAlarmFetchWatermark(
        sharedPreferences: android.content.SharedPreferences,
        editor: android.content.SharedPreferences.Editor,
        alarmId: String,
        fetchGen: Long
    ) {
        if (alarmId.isEmpty() || fetchGen <= 0L) return
        val obj = try {
            val raw = sharedPreferences.getString(PREF_SHARED_ALARM_FETCH_WATERMARKS, null)
            if (raw.isNullOrBlank()) JSONObject() else JSONObject(raw)
        } catch (_: Exception) {
            JSONObject()
        }
        val existing = obj.optLong(alarmId, 0L)
        if (fetchGen > existing) {
            obj.put(alarmId, fetchGen)
        }
        // Keep bounded number of alarm watermark entries ordered by newest fetchGen.
        if (obj.length() > 64) {
            val pairs = mutableListOf<Pair<String, Long>>()
            val keys = obj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                pairs.add(k to obj.optLong(k, 0L))
            }
            pairs.sortByDescending { it.second }
            val trimmed = JSONObject()
            for ((k, v) in pairs.take(64)) {
                trimmed.put(k, v)
            }
            editor.putString(PREF_SHARED_ALARM_FETCH_WATERMARKS, trimmed.toString())
        } else {
            editor.putString(PREF_SHARED_ALARM_FETCH_WATERMARKS, obj.toString())
        }
    }

    internal fun removeAlarmFetchWatermark(
        sharedPreferences: android.content.SharedPreferences,
        editor: android.content.SharedPreferences.Editor,
        alarmId: String
    ) {
        if (alarmId.isEmpty()) return
        val raw = sharedPreferences.getString(PREF_SHARED_ALARM_FETCH_WATERMARKS, null) ?: return
        try {
            val obj = JSONObject(raw)
            if (obj.has(alarmId)) {
                obj.remove(alarmId)
                editor.putString(PREF_SHARED_ALARM_FETCH_WATERMARKS, obj.toString())
            }
        } catch (_: Exception) {
        }
    }

    fun canonicalScheduleMetadataKey(
        days: String?,
        alarmDate: String?,
        ringOn: Int,
        isTimezoneEnabled: Int,
        timezoneId: String?,
        targetAlarmTime: String?,
        targetAlarmDate: String?,
        mainAlarmTime: String?,
        offsetMinutes: Int,
        isOffsetBefore: Boolean
    ): String {
        return listOf(
            days ?: "",
            alarmDate?.trim() ?: "",
            ringOn.toString(),
            isTimezoneEnabled.toString(),
            timezoneId?.trim() ?: "",
            targetAlarmTime?.trim() ?: "",
            targetAlarmDate?.trim() ?: "",
            mainAlarmTime?.trim() ?: "",
            offsetMinutes.coerceAtLeast(0).toString(),
            isOffsetBefore.toString()
        ).joinToString("|")
    }

    fun evaluateFcmPushRevisionGate(
        hasAuthoritativeSchedule: Boolean,
        payloadScheduleVersion: Long?,
        cachedScheduleVersion: Long,
        hasNativeTimer: Boolean,
        syncState: String
    ): FcmRevisionDecision {
        if (payloadScheduleVersion == null || payloadScheduleVersion <= 0L) {
            return FcmRevisionDecision.NEEDS_SERVER_REFRESH
        }
        if (cachedScheduleVersion > 0L) {
            if (payloadScheduleVersion < cachedScheduleVersion) {
                return FcmRevisionDecision.REJECT_STALE
            }
            if (payloadScheduleVersion == cachedScheduleVersion &&
                hasNativeTimer &&
                syncState != SYNC_STATE_NEEDS_FULL_REFRESH
            ) {
                return FcmRevisionDecision.SKIP_ALREADY_APPLIED
            }
        }
        return if (hasAuthoritativeSchedule) {
            FcmRevisionDecision.PROCEED_AUTHORITATIVE
        } else {
            FcmRevisionDecision.NEEDS_SERVER_REFRESH
        }
    }

    private data class SharedScheduleMetadata(
        val triggerAtMs: Long,
        val previousCachedTime: String?,
        val days: String?,
        val alarmDate: String?,
        val ringOn: Int,
        val isTimezoneEnabled: Int,
        val timezoneId: String,
        val targetAlarmTime: String?,
        val targetAlarmDate: String?,
        val mainAlarmTime: String?,
        val offsetMinutes: Int,
        val isOffsetBefore: Boolean,
        val hasScheduleMetadata: Boolean,
        val metadataLookupFailed: Boolean
    )
    const val LATE_TRIGGER_GRACE_WINDOW_MS = 60L * 60_000L
    const val NATIVE_TRANSIT_GRACE_WINDOW_MS = 5L * 60_000L
    val sharedCacheLock = Any()
    private val pendingIgnoredLock = Any()

    data class NativeScheduleFirePlan(
        val scheduledTriggerAtMs: Long,
        val fireAtMillis: Long
    )

    /**
     * Resolves how a Flutter `scheduleAlarm` request should be armed on Android:
     * - Future explicit occurrences arm at `explicitTriggerAtMs`.
     * - Late-delivered explicit occurrences still within [lateTransitGraceMs] fire
     *   immediately (`nowMillis + 1000L`) rather than re-adding prepare-time `intervalToAlarm`.
     * - Stale explicit occurrences older than [lateTransitGraceMs] are discarded (`null`).
     */
    fun resolveNativeScheduleFirePlan(
        explicitTriggerAtMs: Long?,
        intervalToAlarm: Long,
        nowMillis: Long = System.currentTimeMillis(),
        lateTransitGraceMs: Long = NATIVE_TRANSIT_GRACE_WINDOW_MS
    ): NativeScheduleFirePlan? {
        if (explicitTriggerAtMs != null && explicitTriggerAtMs > 0L) {
            if (explicitTriggerAtMs > nowMillis) {
                return NativeScheduleFirePlan(
                    scheduledTriggerAtMs = explicitTriggerAtMs,
                    fireAtMillis = explicitTriggerAtMs
                )
            }
            val elapsedMs = nowMillis - explicitTriggerAtMs
            if (elapsedMs <= lateTransitGraceMs) {
                return NativeScheduleFirePlan(
                    scheduledTriggerAtMs = explicitTriggerAtMs,
                    fireAtMillis = nowMillis + 1000L
                )
            }
            return null
        }
        if (intervalToAlarm <= 0L) {
            return null
        }
        val computedTrigger = nowMillis + intervalToAlarm
        return NativeScheduleFirePlan(
            scheduledTriggerAtMs = computedTrigger,
            fireAtMillis = computedTrigger
        )
    }

    fun resolveExactTimeZone(timezoneId: String): TimeZone? {
        val trimmed = timezoneId.trim()
        if (trimmed.isEmpty()) return null
        val tz = TimeZone.getTimeZone(trimmed)
        if (tz.id == "GMT" &&
            !trimmed.equals("GMT", ignoreCase = true) &&
            !trimmed.equals("UTC", ignoreCase = true) &&
            !trimmed.equals("Etc/GMT", ignoreCase = true) &&
            !trimmed.equals("Etc/UTC", ignoreCase = true)
        ) {
            return null
        }
        return tz
    }

    private fun parseHourMinute(raw: String?): Pair<Int, Int>? {
        val trimmed = raw?.trim() ?: return null
        val parts = trimmed.split(":")
        if (parts.size != 2) return null
        val hour = parts[0].trim().toIntOrNull() ?: return null
        val minute = parts[1].trim().toIntOrNull() ?: return null
        if (hour !in 0..23 || minute !in 0..59) return null
        return hour to minute
    }

    private fun parseYearMonthDay(raw: String?): Triple<Int, Int, Int>? {
        val trimmed = raw?.trim() ?: return null
        val parts = trimmed.split("-")
        if (parts.size != 3) return null
        val year = parts[0].trim().toIntOrNull() ?: return null
        val month = parts[1].trim().toIntOrNull() ?: return null
        val day = parts[2].trim().toIntOrNull() ?: return null
        if (month !in 1..12 || day !in 1..31) return null
        val cal = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            isLenient = false
            clear()
            set(year, month - 1, day)
        }
        return try {
            if (cal.get(Calendar.YEAR) == year &&
                cal.get(Calendar.MONTH) == month - 1 &&
                cal.get(Calendar.DAY_OF_MONTH) == day
            ) {
                Triple(year, month, day)
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun buildCandidateMillis(
        tz: TimeZone,
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true
    ): Long {
        val cal = Calendar.getInstance(tz).apply {
            clear()
            set(Calendar.YEAR, year)
            set(Calendar.MONTH, month - 1)
            set(Calendar.DAY_OF_MONTH, day)
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (offsetMinutes > 0) {
                add(Calendar.MINUTE, if (isOffsetBefore) -offsetMinutes else offsetMinutes)
            }
        }
        return cal.timeInMillis
    }

    /**
     * Computes milliseconds until the next occurrence in [timezoneId] when target-zone
     * scheduling is active, preserving distinct instants during local fall-back hours.
     */
    fun computeTargetZoneIntervalMillis(
        days: String,
        ringOn: Int,
        isTimezoneEnabled: Int,
        timezoneId: String,
        targetAlarmTime: String?,
        targetAlarmDate: String?,
        nowMillis: Long = System.currentTimeMillis(),
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true
    ): Long? {
        if (isTimezoneEnabled != 1 || timezoneId.isBlank()) return null
        val targetTz = resolveExactTimeZone(timezoneId) ?: return null
        val (hour, minute) = parseHourMinute(targetAlarmTime) ?: return null
        return computeZoneIntervalMillis(
            tz = targetTz,
            hour = hour,
            minute = minute,
            days = days,
            alarmDate = targetAlarmDate,
            ringOn = ringOn,
            nowMillis = nowMillis,
            offsetMinutes = offsetMinutes,
            isOffsetBefore = isOffsetBefore
        )
    }

    fun computeNextOccurrenceIntervalMillis(
        alarmTime: String,
        days: String,
        alarmDate: String?,
        ringOn: Int,
        isTimezoneEnabled: Int,
        timezoneId: String,
        targetAlarmTime: String?,
        targetAlarmDate: String?,
        nowMillis: Long = System.currentTimeMillis(),
        localTimeZone: TimeZone = TimeZone.getDefault(),
        mainAlarmTime: String? = null,
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true
    ): Long? {
        if (isTimezoneEnabled == 1 &&
            timezoneId.isNotBlank() &&
            resolveExactTimeZone(timezoneId) != null &&
            parseHourMinute(targetAlarmTime) != null
        ) {
            return computeTargetZoneIntervalMillis(
                days = days,
                ringOn = ringOn,
                isTimezoneEnabled = isTimezoneEnabled,
                timezoneId = timezoneId,
                targetAlarmTime = targetAlarmTime,
                targetAlarmDate = targetAlarmDate,
                nowMillis = nowMillis,
                offsetMinutes = offsetMinutes,
                isOffsetBefore = isOffsetBefore
            )
        }
        val normalizedDays = if (days.length == 7) days else "0000000"
        val hasRepeatDays = normalizedDays.contains('1')
        val parsedLocalDate = parseYearMonthDay(alarmDate)

        // Flutter persists effective member-local `alarmDate` and `alarmTime`
        // for dated overrides, keeping `mainAlarmTime` + `offsetMinutes` for weekday recurrence.
        if (parsedLocalDate != null && (ringOn == 1 || !hasRepeatDays)) {
            val effectiveHourMinute = parseHourMinute(alarmTime) ?: parseHourMinute(mainAlarmTime)
            if (effectiveHourMinute != null) {
                val (dy, dm, dd) = parsedLocalDate
                val datedCandidateMs = buildCandidateMillis(
                    tz = localTimeZone,
                    year = dy,
                    month = dm,
                    day = dd,
                    hour = effectiveHourMinute.first,
                    minute = effectiveHourMinute.second,
                    offsetMinutes = 0,
                    isOffsetBefore = true
                )
                val diff = datedCandidateMs - nowMillis
                if (diff > 0L) return diff
            }
            if (ringOn == 1 && !hasRepeatDays) {
                return null
            }
        }

        val useMainBase = offsetMinutes > 0 && !mainAlarmTime.isNullOrBlank()
        val effectiveLocalTime =
            if (useMainBase) mainAlarmTime!! else alarmTime
        val (hour, minute) = parseHourMinute(effectiveLocalTime) ?: return null
        return computeZoneIntervalMillis(
            tz = localTimeZone,
            hour = hour,
            minute = minute,
            days = days,
            alarmDate = null,
            ringOn = 0,
            nowMillis = nowMillis,
            offsetMinutes = if (useMainBase) offsetMinutes else 0,
            isOffsetBefore = isOffsetBefore
        )
    }

    private fun computeZoneIntervalMillis(
        tz: TimeZone,
        hour: Int,
        minute: Int,
        days: String,
        alarmDate: String?,
        ringOn: Int,
        nowMillis: Long,
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true
    ): Long? {
        val nowCal = Calendar.getInstance(tz).apply {
            timeInMillis = nowMillis
        }

        val normalizedDays = if (days.length == 7) days else "0000000"
        val hasRepeatDays = normalizedDays.contains('1')
        val parsedDate = parseYearMonthDay(alarmDate)

        if (parsedDate != null && (ringOn == 1 || !hasRepeatDays)) {
            val (dy, dm, dd) = parsedDate
            val candidateMs = buildCandidateMillis(
                tz,
                dy,
                dm,
                dd,
                hour,
                minute,
                offsetMinutes = offsetMinutes,
                isOffsetBefore = isOffsetBefore
            )
            val diff = candidateMs - nowMillis
            if (diff > 0L) return diff
            if (ringOn == 1 && !hasRepeatDays) {
                return null
            }
        }

        val maxDayShift = if (offsetMinutes > 0) (offsetMinutes + 1439) / 1440 + 1 else 0
        val startOffset = if (offsetMinutes > 0 && !isOffsetBefore) -maxDayShift else 0
        val endOffset = if (offsetMinutes > 0 && isOffsetBefore) 7 + maxDayShift else 7

        if (!hasRepeatDays || normalizedDays == "1111111") {
            for (offset in startOffset..(2 + maxDayShift)) {
                val candidateCal = (nowCal.clone() as Calendar).apply {
                    add(Calendar.DAY_OF_MONTH, offset)
                }
                val candidateMs = buildCandidateMillis(
                    tz,
                    candidateCal.get(Calendar.YEAR),
                    candidateCal.get(Calendar.MONTH) + 1,
                    candidateCal.get(Calendar.DAY_OF_MONTH),
                    hour,
                    minute,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                if (candidateMs > nowMillis) {
                    return candidateMs - nowMillis
                }
            }
            return null
        }

        for (i in startOffset..endOffset) {
            val candidateDayCal = (nowCal.clone() as Calendar).apply {
                add(Calendar.DAY_OF_MONTH, i)
            }
            val dayIndex = candidateDayCal.get(Calendar.DAY_OF_WEEK) - 1
            if (dayIndex in 0..6 && normalizedDays[dayIndex] == '1') {
                val candidateMs = buildCandidateMillis(
                    tz,
                    candidateDayCal.get(Calendar.YEAR),
                    candidateDayCal.get(Calendar.MONTH) + 1,
                    candidateDayCal.get(Calendar.DAY_OF_MONTH),
                    hour,
                    minute,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                if (candidateMs > nowMillis) {
                    return candidateMs - nowMillis
                }
            }
        }
        return null
    }

    fun computeSharedAlarmBootSchedule(
        triggerAtMs: Long,
        nowMillis: Long,
        fallbackAlarmTime: String,
        days: String,
        alarmDate: String?,
        ringOn: Int,
        isTimezoneEnabled: Int,
        timezoneId: String,
        targetAlarmTime: String?,
        targetAlarmDate: String?,
        hasScheduleMetadata: Boolean,
        lateGraceWindowMs: Long = LATE_TRIGGER_GRACE_WINDOW_MS,
        localTimeZone: TimeZone = TimeZone.getDefault(),
        isMetadataLookupError: Boolean = false,
        mainAlarmTime: String? = null,
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true
    ): SharedBootSchedule {
        fun computeLegacyOrRetryableSchedule(): SharedBootSchedule {
            if (isMetadataLookupError) {
                return SharedBootSchedule(
                    intervalToAlarm = -1L,
                    scheduledTriggerAtMs = -1L,
                    shouldClearCache = false,
                    shouldPersistTriggerAtMs = false,
                    isRetryableLookupError = true
                )
            }
            // Preserve accepted legacy alarms (only ID + HH:mm, without schedule metadata)
            // across one or more reboots until Flutter opens and saves full metadata.
            val legacyHourMinute = parseHourMinute(fallbackAlarmTime)
            if (legacyHourMinute != null) {
                val legacyInterval = computeZoneIntervalMillis(
                    tz = localTimeZone,
                    hour = legacyHourMinute.first,
                    minute = legacyHourMinute.second,
                    days = "0000000",
                    alarmDate = null,
                    ringOn = 0,
                    nowMillis = nowMillis
                )
                if (legacyInterval != null && legacyInterval > 0L) {
                    return SharedBootSchedule(
                        intervalToAlarm = legacyInterval,
                        scheduledTriggerAtMs = nowMillis + legacyInterval,
                        shouldClearCache = false,
                        shouldPersistTriggerAtMs = true
                    )
                }
            }
            return SharedBootSchedule(
                intervalToAlarm = -1L,
                scheduledTriggerAtMs = -1L,
                shouldClearCache = true,
                shouldPersistTriggerAtMs = false
            )
        }

        if (triggerAtMs > 0L) {
            if (triggerAtMs > nowMillis) {
                return SharedBootSchedule(
                    intervalToAlarm = triggerAtMs - nowMillis,
                    scheduledTriggerAtMs = triggerAtMs,
                    shouldClearCache = false,
                    shouldPersistTriggerAtMs = false
                )
            }
            val elapsed = nowMillis - triggerAtMs
            if (elapsed <= lateGraceWindowMs) {
                return SharedBootSchedule(
                    intervalToAlarm = 1000L,
                    scheduledTriggerAtMs = triggerAtMs,
                    shouldClearCache = false,
                    shouldPersistTriggerAtMs = false
                )
            }
            if (!hasScheduleMetadata) {
                return computeLegacyOrRetryableSchedule()
            }
            if (days.length == 7 && days.contains('1')) {
                val nextInterval = computeNextOccurrenceIntervalMillis(
                    alarmTime = fallbackAlarmTime,
                    days = days,
                    alarmDate = alarmDate,
                    ringOn = 0,
                    isTimezoneEnabled = isTimezoneEnabled,
                    timezoneId = timezoneId,
                    targetAlarmTime = targetAlarmTime,
                    targetAlarmDate = targetAlarmDate,
                    nowMillis = nowMillis,
                    localTimeZone = localTimeZone,
                    mainAlarmTime = mainAlarmTime,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                if (nextInterval != null && nextInterval > 0L) {
                    return SharedBootSchedule(
                        intervalToAlarm = nextInterval,
                        scheduledTriggerAtMs = nowMillis + nextInterval,
                        shouldClearCache = false,
                        shouldPersistTriggerAtMs = true
                    )
                }
            }
            return SharedBootSchedule(
                intervalToAlarm = -1L,
                scheduledTriggerAtMs = -1L,
                shouldClearCache = true,
                shouldPersistTriggerAtMs = false
            )
        }

        if (!hasScheduleMetadata) {
            return computeLegacyOrRetryableSchedule()
        }

        val nextInterval = computeNextOccurrenceIntervalMillis(
            alarmTime = fallbackAlarmTime,
            days = days,
            alarmDate = alarmDate,
            ringOn = ringOn,
            isTimezoneEnabled = isTimezoneEnabled,
            timezoneId = timezoneId,
            targetAlarmTime = targetAlarmTime,
            targetAlarmDate = targetAlarmDate,
            nowMillis = nowMillis,
            localTimeZone = localTimeZone,
            mainAlarmTime = mainAlarmTime,
            offsetMinutes = offsetMinutes,
            isOffsetBefore = isOffsetBefore
        )
        if (nextInterval != null && nextInterval > 0L) {
            return SharedBootSchedule(
                intervalToAlarm = nextInterval,
                scheduledTriggerAtMs = nowMillis + nextInterval,
                shouldClearCache = false,
                shouldPersistTriggerAtMs = true
            )
        }
        return SharedBootSchedule(
            intervalToAlarm = -1L,
            scheduledTriggerAtMs = -1L,
            shouldClearCache = true,
            shouldPersistTriggerAtMs = false
        )
    }

    private fun loadSharedScheduleMetadata(
        context: Context,
        sharedPreferences: android.content.SharedPreferences,
        sharedAlarmId: String
    ): SharedScheduleMetadata {
        var triggerAtMs = -1L
        var previousCachedTime: String? = null
        var days: String? = null
        var alarmDate: String? = null
        var ringOn = 0
        var isTimezoneEnabled = 0
        var timezoneId = ""
        var targetAlarmTime: String? = null
        var targetAlarmDate: String? = null
        var mainAlarmTime: String? = null
        var offsetMinutes = 0
        var isOffsetBefore = true
        synchronized(sharedCacheLock) {
            triggerAtMs = sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
            previousCachedTime = sharedPreferences.getString("flutter.shared_alarm_time", null)
            days = sharedPreferences.getString(PREF_SHARED_ALARM_DAYS, null)
            alarmDate = sharedPreferences.getString(PREF_SHARED_ALARM_DATE, null)
            ringOn = if (sharedPreferences.getBoolean(PREF_SHARED_ALARM_RING_ON, false)) 1 else 0
            isTimezoneEnabled =
                if (sharedPreferences.getBoolean(PREF_SHARED_ALARM_IS_TZ_ENABLED, false)) 1 else 0
            timezoneId = sharedPreferences.getString(PREF_SHARED_ALARM_TZ_ID, "") ?: ""
            targetAlarmTime = sharedPreferences.getString(PREF_SHARED_ALARM_TARGET_TIME, null)
            targetAlarmDate = sharedPreferences.getString(PREF_SHARED_ALARM_TARGET_DATE, null)
            mainAlarmTime = sharedPreferences.getString(PREF_SHARED_ALARM_MAIN_TIME, null)
            offsetMinutes = sharedPreferences.getInt(PREF_SHARED_ALARM_OFFSET_MINUTES, 0)
            isOffsetBefore =
                sharedPreferences.getBoolean(PREF_SHARED_ALARM_OFFSET_BEFORE, true)
        }
        var hasScheduleMetadata = days != null && days!!.length == 7
        var metadataLookupFailed = false

        if (!hasScheduleMetadata && sharedAlarmId.isNotEmpty()) {
            try {
                val dbHelper = DatabaseHelper(context)
                val db = dbHelper.readableDatabase
                db.rawQuery(
                    """
                    SELECT days, alarmDate, mainAlarmTime, ringOn, isTimezoneEnabled, timezoneId, targetAlarmTime, targetAlarmDate
                    FROM alarms
                    WHERE firestoreId = ? OR alarmID = ?
                    LIMIT 1
                    """.trimIndent(),
                    arrayOf(sharedAlarmId, sharedAlarmId)
                ).use { cursor ->
                    if (cursor.moveToFirst()) {
                        val daysIdx = cursor.getColumnIndex("days")
                        if (daysIdx >= 0) days = cursor.getString(daysIdx)
                        val dateIdx = cursor.getColumnIndex("alarmDate")
                        if (dateIdx >= 0) alarmDate = cursor.getString(dateIdx)
                        val mainTimeIdx = cursor.getColumnIndex("mainAlarmTime")
                        if (mainTimeIdx >= 0 && mainAlarmTime.isNullOrBlank()) {
                            mainAlarmTime = cursor.getString(mainTimeIdx)
                        }
                        val ringOnIdx = cursor.getColumnIndex("ringOn")
                        if (ringOnIdx >= 0) ringOn = cursor.getInt(ringOnIdx)
                        val tzEnIdx = cursor.getColumnIndex("isTimezoneEnabled")
                        if (tzEnIdx >= 0) isTimezoneEnabled = cursor.getInt(tzEnIdx)
                        val tzIdIdx = cursor.getColumnIndex("timezoneId")
                        if (tzIdIdx >= 0) timezoneId = cursor.getString(tzIdIdx) ?: ""
                        val tTimeIdx = cursor.getColumnIndex("targetAlarmTime")
                        if (tTimeIdx >= 0) targetAlarmTime = cursor.getString(tTimeIdx)
                        val tDateIdx = cursor.getColumnIndex("targetAlarmDate")
                        if (tDateIdx >= 0) targetAlarmDate = cursor.getString(tDateIdx)
                        hasScheduleMetadata = days != null && days!!.length == 7
                    }
                }
                db.close()
            } catch (e: Exception) {
                metadataLookupFailed = true
                Log.w("AlarmUtils", "Could not read shared alarm fallback metadata from DB: ${e.message}")
            }
        }
        return SharedScheduleMetadata(
            triggerAtMs = triggerAtMs,
            previousCachedTime = previousCachedTime,
            days = days,
            alarmDate = alarmDate,
            ringOn = ringOn,
            isTimezoneEnabled = isTimezoneEnabled,
            timezoneId = timezoneId,
            targetAlarmTime = targetAlarmTime,
            targetAlarmDate = targetAlarmDate,
            mainAlarmTime = mainAlarmTime,
            offsetMinutes = offsetMinutes,
            isOffsetBefore = isOffsetBefore,
            hasScheduleMetadata = hasScheduleMetadata,
            metadataLookupFailed = metadataLookupFailed
        )
    }

    fun computeFcmRescheduledTriggerAtMillis(
        newAlarmTime: String,
        previousCachedTime: String?,
        days: String,
        alarmDate: String?,
        ringOn: Int,
        isTimezoneEnabled: Int,
        timezoneId: String,
        targetAlarmTime: String?,
        targetAlarmDate: String?,
        hasScheduleMetadata: Boolean,
        nowMillis: Long = System.currentTimeMillis(),
        localTimeZone: TimeZone = TimeZone.getDefault(),
        mainAlarmTime: String? = null,
        offsetMinutes: Int = 0,
        isOffsetBefore: Boolean = true,
        isMetadataLookupError: Boolean = false,
        payloadAlarmDate: String? = null,
        payloadTriggerAtMs: Long? = null,
        payloadMainAlarmTime: String? = null,
        hasAuthoritativeSchedule: Boolean = false,
        payloadDays: String? = null,
        payloadRingOn: Int? = null,
        payloadIsTimezoneEnabled: Int? = null,
        payloadTimezoneId: String? = null,
        payloadTargetAlarmTime: String? = null,
        payloadTargetAlarmDate: String? = null,
        payloadOffsetMinutes: Int? = null,
        payloadIsOffsetBefore: Boolean? = null
    ): FcmRescheduleOutcome {
        val scheduleTimeChanged =
            !previousCachedTime.isNullOrBlank() && previousCachedTime.trim() != newAlarmTime.trim()
        if (payloadTriggerAtMs != null && payloadTriggerAtMs > 0L) {
            return if (payloadTriggerAtMs > nowMillis) {
                FcmRescheduleOutcome.Scheduled(
                    triggerAtMillis = payloadTriggerAtMs,
                    usedFullScheduleMetadata = hasScheduleMetadata || hasAuthoritativeSchedule,
                    scheduleTimeChanged = scheduleTimeChanged,
                    recoveredMainAlarmTime = payloadMainAlarmTime
                )
            } else {
                FcmRescheduleOutcome.ConfirmedNoOccurrence
            }
        }
        val hourMinute = parseHourMinute(newAlarmTime)
            ?: return FcmRescheduleOutcome.NeedsFullRefresh

        if (hasAuthoritativeSchedule) {
            val authDays = (payloadDays?.takeIf { it.length == 7 } ?: "0000000")
            val authRingOn = payloadRingOn ?: 0
            val authIsTzEnabled = payloadIsTimezoneEnabled ?: 0
            val authTimezoneId = payloadTimezoneId ?: ""
            val authTargetTime = payloadTargetAlarmTime
            val authTargetDate = payloadTargetAlarmDate
            val authOffsetMinutes = (payloadOffsetMinutes ?: 0).coerceAtLeast(0)
            val authOffsetBefore = payloadIsOffsetBefore ?: true
            val authBaseMainTime = payloadMainAlarmTime?.takeIf { parseHourMinute(it) != null }
                ?: newAlarmTime
            val authBaseAlarmDate = payloadAlarmDate?.trim()?.takeIf { it.isNotEmpty() }

            if (authIsTzEnabled == 1) {
                if (authTimezoneId.isBlank() ||
                    resolveExactTimeZone(authTimezoneId) == null ||
                    parseHourMinute(authTargetTime) == null
                ) {
                    return FcmRescheduleOutcome.NeedsFullRefresh
                }
                val interval = computeTargetZoneIntervalMillis(
                    days = authDays,
                    ringOn = authRingOn,
                    isTimezoneEnabled = authIsTzEnabled,
                    timezoneId = authTimezoneId,
                    targetAlarmTime = authTargetTime,
                    targetAlarmDate = authTargetDate,
                    nowMillis = nowMillis,
                    offsetMinutes = authOffsetMinutes,
                    isOffsetBefore = authOffsetBefore
                )
                return if (interval != null && interval > 0L) {
                    FcmRescheduleOutcome.Scheduled(
                        triggerAtMillis = nowMillis + interval,
                        usedFullScheduleMetadata = true,
                        scheduleTimeChanged = scheduleTimeChanged,
                        recoveredMainAlarmTime = authBaseMainTime,
                        appliedMetadata = FcmAuthoritativeSchedule(
                            days = authDays,
                            alarmDate = authBaseAlarmDate ?: "",
                            ringOn = authRingOn,
                            isTimezoneEnabled = authIsTzEnabled,
                            timezoneId = authTimezoneId,
                            targetAlarmTime = authTargetTime,
                            targetAlarmDate = authTargetDate,
                            mainAlarmTime = authBaseMainTime,
                            offsetMinutes = authOffsetMinutes,
                            isOffsetBefore = authOffsetBefore
                        )
                    )
                } else {
                    FcmRescheduleOutcome.ConfirmedNoOccurrence
                }
            }

            val baseHm = parseHourMinute(authBaseMainTime) ?: hourMinute
            val interval = computeZoneIntervalMillis(
                tz = localTimeZone,
                hour = baseHm.first,
                minute = baseHm.second,
                days = authDays,
                alarmDate = authBaseAlarmDate,
                ringOn = authRingOn,
                nowMillis = nowMillis,
                offsetMinutes = authOffsetMinutes,
                isOffsetBefore = authOffsetBefore
            )
            if (interval != null && interval > 0L) {
                val triggerAtMs = nowMillis + interval
                val parsedBaseDate = parseYearMonthDay(authBaseAlarmDate)
                val authHasRepeat = authDays.contains('1')
                val memberCacheDate = if (parsedBaseDate != null && (authRingOn == 1 || !authHasRepeat)) {
                    val shiftedMs = buildCandidateMillis(
                        tz = localTimeZone,
                        year = parsedBaseDate.first,
                        month = parsedBaseDate.second,
                        day = parsedBaseDate.third,
                        hour = baseHm.first,
                        minute = baseHm.second,
                        offsetMinutes = authOffsetMinutes,
                        isOffsetBefore = authOffsetBefore
                    )
                    SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
                        timeZone = localTimeZone
                    }.format(Date(shiftedMs))
                } else {
                    authBaseAlarmDate ?: ""
                }
                return FcmRescheduleOutcome.Scheduled(
                    triggerAtMillis = triggerAtMs,
                    usedFullScheduleMetadata = true,
                    scheduleTimeChanged = scheduleTimeChanged,
                    recoveredMainAlarmTime = authBaseMainTime,
                    appliedMetadata = FcmAuthoritativeSchedule(
                        days = authDays,
                        alarmDate = memberCacheDate,
                        ringOn = authRingOn,
                        isTimezoneEnabled = 0,
                        timezoneId = "",
                        targetAlarmTime = null,
                        targetAlarmDate = null,
                        mainAlarmTime = authBaseMainTime,
                        offsetMinutes = authOffsetMinutes,
                        isOffsetBefore = authOffsetBefore
                    )
                )
            }
            return FcmRescheduleOutcome.ConfirmedNoOccurrence
        }

        if (isMetadataLookupError) {
            return FcmRescheduleOutcome.RetryableLookupFailure
        }

        if (!hasScheduleMetadata) {
            val dailyInterval = computeZoneIntervalMillis(
                tz = localTimeZone,
                hour = hourMinute.first,
                minute = hourMinute.second,
                days = "0000000",
                alarmDate = null,
                ringOn = 0,
                nowMillis = nowMillis
            ) ?: return FcmRescheduleOutcome.NeedsFullRefresh
            if (dailyInterval <= 0L) {
                return FcmRescheduleOutcome.NeedsFullRefresh
            }
            return FcmRescheduleOutcome.Scheduled(
                triggerAtMillis = nowMillis + dailyInterval,
                usedFullScheduleMetadata = false,
                scheduleTimeChanged = scheduleTimeChanged
            )
        }

        val hasPayloadDate = !payloadAlarmDate.isNullOrBlank()
        val effectiveDate = payloadAlarmDate?.takeIf { it.isNotBlank() } ?: alarmDate
        val normalizedDays = if (days.length == 7) days else "0000000"
        val hasRepeatDays = normalizedDays.contains('1')
        val hasCachedDateOverride =
            parseYearMonthDay(alarmDate) != null || parseYearMonthDay(targetAlarmDate) != null

        // Do not combine a time-only push with an unconfirmed cached date override/Ring On flag.
        if (!hasPayloadDate && (hasCachedDateOverride || ringOn == 1)) {
            return FcmRescheduleOutcome.NeedsFullRefresh
        }

        fun noOccurrenceOutcome(): FcmRescheduleOutcome {
            return if (!hasPayloadDate && (hasCachedDateOverride || ringOn == 1 || !hasRepeatDays)) {
                FcmRescheduleOutcome.NeedsFullRefresh
            } else {
                FcmRescheduleOutcome.ConfirmedNoOccurrence
            }
        }

        if (offsetMinutes > 0) {
            val validPayloadMain = payloadMainAlarmTime?.takeIf { parseHourMinute(it) != null }
            val validCachedMain =
                if (!scheduleTimeChanged) mainAlarmTime?.takeIf { parseHourMinute(it) != null } else null
            val explicitMainTime = validPayloadMain ?: validCachedMain
            if (explicitMainTime != null) {
                val interval = computeNextOccurrenceIntervalMillis(
                    alarmTime = newAlarmTime,
                    days = days,
                    alarmDate = effectiveDate,
                    ringOn = ringOn,
                    isTimezoneEnabled = isTimezoneEnabled,
                    timezoneId = timezoneId,
                    targetAlarmTime = targetAlarmTime,
                    targetAlarmDate = targetAlarmDate,
                    nowMillis = nowMillis,
                    localTimeZone = localTimeZone,
                    mainAlarmTime = explicitMainTime,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                return if (interval != null && interval > 0L) {
                    FcmRescheduleOutcome.Scheduled(
                        triggerAtMillis = nowMillis + interval,
                        usedFullScheduleMetadata = true,
                        scheduleTimeChanged = scheduleTimeChanged,
                        recoveredMainAlarmTime = validPayloadMain
                    )
                } else {
                    noOccurrenceOutcome()
                }
            }

            if (!scheduleTimeChanged &&
                isTimezoneEnabled == 1 &&
                parseHourMinute(targetAlarmTime) != null
            ) {
                val interval = computeNextOccurrenceIntervalMillis(
                    alarmTime = newAlarmTime,
                    days = days,
                    alarmDate = effectiveDate,
                    ringOn = ringOn,
                    isTimezoneEnabled = isTimezoneEnabled,
                    timezoneId = timezoneId,
                    targetAlarmTime = targetAlarmTime,
                    targetAlarmDate = targetAlarmDate,
                    nowMillis = nowMillis,
                    localTimeZone = localTimeZone,
                    mainAlarmTime = null,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                return if (interval != null && interval > 0L) {
                    FcmRescheduleOutcome.Scheduled(
                        triggerAtMillis = nowMillis + interval,
                        usedFullScheduleMetadata = true,
                        scheduleTimeChanged = false
                    )
                } else {
                    noOccurrenceOutcome()
                }
            }

            if (isTimezoneEnabled == 0 &&
                offsetMinutes in 1 until 1440 &&
                ringOn == 0 &&
                hasRepeatDays &&
                !hasCachedDateOverride
            ) {
                val shiftedMinutes = hourMinute.first * 60 + hourMinute.second
                val signedOffset = if (isOffsetBefore) -offsetMinutes else offsetMinutes
                val baseTotalMinutes = Math.floorMod(shiftedMinutes - signedOffset, 1440)
                val recoveredBaseTime = String.format(
                    Locale.US,
                    "%02d:%02d",
                    baseTotalMinutes / 60,
                    baseTotalMinutes % 60
                )
                val interval = computeNextOccurrenceIntervalMillis(
                    alarmTime = newAlarmTime,
                    days = days,
                    alarmDate = null,
                    ringOn = 0,
                    isTimezoneEnabled = 0,
                    timezoneId = "",
                    targetAlarmTime = null,
                    targetAlarmDate = null,
                    nowMillis = nowMillis,
                    localTimeZone = localTimeZone,
                    mainAlarmTime = recoveredBaseTime,
                    offsetMinutes = offsetMinutes,
                    isOffsetBefore = isOffsetBefore
                )
                if (interval != null && interval > 0L) {
                    return FcmRescheduleOutcome.Scheduled(
                        triggerAtMillis = nowMillis + interval,
                        usedFullScheduleMetadata = true,
                        scheduleTimeChanged = scheduleTimeChanged,
                        recoveredMainAlarmTime = recoveredBaseTime
                    )
                }
            }
            // Non-zero member offset with timezone conversion or unrecoverable day shift:
            // mark resync pending without corrupting the weekday mask.
            return FcmRescheduleOutcome.NeedsFullRefresh
        }

        if (scheduleTimeChanged && isTimezoneEnabled == 1) {
            return FcmRescheduleOutcome.NeedsFullRefresh
        }

        val interval = computeNextOccurrenceIntervalMillis(
            alarmTime = newAlarmTime,
            days = days,
            alarmDate = effectiveDate,
            ringOn = ringOn,
            isTimezoneEnabled = if (scheduleTimeChanged) 0 else isTimezoneEnabled,
            timezoneId = if (scheduleTimeChanged) "" else timezoneId,
            targetAlarmTime = if (scheduleTimeChanged) null else targetAlarmTime,
            targetAlarmDate = if (scheduleTimeChanged) null else targetAlarmDate,
            nowMillis = nowMillis,
            localTimeZone = localTimeZone,
            mainAlarmTime = null,
            offsetMinutes = 0,
            isOffsetBefore = true
        )
        if (interval != null && interval > 0L) {
            return FcmRescheduleOutcome.Scheduled(
                triggerAtMillis = nowMillis + interval,
                usedFullScheduleMetadata = true,
                scheduleTimeChanged = scheduleTimeChanged,
                recoveredMainAlarmTime = if (scheduleTimeChanged) newAlarmTime else null
            )
        }
        return noOccurrenceOutcome()
    }

    fun resolveFcmRescheduleSchedule(
        context: Context,
        sharedPreferences: android.content.SharedPreferences,
        sharedAlarmId: String,
        newAlarmTime: String,
        nowMillis: Long = System.currentTimeMillis(),
        payloadAlarmDate: String? = null,
        payloadTriggerAtMs: Long? = null,
        payloadMainAlarmTime: String? = null,
        hasAuthoritativeSchedule: Boolean = false,
        payloadDays: String? = null,
        payloadRingOn: Int? = null,
        payloadIsTimezoneEnabled: Int? = null,
        payloadTimezoneId: String? = null,
        payloadTargetAlarmTime: String? = null,
        payloadTargetAlarmDate: String? = null,
        payloadOffsetMinutes: Int? = null,
        payloadIsOffsetBefore: Boolean? = null
    ): FcmRescheduleOutcome {
        val meta = loadSharedScheduleMetadata(context, sharedPreferences, sharedAlarmId)
        return computeFcmRescheduledTriggerAtMillis(
            newAlarmTime = newAlarmTime,
            previousCachedTime = meta.previousCachedTime,
            days = meta.days ?: "0000000",
            alarmDate = meta.alarmDate,
            ringOn = meta.ringOn,
            isTimezoneEnabled = meta.isTimezoneEnabled,
            timezoneId = meta.timezoneId,
            targetAlarmTime = meta.targetAlarmTime,
            targetAlarmDate = meta.targetAlarmDate,
            hasScheduleMetadata = meta.hasScheduleMetadata,
            nowMillis = nowMillis,
            mainAlarmTime = meta.mainAlarmTime,
            offsetMinutes = meta.offsetMinutes,
            isOffsetBefore = meta.isOffsetBefore,
            isMetadataLookupError = meta.metadataLookupFailed,
            payloadAlarmDate = payloadAlarmDate,
            payloadTriggerAtMs = payloadTriggerAtMs,
            payloadMainAlarmTime = payloadMainAlarmTime,
            hasAuthoritativeSchedule = hasAuthoritativeSchedule,
            payloadDays = payloadDays,
            payloadRingOn = payloadRingOn,
            payloadIsTimezoneEnabled = payloadIsTimezoneEnabled,
            payloadTimezoneId = payloadTimezoneId,
            payloadTargetAlarmTime = payloadTargetAlarmTime,
            payloadTargetAlarmDate = payloadTargetAlarmDate,
            payloadOffsetMinutes = payloadOffsetMinutes,
            payloadIsOffsetBefore = payloadIsOffsetBefore
        )
    }

    fun evaluateCacheUpdateAuthorization(
        previousActive: Boolean,
        previousId: String,
        previousTriggerAtMs: Long,
        previousSyncState: String,
        fcmRescheduledFlag: Boolean,
        hasNativeTimer: Boolean,
        incomingId: String,
        incomingTriggerAtMs: Long,
        previousScheduleVersion: Long = -1L,
        incomingScheduleVersion: Long? = null,
        previousHasScheduleMetadata: Boolean = false,
        previousScheduleMetadataKey: String? = null,
        incomingScheduleMetadataKey: String? = null
    ): CacheUpdateAuthorization {
        val effectiveSyncState = when {
            previousSyncState.isNotEmpty() -> previousSyncState
            fcmRescheduledFlag -> SYNC_STATE_FCM_ARMED
            else -> SYNC_STATE_NONE
        }
        if (previousActive &&
            effectiveSyncState == SYNC_STATE_FCM_ARMED &&
            hasNativeTimer &&
            previousTriggerAtMs > 0L
        ) {
            if (incomingId != previousId || incomingTriggerAtMs != previousTriggerAtMs) {
                return CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED
            }
            if (previousScheduleVersion > 0L) {
                if (incomingScheduleVersion == null ||
                    incomingScheduleVersion <= 0L ||
                    incomingScheduleVersion != previousScheduleVersion
                ) {
                    return CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED
                }
            }
            if (previousHasScheduleMetadata &&
                previousScheduleMetadataKey != null &&
                incomingScheduleMetadataKey != null &&
                incomingScheduleMetadataKey != previousScheduleMetadataKey
            ) {
                return CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED
            }
            return CacheUpdateAuthorization.ALLOW_METADATA_ENRICH_KEEP_FCM
        }
        return CacheUpdateAuthorization.ALLOW_UPDATE
    }

    fun computeNativeSharedResyncStatus(
        syncState: String,
        fcmRescheduledFlag: Boolean,
        hasActiveCache: Boolean,
        cachedAlarmId: String,
        cachedTriggerAtMs: Long,
        expectedAlarmId: String?,
        expectedTriggerAtMs: Long?,
        hasNativeTimer: Boolean,
        inMemoryAlarmId: String,
        inMemoryAlarmType: String,
        inMemoryTriggerAtMs: Long,
        fcmArmGeneration: Long = 0L,
        authoritativeFetchFcmArmGen: Long? = null,
        armedFetchWatermarkForAlarm: Long? = null,
        activeArmedFetchGen: Long = 0L,
        lastClearFetchGen: Long = 0L,
        authoritativeFetchGeneration: Long? = null,
        cachedScheduleVersion: Long = -1L,
        incomingScheduleVersion: Long? = null
    ): NativeSharedSyncStatus {
        val effectiveSyncState = when {
            syncState.isNotEmpty() -> syncState
            fcmRescheduledFlag -> SYNC_STATE_FCM_ARMED
            else -> SYNC_STATE_NONE
        }
        if (authoritativeFetchGeneration != null && authoritativeFetchGeneration > 0L) {
            if (hasNativeTimer &&
                hasActiveCache &&
                !expectedAlarmId.isNullOrEmpty() &&
                expectedAlarmId == cachedAlarmId &&
                armedFetchWatermarkForAlarm != null &&
                armedFetchWatermarkForAlarm > 0L &&
                authoritativeFetchGeneration < armedFetchWatermarkForAlarm
            ) {
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
            if (hasNativeTimer &&
                hasActiveCache &&
                activeArmedFetchGen > 0L &&
                authoritativeFetchGeneration < activeArmedFetchGen
            ) {
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
            if (lastClearFetchGen > 0L &&
                authoritativeFetchGeneration < lastClearFetchGen
            ) {
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
        }
        if (!hasNativeTimer) {
            return NativeSharedSyncStatus.MISSING_NATIVE_TIMER
        }
        if (hasActiveCache && effectiveSyncState == SYNC_STATE_FCM_ARMED) {
            val matchesId = expectedAlarmId.isNullOrEmpty() || expectedAlarmId == cachedAlarmId
            val matchesTrigger = expectedTriggerAtMs == null ||
                expectedTriggerAtMs <= 0L ||
                cachedTriggerAtMs <= 0L ||
                expectedTriggerAtMs == cachedTriggerAtMs
            val hasStrictVersionOrder = matchesId &&
                cachedScheduleVersion > 0L &&
                incomingScheduleVersion != null &&
                incomingScheduleVersion > 0L
            if (hasStrictVersionOrder && incomingScheduleVersion!! < cachedScheduleVersion) {
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
            val isStrictlyNewerVersion =
                hasStrictVersionOrder && incomingScheduleVersion!! > cachedScheduleVersion
            if (authoritativeFetchFcmArmGen != null &&
                authoritativeFetchFcmArmGen < fcmArmGeneration &&
                !isStrictlyNewerVersion
            ) {
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
            if (cachedTriggerAtMs > 0L && (!matchesId || !matchesTrigger)) {
                if ((authoritativeFetchFcmArmGen != null &&
                        authoritativeFetchFcmArmGen >= fcmArmGeneration) ||
                    isStrictlyNewerVersion
                ) {
                    return NativeSharedSyncStatus.NEEDS_FULL_RESYNC
                }
                return NativeSharedSyncStatus.NEWER_NATIVE_SCHEDULE
            }
            return NativeSharedSyncStatus.NEEDS_FULL_RESYNC
        }
        if (effectiveSyncState == SYNC_STATE_NEEDS_FULL_REFRESH ||
            effectiveSyncState == SYNC_STATE_CACHE_UPDATED ||
            fcmRescheduledFlag
        ) {
            return NativeSharedSyncStatus.NEEDS_FULL_RESYNC
        }
        val inMemoryMatches = inMemoryAlarmType == "shared" &&
            (expectedAlarmId.isNullOrEmpty() || expectedAlarmId == inMemoryAlarmId) &&
            (expectedTriggerAtMs == null || expectedTriggerAtMs <= 0L || expectedTriggerAtMs == inMemoryTriggerAtMs)
        if (!inMemoryMatches) {
            return NativeSharedSyncStatus.MISSING_NATIVE_TIMER
        }
        if (hasActiveCache) {
            val cacheMatchesId = expectedAlarmId.isNullOrEmpty() || expectedAlarmId == cachedAlarmId
            val cacheMatchesTrigger = expectedTriggerAtMs == null ||
                expectedTriggerAtMs <= 0L ||
                cachedTriggerAtMs == expectedTriggerAtMs
            if (!cacheMatchesId || !cacheMatchesTrigger) {
                return NativeSharedSyncStatus.MISSING_NATIVE_TIMER
            }
        }
        return NativeSharedSyncStatus.IN_SYNC
    }

    fun evaluateNativeSharedResync(
        sharedPreferences: android.content.SharedPreferences,
        expectedAlarmId: String?,
        expectedTriggerAtMs: Long?,
        hasNativeTimer: Boolean,
        inMemoryAlarmId: String = "",
        inMemoryAlarmType: String = "",
        inMemoryTriggerAtMs: Long = 0L,
        authoritativeFetchFcmArmGen: Long? = null,
        authoritativeFetchGeneration: Long? = null,
        incomingScheduleVersion: Long? = null
    ): NativeSharedResyncEvaluation {
        synchronized(sharedCacheLock) {
            val hasActiveCache =
                sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
            val cachedId = sharedPreferences.getString("flutter.shared_alarm_id", "") ?: ""
            val cachedTrigger =
                sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
            val fcmRescheduled =
                sharedPreferences.getBoolean(PREF_SHARED_ALARM_FCM_RESCHEDULED, false)
            val syncState =
                sharedPreferences.getString(PREF_SHARED_ALARM_NATIVE_SYNC_STATE, "") ?: ""
            val cacheGeneration =
                sharedPreferences.getLong(PREF_SHARED_ALARM_CACHE_GENERATION, 0L)
            val fcmArmGeneration =
                sharedPreferences.getLong(PREF_SHARED_ALARM_FCM_ARM_GENERATION, 0L)
            val cachedScheduleVersion =
                sharedPreferences.getLong(PREF_SHARED_ALARM_SCHEDULE_REVISION, -1L)
            val armedFetchWatermark = if (!expectedAlarmId.isNullOrEmpty()) {
                readAlarmFetchWatermark(sharedPreferences, expectedAlarmId)
            } else {
                null
            }
            val activeArmedFetchGen =
                sharedPreferences.getLong(PREF_SHARED_ALARM_ARMED_FETCH_GEN, 0L)
            val lastClearFetchGen =
                sharedPreferences.getLong(PREF_SHARED_ALARM_LAST_CLEAR_FETCH_GEN, 0L)
            val status = computeNativeSharedResyncStatus(
                syncState = syncState,
                fcmRescheduledFlag = fcmRescheduled,
                hasActiveCache = hasActiveCache,
                cachedAlarmId = cachedId,
                cachedTriggerAtMs = cachedTrigger,
                expectedAlarmId = expectedAlarmId,
                expectedTriggerAtMs = expectedTriggerAtMs,
                hasNativeTimer = hasNativeTimer,
                inMemoryAlarmId = inMemoryAlarmId,
                inMemoryAlarmType = inMemoryAlarmType,
                inMemoryTriggerAtMs = inMemoryTriggerAtMs,
                fcmArmGeneration = fcmArmGeneration,
                authoritativeFetchFcmArmGen = authoritativeFetchFcmArmGen,
                armedFetchWatermarkForAlarm = armedFetchWatermark,
                activeArmedFetchGen = activeArmedFetchGen,
                lastClearFetchGen = lastClearFetchGen,
                authoritativeFetchGeneration = authoritativeFetchGeneration,
                cachedScheduleVersion = cachedScheduleVersion,
                incomingScheduleVersion = incomingScheduleVersion
            )
            return NativeSharedResyncEvaluation(
                status = status,
                cachedAlarmId = cachedId,
                cachedTriggerAtMs = cachedTrigger,
                cacheGeneration = cacheGeneration,
                fcmArmGeneration = fcmArmGeneration
            )
        }
    }

    fun hasPendingNativeSharedResync(
        sharedPreferences: android.content.SharedPreferences,
        expectedAlarmId: String?,
        expectedTriggerAtMs: Long?
    ): Boolean {
        return evaluateNativeSharedResync(
            sharedPreferences = sharedPreferences,
            expectedAlarmId = expectedAlarmId,
            expectedTriggerAtMs = expectedTriggerAtMs,
            hasNativeTimer = true,
            inMemoryAlarmId = expectedAlarmId ?: "",
            inMemoryAlarmType = "shared",
            inMemoryTriggerAtMs = expectedTriggerAtMs ?: 0L
        ).needsResync
    }

    fun resolveSharedAlarmSchedule(
        context: Context,
        sharedPreferences: android.content.SharedPreferences,
        sharedAlarmId: String,
        fallbackAlarmTime: String,
        nowMillis: Long = System.currentTimeMillis(),
        persistTriggerUpdate: Boolean = true
    ): SharedBootSchedule {
        val meta = loadSharedScheduleMetadata(context, sharedPreferences, sharedAlarmId)

        val schedule = computeSharedAlarmBootSchedule(
            triggerAtMs = meta.triggerAtMs,
            nowMillis = nowMillis,
            fallbackAlarmTime = fallbackAlarmTime,
            days = meta.days ?: "0000000",
            alarmDate = meta.alarmDate,
            ringOn = meta.ringOn,
            isTimezoneEnabled = meta.isTimezoneEnabled,
            timezoneId = meta.timezoneId,
            targetAlarmTime = meta.targetAlarmTime,
            targetAlarmDate = meta.targetAlarmDate,
            hasScheduleMetadata = meta.hasScheduleMetadata,
            isMetadataLookupError = meta.metadataLookupFailed,
            mainAlarmTime = meta.mainAlarmTime,
            offsetMinutes = meta.offsetMinutes,
            isOffsetBefore = meta.isOffsetBefore
        )

        if (persistTriggerUpdate && schedule.shouldPersistTriggerAtMs && schedule.scheduledTriggerAtMs > 0L) {
            val formattedTime = SimpleDateFormat("HH:mm", Locale.getDefault())
                .format(Date(schedule.scheduledTriggerAtMs))
            synchronized(sharedCacheLock) {
                val currentActive =
                    sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
                val currentId = sharedPreferences.getString("flutter.shared_alarm_id", "") ?: ""
                val currentTime = sharedPreferences.getString("flutter.shared_alarm_time", null)
                val currentTrigger =
                    sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
                if (currentActive &&
                    currentId == sharedAlarmId &&
                    currentTime == fallbackAlarmTime &&
                    currentTrigger == meta.triggerAtMs
                ) {
                    val editor = sharedPreferences.edit()
                    editor.putLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, schedule.scheduledTriggerAtMs)
                    editor.putString("flutter.shared_alarm_time", formattedTime)
                    bumpSharedCacheGeneration(sharedPreferences, editor)
                    editor.apply()
                }
            }
        }
        return schedule
    }

    fun resolveSharedAlarmInterval(
        sharedPreferences: android.content.SharedPreferences,
        fallbackAlarmTime: String,
        nowMillis: Long = System.currentTimeMillis()
    ): Long {
        val triggerAtMs = sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
        val days = sharedPreferences.getString(PREF_SHARED_ALARM_DAYS, null)
        val alarmDate = sharedPreferences.getString(PREF_SHARED_ALARM_DATE, null)
        val ringOn = if (sharedPreferences.getBoolean(PREF_SHARED_ALARM_RING_ON, false)) 1 else 0
        val isTimezoneEnabled =
            if (sharedPreferences.getBoolean(PREF_SHARED_ALARM_IS_TZ_ENABLED, false)) 1 else 0
        val timezoneId = sharedPreferences.getString(PREF_SHARED_ALARM_TZ_ID, "") ?: ""
        val targetAlarmTime = sharedPreferences.getString(PREF_SHARED_ALARM_TARGET_TIME, null)
        val targetAlarmDate = sharedPreferences.getString(PREF_SHARED_ALARM_TARGET_DATE, null)
        val mainAlarmTime = sharedPreferences.getString(PREF_SHARED_ALARM_MAIN_TIME, null)
        val offsetMinutes = sharedPreferences.getInt(PREF_SHARED_ALARM_OFFSET_MINUTES, 0)
        val isOffsetBefore =
            sharedPreferences.getBoolean(PREF_SHARED_ALARM_OFFSET_BEFORE, true)
        return computeSharedAlarmBootSchedule(
            triggerAtMs = triggerAtMs,
            nowMillis = nowMillis,
            fallbackAlarmTime = fallbackAlarmTime,
            days = days ?: "0000000",
            alarmDate = alarmDate,
            ringOn = ringOn,
            isTimezoneEnabled = isTimezoneEnabled,
            timezoneId = timezoneId,
            targetAlarmTime = targetAlarmTime,
            targetAlarmDate = targetAlarmDate,
            hasScheduleMetadata = days != null && days.length == 7,
            mainAlarmTime = mainAlarmTime,
            offsetMinutes = offsetMinutes,
            isOffsetBefore = isOffsetBefore
        ).intervalToAlarm
    }

    fun calculateDailyTimeInterval(alarmTime: String): Long {
        return try {
            val parts = alarmTime.split(":")
            if (parts.size != 2) return -1L
            val hour = parts[0].trim().toInt()
            val minute = parts[1].trim().toInt()
            val calendar = Calendar.getInstance()
            val now = Calendar.getInstance()
            calendar.set(Calendar.HOUR_OF_DAY, hour)
            calendar.set(Calendar.MINUTE, minute)
            calendar.set(Calendar.SECOND, 0)
            calendar.set(Calendar.MILLISECOND, 0)
            if (calendar.before(now)) {
                calendar.add(Calendar.DAY_OF_MONTH, 1)
            }
            calendar.timeInMillis - now.timeInMillis
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error parsing fallback alarm time $alarmTime: ${e.message}")
            -1L
        }
    }

    fun clearSharedAlarmCacheKeys(
        context: Context,
        expectedAlarmId: String? = null,
        expectedTriggerAtMs: Long? = null,
        expectedCacheGeneration: Long? = null,
        authoritativeFetchGeneration: Long? = null,
        expectedScheduleVersion: Long? = null
    ): Boolean {
        val sharedPreferences =
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        return clearSharedAlarmCacheKeysFromPrefs(
            sharedPreferences = sharedPreferences,
            expectedAlarmId = expectedAlarmId,
            expectedTriggerAtMs = expectedTriggerAtMs,
            expectedCacheGeneration = expectedCacheGeneration,
            authoritativeFetchGeneration = authoritativeFetchGeneration,
            expectedScheduleVersion = expectedScheduleVersion
        )
    }

    private fun logDebug(message: String) {
        try {
            Log.d("AlarmUtils", message)
        } catch (_: RuntimeException) {
            // Ignored when running plain JVM unit tests without Robolectric Log shadows.
        }
    }

    internal fun clearSharedAlarmCacheKeysFromPrefs(
        sharedPreferences: android.content.SharedPreferences,
        expectedAlarmId: String? = null,
        expectedTriggerAtMs: Long? = null,
        expectedCacheGeneration: Long? = null,
        authoritativeFetchGeneration: Long? = null,
        expectedScheduleVersion: Long? = null
    ): Boolean {
        synchronized(sharedCacheLock) {
            if (expectedCacheGeneration != null) {
                val currentGen =
                    sharedPreferences.getLong(PREF_SHARED_ALARM_CACHE_GENERATION, 0L)
                if (currentGen != expectedCacheGeneration) {
                    logDebug(
                        "Skipping shared alarm cache clear; expected cacheGen=$expectedCacheGeneration, current=$currentGen"
                    )
                    return false
                }
            }
            val cachedId = sharedPreferences.getString("flutter.shared_alarm_id", "") ?: ""
            if (!expectedAlarmId.isNullOrEmpty() && cachedId.isNotEmpty() && cachedId != expectedAlarmId) {
                logDebug("Skipping shared alarm cache clear for $expectedAlarmId; cache holds $cachedId")
                return false
            }
            val cachedScheduleVersion =
                sharedPreferences.getLong(PREF_SHARED_ALARM_SCHEDULE_REVISION, -1L)
            if (cachedScheduleVersion > 0L &&
                expectedScheduleVersion != null &&
                expectedScheduleVersion > 0L &&
                expectedScheduleVersion < cachedScheduleVersion
            ) {
                logDebug(
                    "Skipping shared alarm cache clear for $expectedAlarmId; expected version=$expectedScheduleVersion, cache holds $cachedScheduleVersion"
                )
                return false
            }
            if (expectedTriggerAtMs != null && expectedTriggerAtMs > 0L) {
                val cachedTrigger =
                    sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
                if (cachedTrigger > 0L && cachedTrigger != expectedTriggerAtMs) {
                    logDebug(
                        "Skipping shared alarm cache clear for $expectedAlarmId; expected trigger=$expectedTriggerAtMs, cache holds $cachedTrigger"
                    )
                    return false
                }
            }
            val editor = sharedPreferences.edit()
            editor.putBoolean("flutter.has_active_shared_alarm", false)
            editor.remove("flutter.shared_alarm_time")
            editor.remove("flutter.shared_alarm_id")
            editor.remove(PREF_SHARED_ALARM_TRIGGER_AT_MS)
            editor.remove(PREF_SHARED_ALARM_DAYS)
            editor.remove(PREF_SHARED_ALARM_DATE)
            editor.remove(PREF_SHARED_ALARM_RING_ON)
            editor.remove(PREF_SHARED_ALARM_IS_TZ_ENABLED)
            editor.remove(PREF_SHARED_ALARM_TZ_ID)
            editor.remove(PREF_SHARED_ALARM_TARGET_TIME)
            editor.remove(PREF_SHARED_ALARM_TARGET_DATE)
            editor.remove(PREF_SHARED_ALARM_MAIN_TIME)
            editor.remove(PREF_SHARED_ALARM_OFFSET_MINUTES)
            editor.remove(PREF_SHARED_ALARM_OFFSET_BEFORE)
            editor.remove(PREF_SHARED_ALARM_FCM_RESCHEDULED)
            editor.remove(PREF_SHARED_ALARM_NATIVE_SYNC_STATE)
            editor.remove(PREF_SHARED_ALARM_FCM_ARMED_AT_MS)
            editor.remove(PREF_SHARED_ALARM_ARMED_FETCH_GEN)
            editor.remove(PREF_SHARED_ALARM_SCHEDULE_REVISION)
            editor.remove(PREF_SHARED_ALARM_USER_ID)
            editor.remove("flutter.shared_alarm_activity")
            editor.remove("flutter.shared_alarm_location")
            editor.remove("flutter.shared_alarm_location_data")
            editor.remove("flutter.shared_alarm_location_condition")
            editor.remove("flutter.shared_alarm_weather")
            editor.remove("flutter.shared_alarm_weather_types")
            editor.remove("flutter.shared_alarm_weather_condition")
            val targetIdForReset = expectedAlarmId?.takeIf { it.isNotEmpty() } ?: cachedId
            if (authoritativeFetchGeneration != null && authoritativeFetchGeneration > 0L) {
                val prevClearGen =
                    sharedPreferences.getLong(PREF_SHARED_ALARM_LAST_CLEAR_FETCH_GEN, 0L)
                if (authoritativeFetchGeneration > prevClearGen) {
                    editor.putLong(PREF_SHARED_ALARM_LAST_CLEAR_FETCH_GEN, authoritativeFetchGeneration)
                }
                if (targetIdForReset.isNotEmpty()) {
                    writeAlarmFetchWatermark(
                        sharedPreferences,
                        editor,
                        targetIdForReset,
                        authoritativeFetchGeneration
                    )
                }
            } else if (targetIdForReset.isNotEmpty()) {
                removeAlarmFetchWatermark(sharedPreferences, editor, targetIdForReset)
            }
            bumpSharedCacheGeneration(sharedPreferences, editor)
            editor.apply()
            return true
        }
    }

    fun recordIgnoredAlarmOccurrence(
        context: Context,
        alarmID: String,
        isSharedAlarm: Boolean,
        scheduledTriggerAtMs: Long = -1L
    ): Boolean {
        if (alarmID.isEmpty()) return false
        return try {
            val persisted = synchronized(pendingIgnoredLock) {
                val sharedPreferences =
                    context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val existingRaw = sharedPreferences.getString(PREF_PENDING_IGNORED_ALARMS, "[]") ?: "[]"
                val array = try {
                    JSONArray(existingRaw)
                } catch (_: Exception) {
                    JSONArray()
                }
                var alreadyQueued = false
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    if (obj.optString("alarmID") == alarmID &&
                        obj.optBoolean("isSharedAlarm") == isSharedAlarm &&
                        obj.optLong("scheduledTriggerAtMs", -1L) == scheduledTriggerAtMs
                    ) {
                        alreadyQueued = true
                        break
                    }
                }
                if (alreadyQueued) {
                    true
                } else {
                    val entry = JSONObject().apply {
                        put("alarmID", alarmID)
                        put("isSharedAlarm", isSharedAlarm)
                        put("scheduledTriggerAtMs", scheduledTriggerAtMs)
                        put("ignoredAtMs", System.currentTimeMillis())
                    }
                    array.put(entry)
                    sharedPreferences.edit()
                        .putString(PREF_PENDING_IGNORED_ALARMS, array.toString())
                        .commit()
                }
            }
            if (persisted) {
                MainActivity.notifyAlarmIgnoredInBackground(
                    alarmID = alarmID,
                    isSharedAlarm = isSharedAlarm,
                    scheduledTriggerAtMs = scheduledTriggerAtMs
                )
            }
            persisted
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Failed recording ignored alarm $alarmID: ${e.message}")
            false
        }
    }

    fun getPendingIgnoredAlarms(context: Context): List<Map<String, Any>> {
        val raw = synchronized(pendingIgnoredLock) {
            val sharedPreferences =
                context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            sharedPreferences.getString(PREF_PENDING_IGNORED_ALARMS, null)
        } ?: return emptyList()
        val result = mutableListOf<Map<String, Any>>()
        try {
            val array = JSONArray(raw)
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                result.add(
                    mapOf(
                        "alarmID" to obj.optString("alarmID", ""),
                        "isSharedAlarm" to obj.optBoolean("isSharedAlarm", false),
                        "scheduledTriggerAtMs" to obj.optLong("scheduledTriggerAtMs", -1L)
                    )
                )
            }
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error parsing pending ignored alarms: ${e.message}")
        }
        return result
    }

    fun acknowledgePendingIgnoredAlarm(
        context: Context,
        alarmID: String,
        isSharedAlarm: Boolean,
        scheduledTriggerAtMs: Long
    ): Boolean {
        return try {
            synchronized(pendingIgnoredLock) {
                val sharedPreferences =
                    context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val raw = sharedPreferences.getString(PREF_PENDING_IGNORED_ALARMS, null) ?: return false
                val array = JSONArray(raw)
                val kept = JSONArray()
                var removed = false
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val matches = obj.optString("alarmID", "") == alarmID &&
                        obj.optBoolean("isSharedAlarm", false) == isSharedAlarm &&
                        obj.optLong("scheduledTriggerAtMs", -1L) == scheduledTriggerAtMs
                    if (matches && !removed) {
                        removed = true
                        continue
                    }
                    kept.put(obj)
                }
                if (removed) {
                    val editor = sharedPreferences.edit()
                    if (kept.length() == 0) {
                        editor.remove(PREF_PENDING_IGNORED_ALARMS)
                    } else {
                        editor.putString(PREF_PENDING_IGNORED_ALARMS, kept.toString())
                    }
                    editor.commit()
                }
                removed
            }
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error acknowledging pending ignored alarm $alarmID: ${e.message}")
            false
        }
    }

    fun drainPendingIgnoredAlarms(context: Context): List<Map<String, Any>> {
        return getPendingIgnoredAlarms(context)
    }

    internal fun executeAlarmRegistration(
        register: () -> Unit,
        onRegisteredAction: () -> Unit = {},
        onRegisteredDiagnostic: () -> Unit = {},
        onFailureDiagnostic: (Exception) -> Unit = {}
    ): Boolean {
        try {
            register()
        } catch (e: Exception) {
            try {
                onFailureDiagnostic(e)
            } catch (_: Exception) {
            }
            return false
        }
        try {
            onRegisteredAction()
        } catch (e: Exception) {
            logDebug("Post-registration action failed: ${e.message}")
        }
        try {
            onRegisteredDiagnostic()
        } catch (_: Exception) {
        }
        return true
    }

    @SuppressLint("ScheduleExactAlarm")
    fun scheduleAlarm(
        context: Context,
        intervalToAlarm: Long,
        isActivity: Int,
        isLocation: Int,
        location: String,
        locationConditionType: Int,
        isWeather: Int,
        weatherTypes: String,
        weatherConditionType: Int,
        isShared: Boolean = false,
        alarmID: String = "",
        smartControlCombinationType: Int = 0,
        scheduledTriggerAtMsOverride: Long? = null,
        fireAtMillisOverride: Long? = null
    ): Boolean {
        val alarmType = if (isShared) "shared" else "local"
        val logdbHelper = LogDatabaseHelper(context)

        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val triggerAtMillis =
            fireAtMillisOverride?.takeIf { it > 0L }
                ?: (System.currentTimeMillis() + intervalToAlarm)
        val effectiveScheduledTriggerAtMs =
            scheduledTriggerAtMsOverride?.takeIf { it > 0L } ?: triggerAtMillis

        val intent = Intent(context, AlarmReceiver::class.java).apply {
            putExtra("isActivity", isActivity)
            putExtra("isLocation", isLocation)
            putExtra("location", location)
            putExtra("locationConditionType", locationConditionType)
            putExtra("isWeather", isWeather)
            putExtra("weatherTypes", weatherTypes)
            putExtra("weatherConditionType", weatherConditionType)
            putExtra("smartControlCombinationType", smartControlCombinationType)
            if (isShared) {
                putExtra("isSharedAlarm", true)
            }
            if (alarmID.isNotEmpty()) {
                putExtra("alarmID", alarmID)
            }
            putExtra("scheduledTriggerAtMs", effectiveScheduledTriggerAtMs)
        }

        val requestCode = if (isShared) {
            MainActivity.REQUEST_CODE_SHARED_ALARM
        } else {
            MainActivity.REQUEST_CODE_LOCAL_ALARM
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
            val secErr = SecurityException("SCHEDULE_EXACT_ALARM permission not granted")
            try {
                Log.e("AlarmUtils", "Error scheduling $alarmType alarm: ${secErr.message}")
                logdbHelper.insertLog(
                    "Failed to schedule ${alarmType.uppercase()} ALARM - Error: ${secErr.message}",
                    status = LogDatabaseHelper.Status.ERROR,
                    type = LogDatabaseHelper.LogType.NORMAL,
                    hasRung = 0,
                    alarmID = alarmID
                )
                logdbHelper.insertLog(
                    "System error during $alarmType alarm scheduling: ${secErr.message}",
                    status = LogDatabaseHelper.Status.ERROR,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0,
                    alarmID = alarmID
                )
            } catch (_: Exception) {
            }
            return false
        }

        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )

        return executeAlarmRegistration(
            register = {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pendingIntent
                    )
                } else {
                    alarmManager.setExact(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pendingIntent
                    )
                }
            },
            onRegisteredAction = {
                if (isActivity == 1) {
                    scheduleActivityMonitoring(context, alarmManager, isShared, triggerAtMillis)
                }
            },
            onRegisteredDiagnostic = {
                Log.d(
                    "AlarmUtils",
                    "Scheduling $alarmType alarm for ${Date(triggerAtMillis)} with ID: $alarmID (requestCode=$requestCode)"
                )
                val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())
                val alarmTime = timeFormat.format(Date(triggerAtMillis))
                val detailedMessage = buildDetailedAlarmScheduleMessage(
                    alarmTime, alarmType, alarmID, isActivity, isLocation,
                    locationConditionType, location, isWeather, weatherConditionType, weatherTypes
                )
                logdbHelper.insertLog(
                    detailedMessage,
                    status = LogDatabaseHelper.Status.SUCCESS,
                    type = LogDatabaseHelper.LogType.NORMAL,
                    hasRung = 0,
                    alarmID = alarmID
                )
                logdbHelper.insertLog(
                    "System scheduled $alarmType alarm with request code $requestCode",
                    status = LogDatabaseHelper.Status.SUCCESS,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0,
                    alarmID = alarmID
                )
            },
            onFailureDiagnostic = { e ->
                Log.e("AlarmUtils", "Error scheduling $alarmType alarm: ${e.message}")
                logdbHelper.insertLog(
                    "Failed to schedule ${alarmType.uppercase()} ALARM - Error: ${e.message}",
                    status = LogDatabaseHelper.Status.ERROR,
                    type = LogDatabaseHelper.LogType.NORMAL,
                    hasRung = 0,
                    alarmID = alarmID
                )
                logdbHelper.insertLog(
                    "System error during $alarmType alarm scheduling: ${e.message}",
                    status = LogDatabaseHelper.Status.ERROR,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0,
                    alarmID = alarmID
                )
            }
        )
    }

    fun cancelAlarmById(context: Context, alarmID: String, isShared: Boolean) {
        val logdbHelper = LogDatabaseHelper(context)
        val alarmType = if (isShared) "shared" else "local"
        
        try {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(context, AlarmReceiver::class.java)
            
            val requestCode = if (isShared) 
                MainActivity.REQUEST_CODE_SHARED_ALARM 
            else 
                MainActivity.REQUEST_CODE_LOCAL_ALARM
            
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
            
            Log.d("AlarmUtils", "Canceled $alarmType alarm with ID: $alarmID")
            
            // Main detailed cancellation log (NORMAL - always visible)
            val detailedMessage = "CANCELLED ${alarmType.uppercase()} ALARM - ID: $alarmID, Type: ${alarmType.uppercase()}, Status: System cancelled"
            logdbHelper.insertLog(
                detailedMessage,
                status = LogDatabaseHelper.Status.WARNING,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 0,
                alarmID = alarmID
            )
            
            // Developer log (DEV - only in developer mode)
            logdbHelper.insertLog(
                "System cancelled $alarmType alarm using request code $requestCode",
                status = LogDatabaseHelper.Status.WARNING,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0,
                alarmID = alarmID
            )
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error canceling alarm with ID $alarmID: ${e.message}")
            
            // Main error log (NORMAL - always visible)
            logdbHelper.insertLog(
                "Failed to cancel ${alarmType.uppercase()} ALARM - ID: $alarmID, Error: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 0,
                alarmID = alarmID
            )
            
            // Developer error log (DEV - only in developer mode)
            logdbHelper.insertLog(
                "System error during $alarmType alarm cancellation: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0,
                alarmID = alarmID
            )
        }
    }

    private fun scheduleActivityMonitoring(
        context: Context,
        alarmManager: AlarmManager,
        isShared: Boolean,
        triggerAtMillis: Long
    ) {
        val logdbHelper = LogDatabaseHelper(context)
        try {
            val activityCheckIntent = Intent(context, ScreenMonitorService::class.java).apply {
                if (isShared) {
                    putExtra("isSharedAlarm", true)
                }
            }
            
            val requestCode = if (isShared) 
                MainActivity.REQUEST_CODE_SHARED_ACTIVITY 
            else 
                MainActivity.REQUEST_CODE_LOCAL_ACTIVITY
            
            val pendingActivityCheckIntent = PendingIntent.getService(
                context,
                requestCode,
                activityCheckIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            
            val activityCheckTime = triggerAtMillis - (15 * 60 * 1000)
            
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    activityCheckTime,
                    pendingActivityCheckIntent
                )
            } else {
                alarmManager.setExact(
                    AlarmManager.RTC_WAKEUP,
                    activityCheckTime,
                    pendingActivityCheckIntent
                )
            }
            
            val alarmType = if (isShared) "shared" else "local"
            Log.d("AlarmUtils", "Activity monitoring for $alarmType alarm scheduled for ${Date(activityCheckTime)}")
            
            // Log activity monitoring scheduling (DEV only)
            try {
                logdbHelper.insertLog(
                    "Activity monitoring scheduled for $alarmType alarm (15 min before trigger)",
                    status = LogDatabaseHelper.Status.SUCCESS,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0
                )
            } catch (logErr: Exception) {
                Log.w("AlarmUtils", "Failed logging activity monitoring success: ${logErr.message}")
            }
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error scheduling activity monitoring: ${e.message}")
            try {
                logdbHelper.insertLog(
                    "Failed to schedule activity monitoring: ${e.message}",
                    status = LogDatabaseHelper.Status.ERROR,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0
                )
            } catch (logErr: Exception) {
                Log.w("AlarmUtils", "Failed logging activity monitoring error: ${logErr.message}")
            }
        }
    }
    
    private fun buildDetailedAlarmScheduleMessage(
        alarmTime: String,
        alarmType: String,
        alarmID: String,
        isActivity: Int,
        isLocation: Int,
        locationConditionType: Int,
        location: String,
        isWeather: Int,
        weatherConditionType: Int,
        weatherTypes: String
    ): String {
        val conditions = mutableListOf<String>()
        
        // Activity condition
        if (isActivity == 1) {
            conditions.add("Activity Monitoring: ENABLED")
        } else {
            conditions.add("Activity Monitoring: OFF")
        }
        
        // Location condition
        if (isLocation == 1) {
            val locCondition = when (locationConditionType) {
                1 -> "Ring when AT location"
                2 -> "Cancel when AT location"
                3 -> "Ring when AWAY from location"
                4 -> "Cancel when AWAY from location"
                else -> "Unknown location condition"
            }
            conditions.add("Location: $locCondition ($location)")
        } else {
            conditions.add("Location: OFF")
        }
        
        // Weather condition
        if (isWeather == 1) {
            val weatherCondition = when (weatherConditionType) {
                1 -> "Ring when weather matches"
                2 -> "Cancel when weather matches"
                3 -> "Ring when weather different"
                4 -> "Cancel when weather different"
                else -> "Unknown weather condition"
            }
            conditions.add("Weather: $weatherCondition ($weatherTypes)")
        } else {
            conditions.add("Weather: OFF")
        }
        
        return "SCHEDULED ${alarmType.uppercase()} ALARM - Time: $alarmTime, ID: $alarmID, Type: ${alarmType.uppercase()}, Conditions: [${conditions.joinToString(", ")}]"
    }
} 