package com.ccextractor.ultimate_alarm_clock

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.CountDownTimer
import androidx.core.app.NotificationCompat
import com.ccextractor.ultimate_alarm_clock.getLatestTimer
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.SharedBootSchedule
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import android.util.Log
import java.util.Calendar
import java.util.Date
import java.text.SimpleDateFormat
import java.util.Locale


class BootReceiver : BroadcastReceiver() {

    companion object {
        const val ACTION_RETRY_BOOT_SHARED_ALARM =
            "com.ccextractor.ultimate_alarm_clock.RETRY_BOOT_SHARED_ALARM"
        const val EXTRA_BOOT_RETRY_ATTEMPT = "boot_retry_attempt"
        const val MAX_BOOT_SHARED_ALARM_RETRIES = 3
        const val BOOT_SHARED_ALARM_RETRY_DELAY_MS = 15_000L
        private const val REQUEST_CODE_BOOT_SHARED_RETRY = 74829

        internal data class SharedBootSnapshot(
            val hasActive: Boolean,
            val alarmTime: String?,
            val alarmId: String?,
            val triggerAtMs: Long,
            val fcmRescheduled: Boolean,
            val syncState: String,
            val cacheGeneration: Long = 0L
        )

        internal fun isSnapshotUnchanged(
            initial: SharedBootSnapshot,
            current: SharedBootSnapshot
        ): Boolean {
            return current.hasActive &&
                current.alarmId == initial.alarmId &&
                current.alarmTime == initial.alarmTime &&
                current.triggerAtMs == initial.triggerAtMs &&
                current.fcmRescheduled == initial.fcmRescheduled &&
                current.syncState == initial.syncState &&
                current.cacheGeneration == initial.cacheGeneration
        }

        internal fun resolveBootArmPlan(
            schedule: SharedBootSchedule,
            nowMillis: Long
        ): Pair<Long, Long> {
            return if (schedule.scheduledTriggerAtMs > nowMillis) {
                (schedule.scheduledTriggerAtMs - nowMillis).coerceAtLeast(1L) to
                    schedule.scheduledTriggerAtMs
            } else {
                1000L to (nowMillis + 1000L)
            }
        }

        internal fun computeBootRetryDelayMs(
            attempt: Int,
            maxAttempts: Int = MAX_BOOT_SHARED_ALARM_RETRIES
        ): Long? {
            if (attempt < 0 || attempt >= maxAttempts) return null
            return BOOT_SHARED_ALARM_RETRY_DELAY_MS * (attempt + 1)
        }

        internal fun scheduleSharedAlarmRetry(context: Context, nextAttempt: Int, delayMs: Long) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val retryIntent = Intent(context, BootSharedAlarmRetryReceiver::class.java).apply {
                action = ACTION_RETRY_BOOT_SHARED_ALARM
                putExtra(EXTRA_BOOT_RETRY_ATTEMPT, nextAttempt)
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                REQUEST_CODE_BOOT_SHARED_RETRY,
                retryIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val triggerElapsedMs = SystemClock.elapsedRealtime() + delayMs
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerElapsedMs,
                        pendingIntent
                    )
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerElapsedMs,
                        pendingIntent
                    )
                } else {
                    alarmManager.setExact(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerElapsedMs,
                        pendingIntent
                    )
                }
            } catch (se: SecurityException) {
                alarmManager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerElapsedMs, pendingIntent)
            }
        }

        internal fun retrySharedAlarmAfterBoot(context: Context, attempt: Int) {
            val sharedPreferences =
                context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            Log.d("BootReceiver", "Retrying shared alarm boot recovery (attempt $attempt)")
            BootReceiver().rescheduleSharedAlarmAfterBoot(
                context,
                sharedPreferences,
                retryAttempt = attempt
            )
        }
    }

    override fun onReceive(context: Context, intent: Intent) {

        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            Log.d("BootReceiver", "📱 Device boot completed - checking for alarms to reschedule")
            
           val sharedPreferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val profile = sharedPreferences.getString("flutter.profile", "Default")

            val nextLocalAlarm = determineNextAlarm(context, profile ?: "Default")
            val logdbHelper = LogDatabaseHelper(context)
            
            if (nextLocalAlarm != null) {
                val isSharedAlarm = nextLocalAlarm["isSharedAlarm"] as? Boolean ?: false
                
                if (!isSharedAlarm) {
                    val localTriggerAtMs = nextLocalAlarm["scheduledTriggerAtMs"] as? Long
                    val armed = AlarmUtils.scheduleAlarm(
                        context,
                        nextLocalAlarm["interval"] as Long,
                        nextLocalAlarm["isActivity"] as Int,
                        nextLocalAlarm["isLocation"] as Int,
                        nextLocalAlarm["location"] as String,
                        nextLocalAlarm["locationConditionType"] as? Int ?: 2,
                        nextLocalAlarm["isWeather"] as Int,
                        nextLocalAlarm["weatherTypes"] as String,
                        nextLocalAlarm["weatherConditionType"] as? Int ?: 2,
                        false,
                        nextLocalAlarm["alarmID"] as? String ?: "",
                        scheduledTriggerAtMsOverride = localTriggerAtMs,
                        fireAtMillisOverride = localTriggerAtMs
                    )
                    if (armed) {
                        Log.d("BootReceiver", "✅ Rescheduled local alarm after boot")
                        logdbHelper.insertLog(
                            "Rescheduled local alarm after device boot",
                            status = LogDatabaseHelper.Status.SUCCESS,
                            type = LogDatabaseHelper.LogType.NORMAL,
                            hasRung = 0
                        )
                    } else {
                        Log.e("BootReceiver", "❌ Failed to reschedule local alarm after boot")
                    }
                }
            } else {
                logdbHelper.insertLog(
                    "No local alarms to reschedule after boot",
                    status = LogDatabaseHelper.Status.WARNING,
                    type = LogDatabaseHelper.LogType.DEV,
                    hasRung = 0
                )
            }
            
            // Reschedule shared alarms
            rescheduleSharedAlarmAfterBoot(context, sharedPreferences, retryAttempt = 0)
            
            // Reschedule timers
            rescheduleTimerAfterBoot(context)
        }
    }
    
    private fun determineNextAlarm(context: Context, profile: String): Map<String, Any>? {
        val dbHelper = DatabaseHelper(context)
        val logdbHelper = LogDatabaseHelper(context)
        val db = dbHelper.readableDatabase
        val ringTime = getLatestAlarm(db, true, profile, context)
        db.close()
        return ringTime
    }
    
    private fun readSharedBootSnapshot(
        sharedPreferences: android.content.SharedPreferences
    ): SharedBootSnapshot {
        return SharedBootSnapshot(
            hasActive = sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false),
            alarmTime = sharedPreferences.getString("flutter.shared_alarm_time", null),
            alarmId = sharedPreferences.getString("flutter.shared_alarm_id", null),
            triggerAtMs = sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L),
            fcmRescheduled = sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, false),
            syncState = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE, "") ?: "",
            cacheGeneration = sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_CACHE_GENERATION, 0L)
        )
    }

    private fun rescheduleSharedAlarmAfterBoot(
        context: Context,
        sharedPreferences: android.content.SharedPreferences,
        retryAttempt: Int = 0
    ) {
        try {
            val snapshot = synchronized(AlarmUtils.sharedCacheLock) {
                readSharedBootSnapshot(sharedPreferences)
            }

            if (!snapshot.hasActive) {
                cancelSharedAlarmRetry(context)
                Log.d("BootReceiver", "❌ No active shared alarm found in preferences")
                return
            }

            val sharedAlarmTime = snapshot.alarmTime
            val sharedAlarmId = snapshot.alarmId
            if (sharedAlarmTime == null || sharedAlarmId == null) {
                cancelSharedAlarmRetry(context)
                Log.d("BootReceiver", "❌ Missing shared alarm data: time=$sharedAlarmTime, id=$sharedAlarmId")
                return
            }
            
            Log.d("BootReceiver", "🔍 Found shared alarm to reschedule: ID=$sharedAlarmId, time=$sharedAlarmTime")
            
            val schedule = AlarmUtils.resolveSharedAlarmSchedule(
                context = context,
                sharedPreferences = sharedPreferences,
                sharedAlarmId = sharedAlarmId,
                fallbackAlarmTime = sharedAlarmTime,
                persistTriggerUpdate = false
            )
            val intervalToAlarm = schedule.intervalToAlarm

            if (schedule.isRetryableLookupError) {
                val retryDelayMs = computeBootRetryDelayMs(retryAttempt)
                if (retryDelayMs != null) {
                    val nextAttempt = retryAttempt + 1
                    scheduleSharedAlarmRetry(context, nextAttempt, retryDelayMs)
                    Log.w(
                        "BootReceiver",
                        "Transient metadata lookup failure for shared alarm $sharedAlarmId; preserving cache and queueing retry $nextAttempt/$MAX_BOOT_SHARED_ALARM_RETRIES in ${retryDelayMs}ms"
                    )
                } else {
                    Log.w(
                        "BootReceiver",
                        "Transient metadata lookup failure for shared alarm $sharedAlarmId after $MAX_BOOT_SHARED_ALARM_RETRIES retries; preserving cache"
                    )
                }
                return
            }

            cancelSharedAlarmRetry(context)

            var armedConfig: SharedBootConfig? = null
            synchronized(AlarmUtils.sharedCacheLock) {
                val current = readSharedBootSnapshot(sharedPreferences)
                if (!isSnapshotUnchanged(snapshot, current)) {
                    Log.d("BootReceiver", "Aborting stale boot shared-alarm write; cache changed concurrently")
                    return
                }
                if (schedule.shouldClearCache || intervalToAlarm <= 0L) {
                    Log.d("BootReceiver", "⏰ Shared alarm has no valid future/grace occurrence, clearing cache")
                    clearSharedAlarmData(
                        context,
                        expectedAlarmId = sharedAlarmId,
                        expectedTriggerAtMs = snapshot.triggerAtMs,
                        expectedCacheGeneration = snapshot.cacheGeneration
                    )
                    return
                }
                val config = SharedBootConfig(
                    sharedPreferences.getInt("flutter.shared_alarm_activity", 0),
                    sharedPreferences.getInt("flutter.shared_alarm_location", 0),
                    sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0")
                        ?: "0.0,0.0",
                    sharedPreferences.getInt("flutter.shared_alarm_location_condition", 2),
                    sharedPreferences.getInt("flutter.shared_alarm_weather", 0),
                    sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]")
                        ?: "[]",
                    sharedPreferences.getInt("flutter.shared_alarm_weather_condition", 2)
                )
                val armNowMillis = System.currentTimeMillis()
                val (armInterval, fireAtMillisOverride) = resolveBootArmPlan(schedule, armNowMillis)
                val armed = AlarmUtils.scheduleAlarm(
                    context,
                    armInterval,
                    config.isActivityEnabled,
                    config.isLocationEnabled,
                    config.location,
                    config.locationConditionType,
                    config.isWeatherEnabled,
                    config.weatherTypes,
                    config.weatherConditionType,
                    true,
                    sharedAlarmId,
                    scheduledTriggerAtMsOverride = schedule.scheduledTriggerAtMs,
                    fireAtMillisOverride = fireAtMillisOverride
                )
                if (!armed) {
                    Log.e("BootReceiver", "❌ Failed to arm shared alarm $sharedAlarmId after boot")
                    return
                }
                if (schedule.shouldPersistTriggerAtMs && schedule.scheduledTriggerAtMs > 0L) {
                    val formattedTime = SimpleDateFormat("HH:mm", Locale.getDefault())
                        .format(Date(schedule.scheduledTriggerAtMs))
                    val editor = sharedPreferences.edit()
                    editor.putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, schedule.scheduledTriggerAtMs)
                    editor.putString("flutter.shared_alarm_time", formattedTime)
                    AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
                    editor.apply()
                }
                armedConfig = config
            }
            val config = armedConfig ?: return
            Log.d(
                "BootReceiver",
                "🔧 Rescheduling shared alarm with config - activity: ${config.isActivityEnabled}, location: ${config.isLocationEnabled}, weather: ${config.isWeatherEnabled}"
            )
            
            Log.d("BootReceiver", "✅ Successfully rescheduled shared alarm: $sharedAlarmTime")
            
            // Log the rescheduling
            val logdbHelper = LogDatabaseHelper(context)
            logdbHelper.insertLog(
                "Rescheduled shared alarm after device boot (ID: $sharedAlarmId)",
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 0,
                alarmID = sharedAlarmId
            )
            
        } catch (e: Exception) {
            Log.e("BootReceiver", "❌ Error rescheduling shared alarm after boot: ${e.message}")
            
            // Log the error
            val logdbHelper = LogDatabaseHelper(context)
            logdbHelper.insertLog(
                "Failed to reschedule shared alarm after boot: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
        }
    }

    private data class SharedBootConfig(
        val isActivityEnabled: Int,
        val isLocationEnabled: Int,
        val location: String,
        val locationConditionType: Int,
        val isWeatherEnabled: Int,
        val weatherTypes: String,
        val weatherConditionType: Int
    )

    private fun cancelSharedAlarmRetry(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val retryIntent = Intent(context, BootSharedAlarmRetryReceiver::class.java).apply {
            action = ACTION_RETRY_BOOT_SHARED_ALARM
        }
        val existing = PendingIntent.getBroadcast(
            context,
            REQUEST_CODE_BOOT_SHARED_RETRY,
            retryIntent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
        )
        if (existing != null) {
            alarmManager.cancel(existing)
            existing.cancel()
        }
    }
    
    private fun clearSharedAlarmData(
        context: Context,
        expectedAlarmId: String? = null,
        expectedTriggerAtMs: Long? = null,
        expectedCacheGeneration: Long? = null
    ) {
        AlarmUtils.clearSharedAlarmCacheKeys(
            context = context,
            expectedAlarmId = expectedAlarmId,
            expectedTriggerAtMs = expectedTriggerAtMs,
            expectedCacheGeneration = expectedCacheGeneration
        )
        Log.d("BootReceiver", "🧹 Cleared shared alarm data")
    }

    private fun rescheduleTimerAfterBoot(context: Context) {
        try {
            val timerdbhelper = TimerDatabaseHelper(context)
            val timerdb = timerdbhelper.readableDatabase
            val time = getLatestTimer(timerdb)
            timerdb.close()
            var notificationManager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val commonTimer = CommonTimerManager.getCommonTimer(object : TimerListener {
                override fun onTick(millisUntilFinished: Long) {
                    println(millisUntilFinished)
                    showTimerNotification(millisUntilFinished, "Timer", context)
                }

                override fun onFinish() {
                    notificationManager.cancel(1)
                }
            })
            createNotificationChannel(context)

            if (time != null) {
                // Start or stop the timer based on your requirements
                commonTimer.startTimer(time.second)
            }
        } catch (e: Exception) {
            Log.e("BootReceiver", "❌ Error rescheduling timer after boot: ${e.message}")
        }
    }

    private fun createNotificationChannel(context: Context) {

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                TimerService.TIMER_CHANNEL_ID,
                "Timer Channel",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            val notificationManager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.createNotificationChannel(channel)
        }
    }


    private fun showTimerNotification(milliseconds: Long, timerName: String, context: Context) {
        var notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val deleteIntent = Intent(context, TimerNotification::class.java)
        deleteIntent.action = "com.ccextractor.ultimate_alarm_clock.STOP_TIMERNOTIF"
        val deletePendingIntent = PendingIntent.getBroadcast(
            context, 5, deleteIntent,
            PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, TimerService.TIMER_CHANNEL_ID)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setContentText("$timerName")
            .setContentText(formatDuration(milliseconds))
            .setOnlyAlertOnce(true)
            .setDeleteIntent(deletePendingIntent)
            .build()
        notificationManager.notify(1, notification)
    }

    private fun getWeatherConditions(weatherTypes: String): String {
        return weatherTypes
    }

    private fun formatDuration(milliseconds: Long): String {
        val seconds = (milliseconds / 1000) % 60
        val minutes = (milliseconds / (1000 * 60)) % 60
        val hours = (milliseconds / (1000 * 60 * 60)) % 24

        return if (hours > 0) {
            String.format("%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            String.format("%02d:%02d", minutes, seconds)
        }
    }
}

class BootSharedAlarmRetryReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == BootReceiver.ACTION_RETRY_BOOT_SHARED_ALARM) {
            val attempt = intent.getIntExtra(BootReceiver.EXTRA_BOOT_RETRY_ATTEMPT, 1)
            BootReceiver.retrySharedAlarmAfterBoot(context, attempt)
        }
    }
}