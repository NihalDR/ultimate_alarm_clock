package com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import android.annotation.SuppressLint
import com.ccextractor.ultimate_alarm_clock.AlarmReceiver
import com.ccextractor.ultimate_alarm_clock.MainActivity
import com.ccextractor.ultimate_alarm_clock.ScreenMonitorService
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import java.text.SimpleDateFormat
import java.util.*
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

object AlarmUtils {
    const val PREF_SHARED_ALARM_TRIGGER_AT_MS = "flutter.shared_alarm_trigger_at_ms"
    const val PREF_PENDING_IGNORED_ALARMS = "flutter.pending_ignored_alarms"

    fun resolveSharedAlarmInterval(
        sharedPreferences: android.content.SharedPreferences,
        fallbackAlarmTime: String
    ): Long {
        val triggerAtMs = sharedPreferences.getLong(PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
        if (triggerAtMs > 0L) {
            val remaining = triggerAtMs - System.currentTimeMillis()
            return if (remaining > 0L) remaining else -1L
        }
        return calculateDailyTimeInterval(fallbackAlarmTime)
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
        expectedAlarmId: String? = null
    ): Boolean {
        val sharedPreferences =
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val cachedId = sharedPreferences.getString("flutter.shared_alarm_id", "") ?: ""
        if (!expectedAlarmId.isNullOrEmpty() && cachedId.isNotEmpty() && cachedId != expectedAlarmId) {
            Log.d(
                "AlarmUtils",
                "Skipping shared alarm cache clear for $expectedAlarmId; cache holds $cachedId"
            )
            return false
        }
        val editor = sharedPreferences.edit()
        editor.putBoolean("flutter.has_active_shared_alarm", false)
        editor.remove("flutter.shared_alarm_time")
        editor.remove("flutter.shared_alarm_id")
        editor.remove(PREF_SHARED_ALARM_TRIGGER_AT_MS)
        editor.remove("flutter.shared_alarm_activity")
        editor.remove("flutter.shared_alarm_location")
        editor.remove("flutter.shared_alarm_location_data")
        editor.remove("flutter.shared_alarm_location_condition")
        editor.remove("flutter.shared_alarm_weather")
        editor.remove("flutter.shared_alarm_weather_types")
        editor.remove("flutter.shared_alarm_weather_condition")
        editor.apply()
        return true
    }

    fun recordIgnoredAlarmOccurrence(
        context: Context,
        alarmID: String,
        isSharedAlarm: Boolean,
        scheduledTriggerAtMs: Long = -1L
    ) {
        if (alarmID.isEmpty()) return
        try {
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
            if (!alreadyQueued) {
                val entry = JSONObject().apply {
                    put("alarmID", alarmID)
                    put("isSharedAlarm", isSharedAlarm)
                    put("scheduledTriggerAtMs", scheduledTriggerAtMs)
                    put("ignoredAtMs", System.currentTimeMillis())
                }
                array.put(entry)
                sharedPreferences.edit()
                    .putString(PREF_PENDING_IGNORED_ALARMS, array.toString())
                    .apply()
            }
            MainActivity.notifyAlarmIgnoredInBackground(
                alarmID = alarmID,
                isSharedAlarm = isSharedAlarm,
                scheduledTriggerAtMs = scheduledTriggerAtMs
            )
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Failed recording ignored alarm $alarmID: ${e.message}")
        }
    }

    fun drainPendingIgnoredAlarms(context: Context): List<Map<String, Any>> {
        val sharedPreferences =
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val raw = sharedPreferences.getString(PREF_PENDING_IGNORED_ALARMS, null) ?: return emptyList()
        sharedPreferences.edit().remove(PREF_PENDING_IGNORED_ALARMS).apply()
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
        smartControlCombinationType: Int = 0
    ) {
        val alarmType = if (isShared) "shared" else "local"
        val logdbHelper = LogDatabaseHelper(context)
        
        try {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val triggerAtMillis = System.currentTimeMillis() + intervalToAlarm
        
            Log.d("AlarmUtils", "Scheduling $alarmType alarm for ${Date(triggerAtMillis)} with ID: $alarmID")
        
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
                    Log.d("AlarmUtils", "Setting isSharedAlarm flag in intent")
                }
                if (alarmID.isNotEmpty()) {
                    putExtra("alarmID", alarmID)
                }
                putExtra("scheduledTriggerAtMs", triggerAtMillis)
            }
        
            val requestCode = if (isShared) 
                MainActivity.REQUEST_CODE_SHARED_ALARM 
            else 
                MainActivity.REQUEST_CODE_LOCAL_ALARM
            
            Log.d("AlarmUtils", "Using request code $requestCode for $alarmType alarm")
        
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            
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
            
            Log.d("AlarmUtils", "$alarmType alarm successfully scheduled for ${Date(triggerAtMillis)}")
            
            // Main detailed alarm scheduling log (NORMAL - always visible)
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
            
            // Developer log (DEV - only in developer mode)
            val devMessage = "System scheduled $alarmType alarm with request code $requestCode"
            logdbHelper.insertLog(
                devMessage,
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0,
                alarmID = alarmID
            )
            
            if (isActivity == 1) {
                scheduleActivityMonitoring(context, alarmManager, isShared, triggerAtMillis)
            }
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error scheduling $alarmType alarm: ${e.message}")
            
            // Main error log (NORMAL - always visible)
            logdbHelper.insertLog(
                "Failed to schedule ${alarmType.uppercase()} ALARM - Error: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 0,
                alarmID = alarmID
            )
            
            // Developer error log (DEV - only in developer mode)
            logdbHelper.insertLog(
                "System error during $alarmType alarm scheduling: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0,
                alarmID = alarmID
            )
        }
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
            logdbHelper.insertLog(
                "Activity monitoring scheduled for $alarmType alarm (15 min before trigger)",
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
        } catch (e: Exception) {
            Log.e("AlarmUtils", "Error scheduling activity monitoring: ${e.message}")
            logdbHelper.insertLog(
                "Failed to schedule activity monitoring: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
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