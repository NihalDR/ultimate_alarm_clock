package com.ccextractor.ultimate_alarm_clock

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.util.Log
import android.app.AlarmManager
import android.app.PendingIntent
import java.text.SimpleDateFormat
import java.time.Duration
import java.time.LocalTime
import java.util.*
import java.util.concurrent.TimeUnit


fun getLatestAlarm(
    db: SQLiteDatabase,
    @Suppress("UNUSED_PARAMETER") wantNextAlarm: Boolean,
    profile: String,
    context: Context
): Map<String, Any>? {
    val now = Calendar.getInstance()
    val currentDay = now.get(Calendar.DAY_OF_WEEK) - 1
    val currentTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(now.time)
    Log.d("LocalAlarm", "Current day: $currentDay, Current time: $currentTime")

    // Initialize DatabaseHelper
    val logdbHelper = LogDatabaseHelper(context)

    val cursor = db.rawQuery(
        """
        SELECT * FROM alarms
        WHERE isEnabled = 1 
        AND (profile = ? OR ringOn = 1)
        """, arrayOf(profile)
    )
    
    Log.d("LocalAlarm", "Found ${cursor.count} enabled alarms in database")

    return if (cursor.count > 0) {
        // Parse the cursor into an AlarmModel object
        cursor.moveToFirst()
        var intervaltoAlarm = Long.MAX_VALUE
        var setAlarm: AlarmModel? = null
        do {
            val alarm = AlarmModel.fromCursor(cursor)
            if (alarm.days.length != 7 || alarm.days.any { it != '0' && it != '1' }) {
                Log.w("LocalAlarm", "Skipping alarm with malformed days field (ID=${alarm.alarmId}): ${alarm.days}")
                continue
            }

            val candidateInterval = computeLocalAlarmIntervalMillis(
                alarmTime = alarm.alarmTime,
                days = alarm.days,
                alarmDate = alarm.alarmDate,
                ringOn = alarm.ringOn
            )
            Log.d(
                "LocalAlarm",
                "Checking alarm (ID=${alarm.alarmId}): time=${alarm.alarmTime}, days=${alarm.days}, date=${alarm.alarmDate}, ringOn=${alarm.ringOn}, interval=$candidateInterval"
            )

            if (candidateInterval != null && candidateInterval < intervaltoAlarm) {
                intervaltoAlarm = candidateInterval
                setAlarm = alarm
                Log.d("LocalAlarm", "Selected closer alarm: ID=${alarm.alarmId}, interval=$candidateInterval")
            }
        } while (cursor.moveToNext())
        cursor.close()

        if (setAlarm != null) {
            Log.d("LocalAlarm", "Selected local alarm: ID=${setAlarm.alarmId}, time=${setAlarm.alarmTime}, interval=$intervaltoAlarm")

            // Add the latest alarm details to the LOG table
            logdbHelper.insertLog(
                "Alarm Scheduled for ${setAlarm.alarmTime}",
                LogDatabaseHelper.Status.SUCCESS,
                LogDatabaseHelper.LogType.DEV
            )

            // Return the latest alarm details
            val a = mapOf<String, Any>(
                "interval" to intervaltoAlarm,
                "isActivity" to setAlarm.activityMonitor,
                "activityConditionType" to setAlarm.activityConditionType,
                "activityInterval" to setAlarm.activityInterval,
                "isLocation" to if (setAlarm.isLocationEnabled == 1) setAlarm.locationConditionType else 0,
                "locationConditionType" to setAlarm.locationConditionType,
                "location" to setAlarm.location,
                "isWeather" to setAlarm.isWeatherEnabled,
                "weatherTypes" to setAlarm.weatherTypes,
                "weatherConditionType" to setAlarm.weatherConditionType,
                "alarmID" to setAlarm.alarmId,
                "isSharedAlarm" to false
            )
            Log.d("LocalAlarm", "Returning local alarm data: $a")
            return a
        }
        Log.d("LocalAlarm", "No suitable local alarm found")
        null
    } else {
        Log.d("LocalAlarm", "No enabled alarms in database")
        null
    }
}

internal fun computeLocalAlarmIntervalMillis(
    alarmTime: String,
    days: String,
    alarmDate: String,
    ringOn: Int,
    nowCalendar: Calendar = Calendar.getInstance()
): Long? {
    if (days.length != 7 || days.any { it != '0' && it != '1' }) {
        return null
    }

    val hasRepeatDays = days.contains('1')
    val currentDay = nowCalendar.get(Calendar.DAY_OF_WEEK) - 1

    if (ringOn == 1 || !hasRepeatDays) {
        val dayFromToday = getDaysFromCurrentDate(alarmDate, nowCalendar)
        if (dayFromToday == 0L && ringOn == 1) {
            val timeDif = getTimeDifferenceForDaysAhead(alarmTime, 0, nowCalendar)
            if (timeDif > -1L) {
                return timeDif
            }
        } else if (dayFromToday >= 1L) {
            val timeDif = getTimeDifferenceForDaysAhead(
                alarmTime,
                dayFromToday.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
                nowCalendar
            )
            return if (timeDif > -1L) timeDif else null
        }
    }

    val timeDif = getTimeDifferenceForDaysAhead(alarmTime, 0, nowCalendar)
    if ((days[currentDay] == '1' || !hasRepeatDays) && timeDif > -1L) {
        return timeDif
    }

    val daysAway = if (!hasRepeatDays) {
        1
    } else {
        // If today is active and already passed, advance search from tomorrow
        // instead of forcing a +6 day jump when earlier days in the week exist.
        val startDay = if (days[currentDay] == '1') (currentDay + 1) % 7 else currentDay
        val offset = if (days[currentDay] == '1') 1 else 0
        getDaysUntilNextAlarm(days, startDay) + offset
    }

    val nextDif = getTimeDifferenceForDaysAhead(alarmTime, daysAway, nowCalendar)
    return if (nextDif > -1L) nextDif else null
}

// A time-only push already includes the member's offset. Reconstruct the
// calendar shift from that wall time, always starting from the owner's days.
internal fun editedSharedSchedule(
    time: String, baseDays: String, baseDate: String, ringOn: Boolean,
    offsetMinutes: Int, now: Calendar
): Pair<String, Long>? {
    if (!Regex("""[01]{7}""").matches(baseDays) ||
        !Regex("""(?:[01]?\d|2[0-3]):[0-5]\d""").matches(time)) return null
    val minutes = time.substringBefore(':').toInt() * 60 + time.substringAfter(':').toInt()
    val shift = -Math.floorDiv(minutes - offsetMinutes, 1440)
    val index = Math.floorMod(-shift, 7)
    val days = baseDays.drop(index) + baseDays.take(index)
    val date = if (shift != 0 && baseDate.isNotBlank() && (ringOn || !days.contains('1'))) {
        val format = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = now.timeZone
            isLenient = false
        }
        val calendar = now.clone() as Calendar
        calendar.time = try {
            format.parse(baseDate) ?: return null
        } catch (_: java.text.ParseException) {
            return null
        }
        calendar.add(Calendar.DAY_OF_MONTH, shift)
        format.format(calendar.time)
    } else baseDate
    val interval = computeLocalAlarmIntervalMillis(time, days, date, if (ringOn) 1 else 0, now)
        ?: return null
    return days to interval
}

// Legacy caches have only the last occurrence and the member's repeat days.
internal fun computeEditedSharedIntervalMillis(
    time: String, triggerAtMillis: Long, days: String, now: Calendar
): Long {
    if (days.contains('1')) {
        return computeLocalAlarmIntervalMillis(time, days, "", 0, now) ?: -1L
    }
    if (triggerAtMillis > now.timeInMillis) {
        val date = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
            timeZone = now.timeZone
        }.format(java.util.Date(triggerAtMillis))
        return computeLocalAlarmIntervalMillis(time, "0000000", date, 1, now) ?: -1L
    }
    return computeSharedAlarmIntervalMillis(time, 0L, now, true)
}

internal fun computeSharedAlarmIntervalMillis(
    sharedAlarmTime: String,
    triggerAtMillis: Long,
    nowCalendar: Calendar = Calendar.getInstance(),
    allowNextDayFallback: Boolean = false,
    repeatDays: String = ""
): Long {
    if (triggerAtMillis > 0L) {
        val diff = triggerAtMillis - nowCalendar.timeInMillis
        if (diff > 0L) return diff
        if (!repeatDays.contains('1')) return -1L
        return computeLocalAlarmIntervalMillis(
            sharedAlarmTime, repeatDays, "", 0, nowCalendar
        ) ?: -1L
    }
    val todayDiff = getTimeDifferenceForDaysAhead(sharedAlarmTime, 0, nowCalendar)
    if (todayDiff > 0L || !allowNextDayFallback) {
        return todayDiff
    }
    return getTimeDifferenceForDaysAhead(sharedAlarmTime, 1, nowCalendar)
}

fun getTimeDifferenceInMillis(timeString: String): Long {
    return getTimeDifferenceForDaysAhead(timeString, 0)
}

internal fun getTimeDifferenceForDaysAhead(
    timeString: String,
    daysAhead: Int,
    nowCalendar: Calendar = Calendar.getInstance()
): Long {
    val trimmed = timeString.trim()
    if (!Regex("""^\d{1,2}:\d{2}$""").matches(trimmed)) {
        return -1L
    }

    val timeFormat = SimpleDateFormat("HH:mm", Locale.ROOT).apply {
        isLenient = false
        timeZone = nowCalendar.timeZone
    }
    val receivedTime = try {
        timeFormat.parse(trimmed)
    } catch (_: Exception) {
        null
    } ?: return -1L

    val parsedCalendar = (nowCalendar.clone() as Calendar).apply {
        time = receivedTime
    }
    val targetCalendar = (nowCalendar.clone() as Calendar).apply {
        add(Calendar.DAY_OF_MONTH, daysAhead)
        set(Calendar.HOUR_OF_DAY, parsedCalendar.get(Calendar.HOUR_OF_DAY))
        set(Calendar.MINUTE, parsedCalendar.get(Calendar.MINUTE))
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    val diff = targetCalendar.timeInMillis - nowCalendar.timeInMillis
    return if (diff > 0L) diff else -1L
}


fun getDaysUntilNextAlarm(alarmDays: String, currentDay: Int): Int {
    // Validate that the alarmDays string has exactly 7 characters
    if (alarmDays.length != 7) {
        throw IllegalArgumentException("The alarmDays string must have exactly 7 characters")
    }
    if (alarmDays.any { it != '0' && it != '1' }) {
        throw IllegalArgumentException("The alarmDays string must contain only '0' or '1'")
    }

    // Loop through the days starting from the current day to find the next "on" (1)
    for (i in 0 until 7) {
        val dayToCheck = (currentDay + i) % 7  // Wrap around the week using modulo
        if (alarmDays[dayToCheck] == '1') {
            return i  // Return the number of days until the next alarm is on
        }
    }

    return 0
}

fun getTimeDifferenceFromMidnight(timeString: String): Long {
    // Define the time format
    val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())

    // Parse the received time string into a Date object
    val receivedTime: Date? = timeFormat.parse(timeString)

    // Get the reference time for midnight ("00:00")
    val midnight = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    // Create a Calendar object for the received time
    val receivedCalendar = Calendar.getInstance().apply {
        time = receivedTime!!
        set(Calendar.YEAR, midnight.get(Calendar.YEAR))  // Keep the same day (midnight)
        set(Calendar.MONTH, midnight.get(Calendar.MONTH))
        set(Calendar.DAY_OF_MONTH, midnight.get(Calendar.DAY_OF_MONTH))
    }

    // Return the difference between the received time and midnight in milliseconds
    return receivedCalendar.timeInMillis - midnight.timeInMillis
}

fun getMillisecondsUntilMidnight(): Long {
    // Get the current time
    val currentTime = Calendar.getInstance()

    // Create a Calendar object for the next midnight
    val nextMidnight = Calendar.getInstance().apply {
        add(Calendar.DAY_OF_MONTH, 1)  // Move to the next day
        set(Calendar.HOUR_OF_DAY, 0)   // Set the time to midnight
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    // Calculate the difference in milliseconds
    return nextMidnight.timeInMillis - currentTime.timeInMillis
}

@JvmOverloads
fun getDaysFromCurrentDate(
    dateString: String,
    nowCalendar: Calendar = Calendar.getInstance()
): Long {
    val trimmed = dateString.trim()
    if (trimmed.isEmpty() || !Regex("""^\d{4}-\d{2}-\d{2}$""").matches(trimmed)) {
        return -1L
    }

    val dateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
        isLenient = false
        timeZone = nowCalendar.timeZone
    }
    val receivedDate: Date = try {
        dateFormat.parse(trimmed)
    } catch (_: Exception) {
        return -1L
    } ?: return -1L

    val currentDate = (nowCalendar.clone() as Calendar).apply {
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.time

    val differenceInMillis = receivedDate.time - currentDate.time
    if (differenceInMillis < 0) {
        return -1L
    }

    // Round across DST transitions so 23-hour spring-forward days remain 1 calendar day.
    return Math.round(differenceInMillis / 86_400_000.0)
}


fun checkActiveSharedAlarm(context: Context): Map<String, Any>? {

    val sharedPreferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    

    val hasSharedAlarm = sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
    
    if (!hasSharedAlarm) {
        Log.d("SharedAlarm", "No active shared alarm found in preferences")
        return null
    }
    

    val sharedAlarmTime = sharedPreferences.getString("flutter.shared_alarm_time", null)
    val sharedAlarmId = sharedPreferences.getString("flutter.shared_alarm_id", null)
    val triggerAtMillis = sharedPreferences.getLong("flutter.shared_alarm_trigger_at_ms", 0L)
    
    if (sharedAlarmTime == null || sharedAlarmId == null) {
        Log.d("SharedAlarm", "Missing required shared alarm data: time=$sharedAlarmTime, id=$sharedAlarmId")
        return null
    }
    
    Log.d("SharedAlarm", "Found shared alarm with ID=$sharedAlarmId, time=$sharedAlarmTime, triggerAtMillis=$triggerAtMillis")
    
    val isActivityEnabled = sharedPreferences.getInt("flutter.shared_alarm_activity", 0)
    val isLocationEnabled = sharedPreferences.getInt("flutter.shared_alarm_location", 0)
    val location = sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0") ?: "0.0,0.0"
    val locationConditionType = sharedPreferences.getInt("flutter.shared_alarm_location_condition", 2)
    val isWeatherEnabled = sharedPreferences.getInt("flutter.shared_alarm_weather", 0)
    val weatherTypes = sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]") ?: "[]"
    val weatherConditionType = sharedPreferences.getInt("flutter.shared_alarm_weather_condition", 2)
    

    val timeToAlarm = computeSharedAlarmIntervalMillis(
        sharedAlarmTime, triggerAtMillis,
        repeatDays = sharedPreferences.getString("flutter.shared_alarm_days", null).orEmpty()
    )
    
    Log.d("SharedAlarm", "Time until shared alarm: $timeToAlarm ms")
    

    if (timeToAlarm > -1) {
        val alarmData = mapOf<String, Any>(
            "interval" to timeToAlarm,
            "isActivity" to isActivityEnabled,
            "isLocation" to isLocationEnabled,
            "locationConditionType" to locationConditionType,
            "location" to location,
            "isWeather" to isWeatherEnabled,
            "weatherTypes" to weatherTypes,
            "weatherConditionType" to weatherConditionType,
            "alarmID" to sharedAlarmId,
            "isSharedAlarm" to true
        )
        Log.d("SharedAlarm", "Returning valid shared alarm data: $alarmData")
        return alarmData
    }
    
    Log.d("SharedAlarm", "Shared alarm time is in the past, ignoring")
    return null
}


fun determineNextAlarm(context: Context, profile: String): Map<String, Any>? {
    // Get the next local alarm
    val dbHelper = DatabaseHelper(context)
    val db = dbHelper.readableDatabase
    val localAlarm = getLatestAlarm(db, true, profile, context)
    db.close()
    

    val sharedAlarm = checkActiveSharedAlarm(context)
    

    Log.d("NextAlarm", "Local alarm: $localAlarm")
    Log.d("NextAlarm", "Shared alarm: $sharedAlarm")
    

    if (localAlarm == null && sharedAlarm == null) {
        Log.d("NextAlarm", "No alarms found")
        return null
    }
    

    if (localAlarm == null) {
        Log.d("NextAlarm", "Only shared alarm available, returning shared")
        return sharedAlarm?.let {
            val mutableSharedAlarm = it.toMutableMap()
            mutableSharedAlarm.put("isSharedAlarm", true)
            mutableSharedAlarm
        }
    }
    
    if (sharedAlarm == null) {
        Log.d("NextAlarm", "Only local alarm available, returning local")

        val mutableLocalAlarm = localAlarm.toMutableMap()
        if (!mutableLocalAlarm.containsKey("isSharedAlarm")) {
            mutableLocalAlarm.put("isSharedAlarm", false)
        }
        return mutableLocalAlarm
    }
    

    val localInterval = localAlarm["interval"] as Long
    val sharedInterval = sharedAlarm["interval"] as Long
    
    Log.d("NextAlarm", "Local interval: $localInterval, Shared interval: $sharedInterval")
    
    return if (sharedInterval < localInterval) {
        Log.d("NextAlarm", "Shared alarm is sooner, returning shared")
        val mutableSharedAlarm = sharedAlarm.toMutableMap()
        mutableSharedAlarm.put("isSharedAlarm", true)
        mutableSharedAlarm
    } else {
        Log.d("NextAlarm", "Local alarm is sooner, returning local")
        val mutableLocalAlarm = localAlarm.toMutableMap()
        if (!mutableLocalAlarm.containsKey("isSharedAlarm")) {
            mutableLocalAlarm.put("isSharedAlarm", false)
        }
        mutableLocalAlarm
    }
}

data class AlarmModel(
    val id: Int,
    val minutesSinceMidnight: Int,
    val alarmTime: String,
    val days: String,
    val isOneTime: Int,
    val activityMonitor: Int,
    val activityInterval: Int,
    val isWeatherEnabled: Int,
    val weatherTypes: String,
    val weatherConditionType: Int,
    val activityConditionType: Int,
    val isLocationEnabled: Int,
    val locationConditionType: Int,
    val location: String,
    val alarmDate: String,
    val alarmId: String,
    val ringOn: Int
) {
    companion object {
        @SuppressLint("Range")
        fun fromCursor(cursor: Cursor): AlarmModel {
            val id = cursor.getInt(cursor.getColumnIndex("id"))
            val minutesSinceMidnight = cursor.getInt(cursor.getColumnIndex("minutesSinceMidnight"))
            val alarmTime = cursor.getString(cursor.getColumnIndex("alarmTime"))
            val days = cursor.getString(cursor.getColumnIndex("days"))
            val isOneTime = cursor.getInt(cursor.getColumnIndex("isOneTime"))
            val activityMonitor = cursor.getInt(cursor.getColumnIndex("activityMonitor"))
            val isWeatherEnabled = cursor.getInt(cursor.getColumnIndex("isWeatherEnabled"))
            val weatherTypes = cursor.getString(cursor.getColumnIndex("weatherTypes"))
            
            
            val weatherConditionTypeIndex = cursor.getColumnIndex("weatherConditionType")
            val weatherConditionType = if (weatherConditionTypeIndex >= 0) {
                cursor.getInt(weatherConditionTypeIndex)
            } else {
                2 
            }
            
            val activityConditionTypeIndex = cursor.getColumnIndex("activityConditionType")
            val activityConditionType = if (activityConditionTypeIndex >= 0) {
                cursor.getInt(activityConditionTypeIndex)
            } else {
                2 
            }
            
            val activityIntervalIndex = cursor.getColumnIndex("activityInterval")
            val activityInterval = if (activityIntervalIndex >= 0) {
                cursor.getInt(activityIntervalIndex)
            } else {
                30
            }
            
            val isLocationEnabled = cursor.getInt(cursor.getColumnIndex("isLocationEnabled"))
            
            val locationConditionTypeIndex = cursor.getColumnIndex("locationConditionType")
            val locationConditionType = if (locationConditionTypeIndex >= 0) {
                cursor.getInt(locationConditionTypeIndex)
            } else {
                2 
            }
            
            val location = cursor.getString(cursor.getColumnIndex("location"))
            val alarmDate = cursor.getString(cursor.getColumnIndex("alarmDate"))
            val alarmId = cursor.getString(cursor.getColumnIndex("alarmID"))
            val ringOn = cursor.getInt(cursor.getColumnIndex("ringOn"))
            return AlarmModel(
                id,
                minutesSinceMidnight,
                alarmTime,
                days,
                isOneTime,
                activityMonitor,
                activityInterval,
                isWeatherEnabled,
                weatherTypes,
                weatherConditionType,
                activityConditionType,
                isLocationEnabled,
                locationConditionType,
                location,
                alarmDate,
                alarmId,
                ringOn
            )
        }
    }
}
