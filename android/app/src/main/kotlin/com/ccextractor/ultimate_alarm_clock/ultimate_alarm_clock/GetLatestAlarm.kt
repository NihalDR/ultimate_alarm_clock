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
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils


fun getLatestAlarm(db: SQLiteDatabase, wantNextAlarm: Boolean, profile: String,context: Context): Map<String, Any>? {
    val now = Calendar.getInstance()
    var nowInMinutes = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
    var nowInSeconds = nowInMinutes * 60 + now.get(Calendar.SECOND)

    if (wantNextAlarm) {
        nowInMinutes++
    }
    val currentDay = Calendar.getInstance().get(Calendar.DAY_OF_WEEK) - 1
    val currentTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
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
        var alarm = AlarmModel.fromCursor(cursor)
        var intervaltoAlarm = Long.MAX_VALUE
        var setAlarm: AlarmModel? = null
        val nowMillis = System.currentTimeMillis()
        do {
            alarm = AlarmModel.fromCursor(cursor)
            val hasTargetZoneSchedule = alarm.isTimezoneEnabled == 1 &&
                AlarmUtils.resolveExactTimeZone(alarm.timezoneId) != null &&
                !alarm.targetAlarmTime.isNullOrBlank()
            val targetZoneInterval = AlarmUtils.computeTargetZoneIntervalMillis(
                days = alarm.days,
                ringOn = alarm.ringOn,
                isTimezoneEnabled = alarm.isTimezoneEnabled,
                timezoneId = alarm.timezoneId,
                targetAlarmTime = alarm.targetAlarmTime,
                targetAlarmDate = alarm.targetAlarmDate,
                nowMillis = nowMillis
            )
            if (targetZoneInterval != null) {
                if (targetZoneInterval > 0L && targetZoneInterval < intervaltoAlarm) {
                    intervaltoAlarm = targetZoneInterval
                    setAlarm = alarm
                    Log.d("LocalAlarm", "Found better target-zone alarm: ID=${alarm.alarmId}, tz=${alarm.timezoneId}, targetTime=${alarm.targetAlarmTime}, interval=$targetZoneInterval")
                }
                continue
            } else if (hasTargetZoneSchedule) {
                continue
            }
            val dayfromToday = if (alarm.ringOn == 0) {
                null
            } else {
                getDaysFromCurrentDate(alarm.alarmDate)
            }
            val useRepeatingSchedule = alarm.ringOn == 0 || (
                alarm.days != "0000000" &&
                    dayfromToday != null &&
                    (dayfromToday < 0L || (dayfromToday == 0L && getTimeDifferenceInMillis(alarm.alarmTime) <= -1L))
                )
            if (useRepeatingSchedule) {
                
                var nextDays = 0
                var timeDif = getTimeDifferenceInMillis(alarm.alarmTime)
                Log.d("LocalAlarm", "Checking alarm (ID=${alarm.alarmId}): time=${alarm.alarmTime}, days=${alarm.days}, timeDiff=$timeDif")

                if ((alarm.days[currentDay] == '1' || alarm.days == "0000000") && timeDif > -1L) {
                    if (timeDif < intervaltoAlarm) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better alarm for today: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                    }
                } else {
                    val searchFromTomorrow = alarm.days[currentDay] == '1' && timeDif <= -1L
                    nextDays = getDaysUntilNextAlarm(
                        alarm.days,
                        currentDay,
                        startFromTomorrow = searchFromTomorrow
                    )
                    Log.d("LocalAlarm", "Days until next occurrence: $nextDays")
                    
                    if (nextDays == 0) {
                        if (alarm.days == "0000000") {
                            var timeDif =
                                getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight()
                            if (timeDif < intervaltoAlarm && timeDif > -1L) {
                                intervaltoAlarm = timeDif
                                setAlarm = alarm
                                Log.d("LocalAlarm", "Found better one-time alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                            }
                        } else {
                            var timeDif =
                                getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight() + 86400000 * 6
                            if (timeDif < intervaltoAlarm && timeDif > -1L) {
                                intervaltoAlarm = timeDif
                                setAlarm = alarm
                                Log.d("LocalAlarm", "Found better weekly alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                            }
                        }
                    } else if (nextDays == 1) {
                        var timeDif =
                            getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight()
                        Log.d("LocalAlarm", "Next day alarm time diff: $timeDif")

                        if (timeDif < intervaltoAlarm && timeDif > -1L) {
                            intervaltoAlarm = timeDif
                            setAlarm = alarm
                            Log.d("LocalAlarm", "Found better tomorrow alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                        }
                    } else {
                        var timeDif =
                            getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight() + 86400000 * (nextDays - 1)
                        if (timeDif < intervaltoAlarm && timeDif > -1L) {
                            intervaltoAlarm = timeDif
                            setAlarm = alarm
                            Log.d("LocalAlarm", "Found better future day alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}, daysAway=$nextDays")
                        }
                    }
                }
            } else {
                val targetDaysAway = dayfromToday!!
                Log.d("LocalAlarm", "Checking ringOn alarm (ID=${alarm.alarmId}): time=${alarm.alarmTime}, date=${alarm.alarmDate}, daysFromToday=$targetDaysAway")
                
                if (targetDaysAway == 0L) {
                    var timeDif = getTimeDifferenceInMillis(alarm.alarmTime)
                    if (timeDif > -1L && timeDif < intervaltoAlarm) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better ringOn alarm for today: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                    }
                } else if (targetDaysAway == 1L) {
                    var timeDif =
                        getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight()
                    if (timeDif < intervaltoAlarm && timeDif > -1L) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better ringOn alarm for tomorrow: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                    }
                } else if (targetDaysAway > 1L) {
                    var timeDif =
                        getTimeDifferenceFromMidnight(alarm.alarmTime) + getMillisecondsUntilMidnight() + 86400000 * (targetDaysAway - 1)
                    if (timeDif < intervaltoAlarm && timeDif > -1L) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better ringOn alarm for future date: ID=${alarm.alarmId}, time=${alarm.alarmTime}, daysAway=$targetDaysAway")
                    }
                }
            }
        } while (cursor.moveToNext())
        cursor.close()

        if (setAlarm != null) {
            Log.d("LocalAlarm", "Selected local alarm: ID=${setAlarm.alarmId}, time=${setAlarm.alarmTime}, interval=$intervaltoAlarm")

            // Add the latest alarm details to the LOG table
            val logDetails = """
                Alarm Scheduled for ${setAlarm.alarmTime}
            """.trimIndent()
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

fun getTimeDifferenceInMillis(timeString: String): Long {
    // Define the time format
    val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())

    // Get the current time
    val currentTime = Calendar.getInstance()

    // Parse the received time string into a Date object
    val receivedTime: Date? = timeFormat.parse(timeString)

    // Create a Calendar object for the received time
    val receivedCalendar = Calendar.getInstance().apply {
        time = receivedTime!!
        set(Calendar.YEAR, currentTime.get(Calendar.YEAR))  // Set the same day as today
        set(Calendar.MONTH, currentTime.get(Calendar.MONTH))
        set(Calendar.DAY_OF_MONTH, currentTime.get(Calendar.DAY_OF_MONTH))
    }

    // Compare the received time with the current time
    return if (receivedCalendar.after(currentTime)) {
        receivedCalendar.timeInMillis - currentTime.timeInMillis
    } else {
        -1  // Return -1 if the received time is less than or equal to current time
    }
}


fun getDaysUntilNextAlarm(
    alarmDays: String,
    currentDay: Int,
    startFromTomorrow: Boolean = false
): Int {
    // Validate that the alarmDays string has exactly 7 characters
    if (alarmDays.length != 7) {
        throw IllegalArgumentException("The alarmDays string must have exactly 7 characters")
    }

    // Convert the string into a list of integers (0 or 1) representing the alarm status for each day
    val alarms = alarmDays.map { it.toString().toInt() }

    // Loop through the days starting from today (or tomorrow once today's time passed)
    val startOffset = if (startFromTomorrow) 1 else 0
    for (i in startOffset until 7) {
        val dayToCheck = (currentDay + i) % 7  // Wrap around the week using modulo
        if (alarms[dayToCheck] == 1) {
            return i  // Return the number of days until the next alarm is on
        }
    }

    // Only today matched or no days are enabled: return 0 for same-weekday wraparound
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

fun getDaysFromCurrentDate(dateString: String): Long {
    // Define the date format
    val dateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.getDefault())

    // Parse the received date string into a Date object
    val receivedDate: Date? = dateFormat.parse(dateString)

    // Get the current date
    val currentDate = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.time

    // Ensure received date is not null
    if (receivedDate == null) {
        throw IllegalArgumentException("Invalid date format")
    }

    // Calculate the difference in milliseconds between the two dates
    val differenceInMillis = receivedDate.time - currentDate.time

    // If the received date is in the past, return -1
    if (differenceInMillis < 0) {
        return -1
    }

    // Midnight-to-midnight spans are 23, 24, or 25 hours across DST changes.
    return Math.round(differenceInMillis.toDouble() / TimeUnit.DAYS.toMillis(1))
}


private data class ActiveSharedCacheSnapshot(
    val hasSharedAlarm: Boolean,
    val sharedAlarmTime: String?,
    val sharedAlarmId: String?,
    val isActivityEnabled: Int,
    val isLocationEnabled: Int,
    val location: String,
    val locationConditionType: Int,
    val isWeatherEnabled: Int,
    val weatherTypes: String,
    val weatherConditionType: Int
)

fun checkActiveSharedAlarm(context: Context): Map<String, Any>? {

    val sharedPreferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    val snapshot = synchronized(AlarmUtils.sharedCacheLock) {
        ActiveSharedCacheSnapshot(
            hasSharedAlarm = sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false),
            sharedAlarmTime = sharedPreferences.getString("flutter.shared_alarm_time", null),
            sharedAlarmId = sharedPreferences.getString("flutter.shared_alarm_id", null),
            isActivityEnabled = sharedPreferences.getInt("flutter.shared_alarm_activity", 0),
            isLocationEnabled = sharedPreferences.getInt("flutter.shared_alarm_location", 0),
            location = sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0")
                ?: "0.0,0.0",
            locationConditionType = sharedPreferences.getInt("flutter.shared_alarm_location_condition", 2),
            isWeatherEnabled = sharedPreferences.getInt("flutter.shared_alarm_weather", 0),
            weatherTypes = sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]")
                ?: "[]",
            weatherConditionType = sharedPreferences.getInt("flutter.shared_alarm_weather_condition", 2)
        )
    }

    if (!snapshot.hasSharedAlarm) {
        Log.d("SharedAlarm", "No active shared alarm found in preferences")
        return null
    }

    val sharedAlarmTime = snapshot.sharedAlarmTime
    val sharedAlarmId = snapshot.sharedAlarmId
    if (sharedAlarmTime == null || sharedAlarmId == null) {
        Log.d("SharedAlarm", "Missing required shared alarm data: time=$sharedAlarmTime, id=$sharedAlarmId")
        return null
    }

    Log.d("SharedAlarm", "Found shared alarm with ID=$sharedAlarmId, time=$sharedAlarmTime")

    val isActivityEnabled = snapshot.isActivityEnabled
    val isLocationEnabled = snapshot.isLocationEnabled
    val location = snapshot.location
    val locationConditionType = snapshot.locationConditionType
    val isWeatherEnabled = snapshot.isWeatherEnabled
    val weatherTypes = snapshot.weatherTypes
    val weatherConditionType = snapshot.weatherConditionType

    val schedule = AlarmUtils.resolveSharedAlarmSchedule(
        context = context,
        sharedPreferences = sharedPreferences,
        sharedAlarmId = sharedAlarmId,
        fallbackAlarmTime = sharedAlarmTime,
        persistTriggerUpdate = false
    )
    val timeToAlarm = schedule.intervalToAlarm

    Log.d("SharedAlarm", "Time until shared alarm: $timeToAlarm ms")


    if (!schedule.shouldClearCache && !schedule.isRetryableLookupError && timeToAlarm > 0L) {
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
    val ringOn: Int,
    val isTimezoneEnabled: Int = 0,
    val timezoneId: String = "",
    val targetAlarmTime: String? = null,
    val targetAlarmDate: String? = null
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
            val isTzEnabledIndex = cursor.getColumnIndex("isTimezoneEnabled")
            val isTimezoneEnabled = if (isTzEnabledIndex >= 0) cursor.getInt(isTzEnabledIndex) else 0
            val tzIdIndex = cursor.getColumnIndex("timezoneId")
            val timezoneId = if (tzIdIndex >= 0) cursor.getString(tzIdIndex) ?: "" else ""
            val targetTimeIndex = cursor.getColumnIndex("targetAlarmTime")
            val targetAlarmTime = if (targetTimeIndex >= 0) cursor.getString(targetTimeIndex) else null
            val targetDateIndex = cursor.getColumnIndex("targetAlarmDate")
            val targetAlarmDate = if (targetDateIndex >= 0) cursor.getString(targetDateIndex) else null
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
                ringOn,
                isTimezoneEnabled,
                timezoneId,
                targetAlarmTime,
                targetAlarmDate
            )
        }
    }
}