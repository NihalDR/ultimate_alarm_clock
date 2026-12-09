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
        do {
            alarm = AlarmModel.fromCursor(cursor)
            if (alarm.days.length != 7) {
                Log.w("LocalAlarm", "Skipping alarm with malformed days field (ID=${alarm.alarmId}): ${alarm.days}")
                continue
            }
            val hasRepeatDays = alarm.days.contains('1')
            var handledByRingOn = false

            if (alarm.ringOn == 1 || !hasRepeatDays) {
                val dayfromToday = getDaysFromCurrentDate(alarm.alarmDate)
                Log.d("LocalAlarm", "Checking date-specific alarm (ID=${alarm.alarmId}): time=${alarm.alarmTime}, date=${alarm.alarmDate}, ringOn=${alarm.ringOn}, daysFromToday=$dayfromToday")

                if (dayfromToday == 0L && alarm.ringOn == 1) {
                    val timeDif = getTimeDifferenceInMillis(alarm.alarmTime)
                    if (timeDif > -1L) {
                        handledByRingOn = true
                        if (timeDif < intervaltoAlarm) {
                            intervaltoAlarm = timeDif
                            setAlarm = alarm
                            Log.d("LocalAlarm", "Found better ringOn alarm for today: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                        }
                    }
                } else if (dayfromToday >= 1L) {
                    handledByRingOn = true
                    val timeDif = getTimeDifferenceForDaysAhead(
                        alarm.alarmTime,
                        dayfromToday.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
                    )
                    if (timeDif < intervaltoAlarm && timeDif > -1L) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better future date alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}, daysAway=$dayfromToday")
                    }
                }
            }

            if (!handledByRingOn) {
                val timeDif = getTimeDifferenceInMillis(alarm.alarmTime)
                Log.d("LocalAlarm", "Checking alarm (ID=${alarm.alarmId}): time=${alarm.alarmTime}, days=${alarm.days}, timeDiff=$timeDif")

                if ((alarm.days[currentDay] == '1' || !hasRepeatDays) && timeDif > -1L) {
                    if (timeDif < intervaltoAlarm) {
                        intervaltoAlarm = timeDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better alarm for today: ID=${alarm.alarmId}, time=${alarm.alarmTime}")
                    }
                } else {
                    val daysAway = if (!hasRepeatDays) {
                        1
                    } else {
                        // If today is active and already passed, advance search from tomorrow
                        // instead of forcing a +6 day jump when earlier days in the week exist.
                        val startDay = if (alarm.days[currentDay] == '1') (currentDay + 1) % 7 else currentDay
                        val offset = if (alarm.days[currentDay] == '1') 1 else 0
                        getDaysUntilNextAlarm(alarm.days, startDay) + offset
                    }
                    Log.d("LocalAlarm", "Days until next occurrence: $daysAway")

                    val nextDif = getTimeDifferenceForDaysAhead(alarm.alarmTime, daysAway)
                    if (nextDif < intervaltoAlarm && nextDif > -1L) {
                        intervaltoAlarm = nextDif
                        setAlarm = alarm
                        Log.d("LocalAlarm", "Found better future day alarm: ID=${alarm.alarmId}, time=${alarm.alarmTime}, daysAway=$daysAway")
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
    return getTimeDifferenceForDaysAhead(timeString, 0)
}

private fun getTimeDifferenceForDaysAhead(timeString: String, daysAhead: Int): Long {
    val timeFormat = SimpleDateFormat("HH:mm", Locale.ROOT)
    val receivedTime = try {
        timeFormat.parse(timeString.trim())
    } catch (_: Exception) {
        null
    } ?: return -1L

    val parsedCalendar = Calendar.getInstance().apply {
        time = receivedTime
    }
    val currentTime = Calendar.getInstance()
    val targetCalendar = Calendar.getInstance().apply {
        add(Calendar.DAY_OF_MONTH, daysAhead)
        set(Calendar.HOUR_OF_DAY, parsedCalendar.get(Calendar.HOUR_OF_DAY))
        set(Calendar.MINUTE, parsedCalendar.get(Calendar.MINUTE))
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }

    val diff = targetCalendar.timeInMillis - currentTime.timeInMillis
    return if (diff > 0L) diff else -1L
}


fun getDaysUntilNextAlarm(alarmDays: String, currentDay: Int): Int {
    // Validate that the alarmDays string has exactly 7 characters
    if (alarmDays.length != 7) {
        throw IllegalArgumentException("The alarmDays string must have exactly 7 characters")
    }

    // Convert the string into a list of integers (0 or 1) representing the alarm status for each day
    val alarms = alarmDays.map { it.toString().toInt() }

    // Loop through the days starting from the current day to find the next "on" (1)
    for (i in 0 until 7) {
        val dayToCheck = (currentDay + i) % 7  // Wrap around the week using modulo
        if (alarms[dayToCheck] == 1) {
            return i  // Return the number of days until the next alarm is on
        }
    }

    // If no alarms are on in the week, return -1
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
    val trimmed = dateString.trim()
    if (trimmed.isEmpty()) {
        return -1L
    }

    val dateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply {
        isLenient = false
    }
    val receivedDate: Date = try {
        dateFormat.parse(trimmed)
    } catch (_: Exception) {
        return -1L
    } ?: return -1L

    val currentDate = Calendar.getInstance().apply {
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
    
    if (sharedAlarmTime == null || sharedAlarmId == null) {
        Log.d("SharedAlarm", "Missing required shared alarm data: time=$sharedAlarmTime, id=$sharedAlarmId")
        return null
    }
    
    Log.d("SharedAlarm", "Found shared alarm with ID=$sharedAlarmId, time=$sharedAlarmTime")
    
    val isActivityEnabled = sharedPreferences.getInt("flutter.shared_alarm_activity", 0)
    val isLocationEnabled = sharedPreferences.getInt("flutter.shared_alarm_location", 0)
    val location = sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0") ?: "0.0,0.0"
    val locationConditionType = sharedPreferences.getInt("flutter.shared_alarm_location_condition", 2)
    val isWeatherEnabled = sharedPreferences.getInt("flutter.shared_alarm_weather", 0)
    val weatherTypes = sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]") ?: "[]"
    val weatherConditionType = sharedPreferences.getInt("flutter.shared_alarm_weather_condition", 2)
    

    val timeToAlarm = getTimeDifferenceInMillis(sharedAlarmTime)
    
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