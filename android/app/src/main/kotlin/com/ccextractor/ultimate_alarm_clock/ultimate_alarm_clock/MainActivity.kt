package com.ccextractor.ultimate_alarm_clock

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.database.Cursor
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.annotation.NonNull
import com.ccextractor.ultimate_alarm_clock.getLatestTimer
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Date
import java.util.Calendar
import java.text.SimpleDateFormat
import java.util.Locale
import android.app.NotificationChannel
import android.graphics.Color
import androidx.core.app.NotificationCompat


class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL1 = "ulticlock"
        const val CHANNEL2 = "timer"
        const val CHANNEL3 = "system_ringtones"
        const val ACTION_START_FLUTTER_APP = "com.ccextractor.ultimate_alarm_clock"
        const val EXTRA_KEY = "alarmRing"
        const val ALARM_TYPE = "isAlarm"
        const val SHARED_ALARM_KEY = "isSharedAlarm"
        private var isAlarm: String? = "true"
        private var isSharedAlarm: Boolean = false
        val alarmConfig = hashMapOf<String, Any>("shouldAlarmRing" to false, "alarmIgnore" to false, "isSharedAlarm" to false, "alarmID" to "", "scheduledTriggerAtMs" to -1L)
        private var ringtone: Ringtone? = null
        private var systemRingtone: Ringtone? = null
        private var audioManager: AudioManager? = null
        private var audioFocusRequest: AudioFocusRequest? = null
        @Volatile
        private var activeMethodChannel1: MethodChannel? = null

        fun notifyAlarmIgnoredInBackground(
            alarmID: String,
            isSharedAlarm: Boolean,
            scheduledTriggerAtMs: Long
        ) {
            val channel = activeMethodChannel1 ?: return
            Handler(Looper.getMainLooper()).post {
                try {
                    channel.invokeMethod(
                        "alarmIgnoredInBackground",
                        mapOf(
                            "alarmID" to alarmID,
                            "isSharedAlarm" to isSharedAlarm,
                            "scheduledTriggerAtMs" to scheduledTriggerAtMs
                        )
                    )
                } catch (e: Exception) {
                    Log.e("MainActivity", "Error dispatching alarmIgnoredInBackground: ${e.message}")
                }
            }
        }
        
        const val REQUEST_CODE_LOCAL_ALARM = 101
        const val REQUEST_CODE_SHARED_ALARM = 102
        const val REQUEST_CODE_LOCAL_ACTIVITY = 201
        const val REQUEST_CODE_SHARED_ACTIVITY = 202
    }
    
    private var timerNotification: TimerNotification? = null
    private var alarmManager: AlarmManager? = null
    private var lastScheduledSharedAlarmTime: Long = 0
    private var lastScheduledSharedAlarmId: String = ""
    private var lastScheduledLocalAlarmTime: Long = 0
    private var lastScheduledLocalAlarmId: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        var intentFilter = IntentFilter()
        intentFilter.addAction("com.ccextractor.ultimate_alarm_clock.START_TIMERNOTIF")
        intentFilter.addAction("com.ccextractor.ultimate_alarm_clock.STOP_TIMERNOTIF")
        timerNotification = TimerNotification()
        context.registerReceiver(timerNotification, intentFilter, Context.RECEIVER_EXPORTED)
        
        alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
    }
    
    override fun onDestroy() {
        super.onDestroy()
        activeMethodChannel1 = null
        if (timerNotification != null) {
            try {
                context.unregisterReceiver(timerNotification)
                timerNotification = null
            } catch (e: Exception) {
                Log.e("MainActivity", "Error unregistering receiver: ${e.message}")
            }
        }
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Don't add window flags globally - they will be set only when alarm rings
        var methodChannel1 = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL1)
        activeMethodChannel1 = methodChannel1
        var methodChannel2 = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL2)
        var methodChannel3 = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL3)

        val intent = intent

        if (intent != null && intent.hasExtra(EXTRA_KEY)) {
            val receivedData = intent.getStringExtra(EXTRA_KEY)
            if (receivedData == "true") {
                alarmConfig["shouldAlarmRing"] = true
            }
            isAlarm = intent.getStringExtra(ALARM_TYPE)
            alarmConfig["alarmID"] = intent.getStringExtra("alarmID") ?: ""
            alarmConfig["scheduledTriggerAtMs"] = intent.getLongExtra("scheduledTriggerAtMs", -1L)
            
            
            isSharedAlarm = intent.getBooleanExtra(SHARED_ALARM_KEY, false)
            if (isSharedAlarm) {
                alarmConfig["isSharedAlarm"] = true
                println("NATIVE RECEIVED SHARED ALARM FLAG")
            } else {
            
                alarmConfig["isSharedAlarm"] = false
                println("NATIVE RECEIVED LOCAL ALARM FLAG")
            }
            
            val cleanIntent = Intent(intent)
            cleanIntent.removeExtra(EXTRA_KEY)
            cleanIntent.removeExtra(SHARED_ALARM_KEY)
            cleanIntent.removeExtra("alarmID")
            cleanIntent.removeExtra("scheduledTriggerAtMs")
            setIntent(cleanIntent)
            println("NATIVE SAID OK")
        } else {
            println("NATIVE SAID NO")
        }

        if (isAlarm == "true") {
            val cleanIntent = Intent(intent)
            cleanIntent.removeExtra(EXTRA_KEY)
            cleanIntent.removeExtra(SHARED_ALARM_KEY)
            cleanIntent.removeExtra("alarmID")
            cleanIntent.removeExtra("scheduledTriggerAtMs")
            
            
            methodChannel1.invokeMethod("appStartup", alarmConfig)
            
            
            alarmConfig["shouldAlarmRing"] = false
            alarmConfig["isSharedAlarm"] = false
            alarmConfig["alarmID"] = ""
            alarmConfig["scheduledTriggerAtMs"] = -1L
        }

        methodChannel3.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSystemRingtones" -> {
                    val category = call.argument<String>("category") ?: "alarm"
                    val ringtones = getSystemRingtones(category)
                    result.success(ringtones)
                }
                "playSystemRingtone" -> {
                    val ringtoneUri = call.argument<String>("ringtoneUri")
                    if (ringtoneUri != null) {
                        playSystemRingtone(ringtoneUri)
                        result.success(null)
                    } else {
                        result.error("INVALID_ARGUMENT", "Ringtone URI is required", null)
                    }
                }
                "stopSystemRingtone" -> {
                    stopSystemRingtone()
                    result.success(null)
                }
                "testAudio" -> {
                    testAudioSetup()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        methodChannel2.setMethodCallHandler { call, result ->
            if (call.method == "playDefaultAlarm") {
                playDefaultAlarm(this)
                result.success(null)
            } else if (call.method == "stopDefaultAlarm") {
                stopDefaultAlarm()
                result.success(null)
            } else if (call.method == "runtimerNotif") {
                val startTimerIntent =
                    Intent("com.ccextractor.ultimate_alarm_clock.START_TIMERNOTIF")
                context.sendBroadcast(startTimerIntent)

            } else if (call.method == "clearTimerNotif") {
                val stopTimerIntent = Intent("com.ccextractor.ultimate_alarm_clock.STOP_TIMERNOTIF")
                context.sendBroadcast(stopTimerIntent)
                var notificationManager =
                    context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                notificationManager.cancel(1)
            } else {
                result.notImplemented()
            }
        }
        methodChannel1.setMethodCallHandler { call, result ->
            if (call.method == "scheduleAlarm") {
                println("FLUTTER CALLED SCHEDULE")

                val isSharedAlarm = call.argument<Boolean>("isSharedAlarm") ?: false
                val isActivityEnabled = call.argument<Boolean>("isActivityEnabled") ?: false
                val isLocationEnabled = call.argument<Boolean>("isLocationEnabled") ?: false
                val location = call.argument<String>("location") ?: ""
                val locationConditionType = call.argument<Int>("locationConditionType") ?: 2
                val isWeatherEnabled = call.argument<Boolean>("isWeatherEnabled") ?: false
                val weatherConditionType = call.argument<Int>("weatherConditionType") ?: 2
                val intervalToAlarm = call.argument<Number>("intervalToAlarm")?.toLong() ?: 0L
                val weatherTypes = call.argument<String>("weatherTypes") ?: "[]"
                val alarmID = call.argument<String>("alarmID") ?: ""
                val smartControlCombinationType = call.argument<Int>("smartControlCombinationType") ?: 0
                
                fun queryAlarmPendingIntent(shared: Boolean): PendingIntent? {
                    val code = if (shared) REQUEST_CODE_SHARED_ALARM else REQUEST_CODE_LOCAL_ALARM
                    val existingIntent = Intent(this, AlarmReceiver::class.java).apply {
                        if (shared) {
                            putExtra("isSharedAlarm", true)
                        }
                    }
                    return PendingIntent.getBroadcast(
                        this,
                        code,
                        existingIntent,
                        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                    )
                }

                val nowMillis = System.currentTimeMillis()
                val explicitTriggerAtMs =
                    call.argument<Number>("scheduledTriggerAtMs")?.toLong()?.takeIf { it > 0L }
                val firePlan = AlarmUtils.resolveNativeScheduleFirePlan(
                    explicitTriggerAtMs = explicitTriggerAtMs,
                    intervalToAlarm = intervalToAlarm,
                    nowMillis = nowMillis
                )
                if (firePlan == null) {
                    Log.w(
                        "MainActivity",
                        "Discarding stale or invalid scheduleAlarm request for $alarmID (explicitTriggerAtMs=$explicitTriggerAtMs, interval=$intervalToAlarm, now=$nowMillis)"
                    )
                    result.success(
                        mapOf(
                            "status" to "stale_discarded",
                            "scheduled" to false
                        )
                    )
                    return@setMethodCallHandler
                }
                val triggerAtMillis = firePlan.scheduledTriggerAtMs
                val fireAtMillis = firePlan.fireAtMillis
                val alarmType = if (isSharedAlarm) "shared" else "local"
                val sharedPreferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

                fun armAndPersist(): Boolean {
                    val armed = AlarmUtils.scheduleAlarm(
                        context,
                        intervalToAlarm,
                        if (isActivityEnabled) 1 else 0,
                        if (isLocationEnabled) 1 else 0,
                        location,
                        locationConditionType,
                        if (isWeatherEnabled) 1 else 0,
                        weatherTypes,
                        weatherConditionType,
                        isSharedAlarm,
                        alarmID,
                        smartControlCombinationType,
                        scheduledTriggerAtMsOverride = triggerAtMillis,
                        fireAtMillisOverride = fireAtMillis
                    )
                    if (!armed) {
                        return false
                    }

                    val editor = sharedPreferences.edit()
                    if (isSharedAlarm) {
                        editor.putBoolean("flutter.has_active_shared_alarm", true)
                        editor.putString("flutter.shared_alarm_id", alarmID)

                        // Store alarm time and the exact occurrence timestamp shared with the live intent
                        val calendar = Calendar.getInstance()
                        calendar.timeInMillis = triggerAtMillis
                        val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())
                        val alarmTime = timeFormat.format(calendar.time)
                        editor.putString("flutter.shared_alarm_time", alarmTime)
                        editor.putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, triggerAtMillis)
                        call.argument<String>("days")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_DAYS, it)
                        }
                        call.argument<String>("alarmDate")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_DATE, it)
                        }
                        call.argument<Boolean>("ringOn")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_RING_ON, it)
                        }
                        call.argument<Boolean>("isTimezoneEnabled")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, it)
                        }
                        call.argument<String>("timezoneId")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, it)
                        }
                        call.argument<String>("targetAlarmTime")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, it)
                        }
                        call.argument<String>("targetAlarmDate")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, it)
                        }
                        call.argument<String>("mainAlarmTime")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, it)
                        }
                        call.argument<Int>("memberOffsetMinutes")?.let {
                            editor.putInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, it)
                        }
                        call.argument<Boolean>("memberOffsetBefore")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, it)
                        }

                        // Store alarm configuration
                        editor.putInt("flutter.shared_alarm_activity", if (isActivityEnabled) 1 else 0)
                        editor.putInt("flutter.shared_alarm_location", if (isLocationEnabled) 1 else 0)
                        editor.putString("flutter.shared_alarm_location_data", location)
                        editor.putInt("flutter.shared_alarm_location_condition", locationConditionType)
                        editor.putInt("flutter.shared_alarm_weather", if (isWeatherEnabled) 1 else 0)
                        editor.putString("flutter.shared_alarm_weather_types", weatherTypes)
                        editor.putInt("flutter.shared_alarm_weather_condition", weatherConditionType)
                        call.argument<String>("userId")?.takeIf { it.isNotEmpty() }?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_USER_ID, it)
                        }
                        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, false)
                        editor.putString(
                            AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                            AlarmUtils.SYNC_STATE_NONE
                        )
                        editor.remove(AlarmUtils.PREF_SHARED_ALARM_FCM_ARMED_AT_MS)
                        val incomingScheduleVersion =
                            call.argument<Number>("scheduleVersion")?.toLong()
                        if (incomingScheduleVersion != null && incomingScheduleVersion > 0L) {
                            editor.putLong(
                                AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION,
                                incomingScheduleVersion
                            )
                        } else {
                            editor.remove(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION)
                        }
                        val authFetchGen =
                            call.argument<Number>("authoritativeFetchGeneration")?.toLong()
                        if (authFetchGen != null && authFetchGen > 0L) {
                            editor.putLong(AlarmUtils.PREF_SHARED_ALARM_ARMED_FETCH_GEN, authFetchGen)
                            AlarmUtils.writeAlarmFetchWatermark(
                                sharedPreferences,
                                editor,
                                alarmID,
                                authFetchGen
                            )
                        } else {
                            editor.remove(AlarmUtils.PREF_SHARED_ALARM_ARMED_FETCH_GEN)
                        }
                        AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)

                        Log.d("Scheduling shared alarm", "Time to ring: $intervalToAlarm, locationCondition: $locationConditionType, weatherCondition: $weatherConditionType")
                    } else {
                        // Store location condition type for local alarms too
                        editor.putInt("flutter.location_condition_type", locationConditionType)
                        editor.putString("flutter.set_location", location)
                        editor.putInt("flutter.weather_condition_type", weatherConditionType)

                        Log.d("Scheduling local alarm", "Time to ring: $intervalToAlarm, locationCondition: $locationConditionType, weatherCondition: $weatherConditionType")
                    }

                    editor.apply()
                    return true
                }

                if (isSharedAlarm) {
                    val authoritativeFetchFcmArmGen =
                        call.argument<Number>("authoritativeFetchFcmArmGen")?.toLong()
                    val authoritativeFetchGeneration =
                        call.argument<Number>("authoritativeFetchGeneration")?.toLong()
                    val incomingScheduleVersion =
                        call.argument<Number>("scheduleVersion")?.toLong()
                    var blockedPayload: Map<String, Any>? = null
                    var alreadyScheduled = false
                    var armed = false
                    synchronized(AlarmUtils.sharedCacheLock) {
                        val existingSharedPendingIntent = queryAlarmPendingIntent(true)
                        val syncEval = AlarmUtils.evaluateNativeSharedResync(
                            sharedPreferences = sharedPreferences,
                            expectedAlarmId = alarmID,
                            expectedTriggerAtMs = triggerAtMillis,
                            hasNativeTimer = existingSharedPendingIntent != null,
                            inMemoryAlarmId = lastScheduledSharedAlarmId,
                            inMemoryAlarmType = if (lastScheduledSharedAlarmTime > 0L) "shared" else "",
                            inMemoryTriggerAtMs = lastScheduledSharedAlarmTime,
                            authoritativeFetchFcmArmGen = authoritativeFetchFcmArmGen,
                            authoritativeFetchGeneration = authoritativeFetchGeneration,
                            incomingScheduleVersion = incomingScheduleVersion
                        )
                        if (!syncEval.shouldAllowFlutterArm) {
                            blockedPayload = mapOf(
                                "status" to "blocked_newer_native",
                                "scheduled" to false,
                                "cachedAlarmId" to syncEval.cachedAlarmId,
                                "cachedTriggerAtMs" to syncEval.cachedTriggerAtMs
                            )
                            return@synchronized
                        }
                        if (syncEval.status == AlarmUtils.NativeSharedSyncStatus.IN_SYNC) {
                            alreadyScheduled = true
                            return@synchronized
                        }
                        armed = armAndPersist()
                        if (armed) {
                            if (existingSharedPendingIntent != null && !isActivityEnabled) {
                                cancelAlarm(REQUEST_CODE_SHARED_ACTIVITY, true)
                            }
                            lastScheduledSharedAlarmTime = triggerAtMillis
                            lastScheduledSharedAlarmId = alarmID
                        }
                    }
                    if (blockedPayload != null) {
                        Log.w("MainActivity", "Blocked stale shared scheduleAlarm for $alarmID ($triggerAtMillis); newer native schedule active")
                        result.success(blockedPayload)
                        return@setMethodCallHandler
                    }
                    if (alreadyScheduled) {
                        println("SKIPPING CANCELLATION - SAME ALARM ALREADY SCHEDULED")
                        result.success(
                            mapOf(
                                "status" to "already_scheduled",
                                "scheduled" to true
                            )
                        )
                        return@setMethodCallHandler
                    }
                    if (!armed) {
                        result.error(
                            "SCHEDULE_FAILED",
                            "Failed to register shared alarm",
                            mapOf("status" to "failed", "scheduled" to false)
                        )
                        return@setMethodCallHandler
                    }
                    result.success(
                        mapOf(
                            "status" to "scheduled",
                            "scheduled" to true
                        )
                    )
                } else {
                    val existingLocalPendingIntent = queryAlarmPendingIntent(false)
                    if (existingLocalPendingIntent != null &&
                        triggerAtMillis == lastScheduledLocalAlarmTime &&
                        alarmID == lastScheduledLocalAlarmId
                    ) {
                        println("SKIPPING CANCELLATION - SAME ALARM ALREADY SCHEDULED")
                        result.success(
                            mapOf(
                                "status" to "already_scheduled",
                                "scheduled" to true
                            )
                        )
                        return@setMethodCallHandler
                    }
                    val armed = armAndPersist()
                    if (!armed) {
                        result.error(
                            "SCHEDULE_FAILED",
                            "Failed to register local alarm",
                            mapOf("status" to "failed", "scheduled" to false)
                        )
                        return@setMethodCallHandler
                    }
                    if (existingLocalPendingIntent != null && !isActivityEnabled) {
                        cancelAlarm(REQUEST_CODE_LOCAL_ACTIVITY, false)
                    }
                    lastScheduledLocalAlarmTime = triggerAtMillis
                    lastScheduledLocalAlarmId = alarmID
                    result.success(
                        mapOf(
                            "status" to "scheduled",
                            "scheduled" to true
                        )
                    )
                }
            } else if (call.method == "setAlarmWindowFlags") {
                // Set window flags when alarm is ringing
                runOnUiThread {
                    window.addFlags(
                        WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                        WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                    )
                }
                Log.d("MainActivity", "Alarm window flags set")
                result.success(null)
            } else if (call.method == "clearAlarmWindowFlags") {
                // Clear window flags when alarm is dismissed
                runOnUiThread {
                    window.clearFlags(
                        WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                        WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                    )
                }
                Log.d("MainActivity", "Alarm window flags cleared")
                result.success(null)
            } else if (call.method == "cancelAllAlarms") {
                println("FLUTTER CALLED CANCEL ALARMS")
                cancelAllAlarms()
                result.success("All alarms canceled")
            } else if (call.method == "cancelSpecificAlarm") {
                // Cancel specific alarm type (shared or local)
                val isSharedAlarm = call.argument<Boolean>("isSharedAlarm") ?: false
                println("FLUTTER CALLED CANCEL SPECIFIC ALARM: ${if (isSharedAlarm) "SHARED" else "LOCAL"}")
                cancelSpecificAlarm(isSharedAlarm)
                result.success("Specific alarm canceled")
            } else if (call.method == "bringAppToForeground") {
                bringAppToForeground(this)
                result.success(null)
            } else if (call.method == "minimizeApp") {
                minimizeApp()
                result.success(null)
            } else if (call.method == "playDefaultAlarm") {
                playDefaultAlarm(this)
                result.success(null)
            } else if (call.method == "stopDefaultAlarm") {
                stopDefaultAlarm()
                result.success(null)
            } else if (call.method == "getDeviceTimezone") {
                result.success(java.util.TimeZone.getDefault().id)
            } else if (call.method == "cancelAlarmById") {
                // Cancel alarm by specific ID
                val alarmID = call.argument<String>("alarmID") ?: ""
                val isSharedAlarm = call.argument<Boolean>("isSharedAlarm") ?: false
                
                println("FLUTTER CALLED CANCEL ALARM BY ID: $alarmID, isShared: $isSharedAlarm")
                
                // Use AlarmUtils to cancel specific alarm
                AlarmUtils.cancelAlarmById(context, alarmID, isSharedAlarm)
                if (isSharedAlarm) {
                    if (alarmID.isEmpty() || alarmID == lastScheduledSharedAlarmId) {
                        lastScheduledSharedAlarmTime = 0
                        lastScheduledSharedAlarmId = ""
                    }
                } else {
                    if (alarmID.isEmpty() || alarmID == lastScheduledLocalAlarmId) {
                        lastScheduledLocalAlarmTime = 0
                        lastScheduledLocalAlarmId = ""
                    }
                }
                
                result.success("Alarm canceled by ID")
            } else if (call.method == "updateSharedAlarmCache") {
                // Update shared alarm cache for persistence
                val alarmTime = call.argument<String>("alarmTime") ?: ""
                val alarmID = call.argument<String>("alarmID") ?: ""
                val intervalToAlarm = call.argument<Number>("intervalToAlarm")?.toLong() ?: 0L
                val isActivityEnabled = call.argument<Boolean>("isActivityEnabled") ?: false
                val isLocationEnabled = call.argument<Boolean>("isLocationEnabled") ?: false
                val location = call.argument<String>("location") ?: "0.0,0.0"
                val locationConditionType = call.argument<Int>("locationConditionType") ?: 2
                val isWeatherEnabled = call.argument<Boolean>("isWeatherEnabled") ?: false
                val weatherTypes = call.argument<String>("weatherTypes") ?: "[]"
                val weatherConditionType = call.argument<Int>("weatherConditionType") ?: 2
                
                Log.d("MainActivity", "Updating shared alarm cache with time: $alarmTime, ID: $alarmID, locationCondition: $locationConditionType")
                
                val sharedPreferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                var blockedByFcm = false
                synchronized(AlarmUtils.sharedCacheLock) {
                    val previousActive =
                        sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
                    val previousTrigger =
                        sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
                    val previousId =
                        sharedPreferences.getString("flutter.shared_alarm_id", "") ?: ""
                    val previousFcmFlag =
                        sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, false)
                    val previousSyncState =
                        sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE, "") ?: ""
                    val previousScheduleVersion =
                        sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION, -1L)
                    val previousDays = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_DAYS, null)
                    val previousHasMetadata = !previousDays.isNullOrEmpty()
                    val previousMetaKey = if (previousHasMetadata) {
                        AlarmUtils.canonicalScheduleMetadataKey(
                            days = previousDays,
                            alarmDate = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_DATE, ""),
                            ringOn = if (sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_RING_ON, false)) 1 else 0,
                            isTimezoneEnabled = if (sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, false)) 1 else 0,
                            timezoneId = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, ""),
                            targetAlarmTime = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, null),
                            targetAlarmDate = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, null),
                            mainAlarmTime = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, null),
                            offsetMinutes = sharedPreferences.getInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, 0),
                            isOffsetBefore = sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, true)
                        )
                    } else {
                        null
                    }
                    val sharedPendingIntent = PendingIntent.getBroadcast(
                        this,
                        REQUEST_CODE_SHARED_ALARM,
                        Intent(this, AlarmReceiver::class.java).apply {
                            putExtra("isSharedAlarm", true)
                        },
                        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                    )
                    val explicitTriggerAtMs =
                        call.argument<Number>("scheduledTriggerAtMs")?.toLong()?.takeIf { it > 0L }
                    val cachedTriggerAtMs =
                        explicitTriggerAtMs ?: if (intervalToAlarm > 0L) System.currentTimeMillis() + intervalToAlarm else -1L
                    val incomingScheduleVersion =
                        call.argument<Number>("scheduleVersion")?.toLong()
                    val incomingDays = call.argument<String>("days")
                    val incomingMetaKey = if (!incomingDays.isNullOrEmpty()) {
                        AlarmUtils.canonicalScheduleMetadataKey(
                            days = incomingDays,
                            alarmDate = call.argument<String>("alarmDate") ?: "",
                            ringOn = if (call.argument<Boolean>("ringOn") == true) 1 else 0,
                            isTimezoneEnabled = if (call.argument<Boolean>("isTimezoneEnabled") == true) 1 else 0,
                            timezoneId = call.argument<String>("timezoneId") ?: "",
                            targetAlarmTime = call.argument<String>("targetAlarmTime"),
                            targetAlarmDate = call.argument<String>("targetAlarmDate"),
                            mainAlarmTime = call.argument<String>("mainAlarmTime"),
                            offsetMinutes = call.argument<Int>("memberOffsetMinutes") ?: 0,
                            isOffsetBefore = call.argument<Boolean>("memberOffsetBefore") ?: true
                        )
                    } else {
                        null
                    }
                    if (previousActive &&
                        previousId == alarmID &&
                        previousScheduleVersion > 0L &&
                        incomingScheduleVersion != null &&
                        incomingScheduleVersion > 0L &&
                        incomingScheduleVersion < previousScheduleVersion
                    ) {
                        blockedByFcm = true
                        return@synchronized
                    }
                    val auth = AlarmUtils.evaluateCacheUpdateAuthorization(
                        previousActive = previousActive,
                        previousId = previousId,
                        previousTriggerAtMs = previousTrigger,
                        previousSyncState = previousSyncState,
                        fcmRescheduledFlag = previousFcmFlag,
                        hasNativeTimer = sharedPendingIntent != null,
                        incomingId = alarmID,
                        incomingTriggerAtMs = cachedTriggerAtMs,
                        previousScheduleVersion = previousScheduleVersion,
                        incomingScheduleVersion = incomingScheduleVersion,
                        previousHasScheduleMetadata = previousHasMetadata,
                        previousScheduleMetadataKey = previousMetaKey,
                        incomingScheduleMetadataKey = incomingMetaKey
                    )
                    if (auth == AlarmUtils.CacheUpdateAuthorization.BLOCKED_FCM_PROTECTED) {
                        blockedByFcm = true
                        return@synchronized
                    }
                    val editor = sharedPreferences.edit()
                    editor.putBoolean("flutter.has_active_shared_alarm", true)
                    editor.putString("flutter.shared_alarm_id", alarmID)
                    val isLegacyEnrichOnly =
                        auth == AlarmUtils.CacheUpdateAuthorization.ALLOW_METADATA_ENRICH_KEEP_FCM
                    if (isLegacyEnrichOnly) {
                        editor.putString("flutter.shared_alarm_time", alarmTime)
                        editor.putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, previousTrigger)
                        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                        editor.putString(
                            AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                            AlarmUtils.SYNC_STATE_FCM_ARMED
                        )
                    } else {
                        editor.putString("flutter.shared_alarm_time", alarmTime)
                        if (cachedTriggerAtMs > 0L) {
                            editor.putLong(
                                AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS,
                                cachedTriggerAtMs
                            )
                        } else {
                            editor.remove(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS)
                        }
                        if (incomingScheduleVersion != null && incomingScheduleVersion > 0L) {
                            editor.putLong(
                                AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION,
                                incomingScheduleVersion
                            )
                        } else if (previousId != alarmID) {
                            editor.remove(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION)
                        }
                        if (previousTrigger != cachedTriggerAtMs ||
                            previousId != alarmID ||
                            cachedTriggerAtMs != lastScheduledSharedAlarmTime ||
                            alarmID != lastScheduledSharedAlarmId
                        ) {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                            editor.putString(
                                AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                                AlarmUtils.SYNC_STATE_CACHE_UPDATED
                            )
                        }
                    }
                    call.argument<String>("userId")?.takeIf { it.isNotEmpty() }?.let {
                        if (!isLegacyEnrichOnly ||
                            sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_USER_ID, "").isNullOrEmpty()
                        ) {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_USER_ID, it)
                        }
                    }
                    if (!isLegacyEnrichOnly) {
                        call.argument<String>("days")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_DAYS, it)
                        }
                        call.argument<String>("alarmDate")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_DATE, it)
                        }
                        call.argument<Boolean>("ringOn")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_RING_ON, it)
                        }
                        call.argument<Boolean>("isTimezoneEnabled")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, it)
                        }
                        call.argument<String>("timezoneId")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, it)
                        }
                        call.argument<String>("targetAlarmTime")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, it)
                        }
                        call.argument<String>("targetAlarmDate")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, it)
                        }
                        call.argument<String>("mainAlarmTime")?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, it)
                        }
                        call.argument<Int>("memberOffsetMinutes")?.let {
                            editor.putInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, it)
                        }
                        call.argument<Boolean>("memberOffsetBefore")?.let {
                            editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, it)
                        }
                    } else if (!previousHasMetadata) {
                        call.argument<String>("days")?.takeIf { it.length == 7 }?.let {
                            editor.putString(AlarmUtils.PREF_SHARED_ALARM_DAYS, it)
                        }
                        if (!sharedPreferences.contains(AlarmUtils.PREF_SHARED_ALARM_DATE)) {
                            call.argument<String>("alarmDate")?.let {
                                editor.putString(AlarmUtils.PREF_SHARED_ALARM_DATE, it)
                            }
                        }
                        if (!sharedPreferences.contains(AlarmUtils.PREF_SHARED_ALARM_RING_ON)) {
                            call.argument<Boolean>("ringOn")?.let {
                                editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_RING_ON, it)
                            }
                        }
                        if (!sharedPreferences.contains(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED)) {
                            call.argument<Boolean>("isTimezoneEnabled")?.let {
                                editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, it)
                            }
                        }
                        if (sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, "").isNullOrEmpty()) {
                            call.argument<String>("timezoneId")?.let {
                                editor.putString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, it)
                            }
                        }
                        if (sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, "").isNullOrEmpty()) {
                            call.argument<String>("targetAlarmTime")?.let {
                                editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, it)
                            }
                        }
                        if (sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, "").isNullOrEmpty()) {
                            call.argument<String>("targetAlarmDate")?.let {
                                editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, it)
                            }
                        }
                        if (sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, "").isNullOrEmpty()) {
                            call.argument<String>("mainAlarmTime")?.let {
                                editor.putString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, it)
                            }
                        }
                        if (!sharedPreferences.contains(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES)) {
                            call.argument<Int>("memberOffsetMinutes")?.let {
                                editor.putInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, it)
                            }
                        }
                        if (!sharedPreferences.contains(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE)) {
                            call.argument<Boolean>("memberOffsetBefore")?.let {
                                editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, it)
                            }
                        }
                    }
                    editor.putInt("flutter.shared_alarm_activity", if (isActivityEnabled) 1 else 0)
                    editor.putInt("flutter.shared_alarm_location", if (isLocationEnabled) 1 else 0)
                    editor.putString("flutter.shared_alarm_location_data", location)
                    editor.putInt("flutter.shared_alarm_location_condition", locationConditionType)
                    editor.putInt("flutter.shared_alarm_weather", if (isWeatherEnabled) 1 else 0)
                    editor.putString("flutter.shared_alarm_weather_types", weatherTypes)
                    editor.putInt("flutter.shared_alarm_weather_condition", weatherConditionType)
                    AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
                    editor.apply()
                }
                if (blockedByFcm) {
                    Log.w("MainActivity", "Blocked cache-only write for $alarmID; newer FCM_ARMED trigger protected")
                    result.success(
                        mapOf(
                            "status" to "blocked_fcm_protected",
                            "updated" to false
                        )
                    )
                } else {
                    Log.d("MainActivity", "Successfully updated shared alarm cache")
                    result.success("Shared alarm cache updated")
                }
            } else if (call.method == "getSharedAlarmCacheState") {
                val reserveFetchSeq = call.argument<Boolean>("reserveFetchSeq") ?: true
                val sharedPreferences =
                    context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val baseline = AlarmUtils.beginSharedAlarmFetch(
                    sharedPreferences = sharedPreferences,
                    reserveFetchSeq = reserveFetchSeq
                )
                result.success(
                    mapOf(
                        "cacheGeneration" to baseline.cacheGeneration,
                        "fcmArmGeneration" to baseline.fcmArmGeneration,
                        "fetchGeneration" to baseline.fetchGeneration
                    )
                )
            } else if (call.method == "hasPendingNativeSharedResync") {
                val expectedAlarmId = call.argument<String>("alarmID")
                val expectedTriggerAtMs =
                    call.argument<Number>("scheduledTriggerAtMs")?.toLong()
                val authoritativeFetchFcmArmGen =
                    call.argument<Number>("authoritativeFetchFcmArmGen")?.toLong()
                val authoritativeFetchGeneration =
                    call.argument<Number>("authoritativeFetchGeneration")?.toLong()
                val incomingScheduleVersion =
                    call.argument<Number>("scheduleVersion")?.toLong()
                val sharedPreferences =
                    context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val eval = synchronized(AlarmUtils.sharedCacheLock) {
                    val sharedPendingIntent = PendingIntent.getBroadcast(
                        this,
                        REQUEST_CODE_SHARED_ALARM,
                        Intent(this, AlarmReceiver::class.java).apply {
                            putExtra("isSharedAlarm", true)
                        },
                        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                    )
                    AlarmUtils.evaluateNativeSharedResync(
                        sharedPreferences = sharedPreferences,
                        expectedAlarmId = expectedAlarmId,
                        expectedTriggerAtMs = expectedTriggerAtMs,
                        hasNativeTimer = sharedPendingIntent != null,
                        inMemoryAlarmId = lastScheduledSharedAlarmId,
                        inMemoryAlarmType = if (lastScheduledSharedAlarmTime > 0L) "shared" else "",
                        inMemoryTriggerAtMs = lastScheduledSharedAlarmTime,
                        authoritativeFetchFcmArmGen = authoritativeFetchFcmArmGen,
                        authoritativeFetchGeneration = authoritativeFetchGeneration,
                        incomingScheduleVersion = incomingScheduleVersion
                    )
                }
                result.success(
                    mapOf(
                        "needsResync" to eval.needsResync,
                        "hasNewerNativeSchedule" to eval.hasNewerNativeSchedule,
                        "missingNativeTimer" to
                            (eval.status == AlarmUtils.NativeSharedSyncStatus.MISSING_NATIVE_TIMER),
                        "cachedAlarmId" to eval.cachedAlarmId,
                        "cachedTriggerAtMs" to eval.cachedTriggerAtMs,
                        "cacheGeneration" to eval.cacheGeneration,
                        "fcmArmGeneration" to eval.fcmArmGeneration
                    )
                )
            } else if (call.method == "clearSharedAlarmCache") {
                val expectedAlarmId = call.argument<String>("alarmID")
                val expectedTriggerAtMs =
                    call.argument<Number>("scheduledTriggerAtMs")?.toLong()?.takeIf { it > 0L }
                val expectedCacheGeneration =
                    call.argument<Number>("expectedCacheGeneration")?.toLong()
                val authoritativeFetchGeneration =
                    call.argument<Number>("authoritativeFetchGeneration")?.toLong()
                val expectedScheduleVersion =
                    call.argument<Number>("expectedScheduleVersion")?.toLong()
                val cleared = AlarmUtils.clearSharedAlarmCacheKeys(
                    this,
                    expectedAlarmId = expectedAlarmId,
                    expectedTriggerAtMs = expectedTriggerAtMs,
                    expectedCacheGeneration = expectedCacheGeneration,
                    authoritativeFetchGeneration = authoritativeFetchGeneration,
                    expectedScheduleVersion = expectedScheduleVersion
                )
                if (cleared && (expectedAlarmId.isNullOrEmpty() || expectedAlarmId == lastScheduledSharedAlarmId)) {
                    lastScheduledSharedAlarmTime = 0
                    lastScheduledSharedAlarmId = ""
                }
                Log.d("MainActivity", "Cleared shared alarm cache ($cleared) for alarmID=$expectedAlarmId, triggerAtMs=$expectedTriggerAtMs")
                result.success(cleared)
            } else if (call.method == "drainPendingIgnoredAlarms" ||
                call.method == "getPendingIgnoredAlarms") {
                result.success(AlarmUtils.getPendingIgnoredAlarms(this))
            } else if (call.method == "acknowledgePendingIgnoredAlarm") {
                val alarmID = call.argument<String>("alarmID") ?: ""
                val isShared = call.argument<Boolean>("isSharedAlarm") ?: false
                val triggerAtMs = call.argument<Number>("scheduledTriggerAtMs")?.toLong() ?: -1L
                val acked = AlarmUtils.acknowledgePendingIgnoredAlarm(
                    context = this,
                    alarmID = alarmID,
                    isSharedAlarm = isShared,
                    scheduledTriggerAtMs = triggerAtMs
                )
                result.success(acked)
            } else if (call.method == "showAlarmUpdateNotification") {
                // Show notification for alarm updates
                val title = call.argument<String>("title") ?: "Alarm Updated"
                val message = call.argument<String>("message") ?: "Your shared alarm has been updated"
                val alarmTime = call.argument<String>("alarmTime") ?: ""
                
                showAlarmUpdateNotification(title, message, alarmTime)
                result.success(null)
            } else if (call.method == "checkPersistedSharedAlarm") {
                // Check for persisted shared alarm data
                val sharedPreferences = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val persistedAlarmData = synchronized(AlarmUtils.sharedCacheLock) {
                    val hasActiveSharedAlarm =
                        sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
                    if (!hasActiveSharedAlarm) {
                        null
                    } else {
                        val alarmTime = sharedPreferences.getString("flutter.shared_alarm_time", "")
                        val alarmId = sharedPreferences.getString("flutter.shared_alarm_id", "")
                        val scheduledTriggerAtMs =
                            sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
                        val isActivityEnabled =
                            sharedPreferences.getInt("flutter.shared_alarm_activity", 0) == 1
                        val isLocationEnabled =
                            sharedPreferences.getInt("flutter.shared_alarm_location", 0) == 1
                        val location =
                            sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0")
                                ?: "0.0,0.0"
                        val isWeatherEnabled =
                            sharedPreferences.getInt("flutter.shared_alarm_weather", 0) == 1
                        val weatherTypes =
                            sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]")
                                ?: "[]"
                        mapOf(
                            "hasActiveSharedAlarm" to true,
                            "alarmTime" to alarmTime,
                            "alarmId" to alarmId,
                            "scheduledTriggerAtMs" to scheduledTriggerAtMs,
                            "isActivityEnabled" to isActivityEnabled,
                            "isLocationEnabled" to isLocationEnabled,
                            "location" to location,
                            "isWeatherEnabled" to isWeatherEnabled,
                            "weatherTypes" to weatherTypes
                        )
                    }
                }
                if (persistedAlarmData != null) {
                    Log.d("MainActivity", "Found persisted shared alarm: $persistedAlarmData")
                    result.success(persistedAlarmData)
                } else {
                    Log.d("MainActivity", "No persisted shared alarm found")
                    result.success(null)
                }
            } else {
                result.notImplemented()
            }
        }
    }


    fun bringAppToForeground(context: Context) {
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager?
        val appTasks = activityManager?.appTasks
        appTasks?.forEach { task ->
            if (task.taskInfo.baseIntent.component?.packageName == context.packageName) {
                task.moveToFront()
                return@forEach
            }
        }
    }


    private fun minimizeApp() {
        moveTaskToBack(true)
    }

    private fun cancelAllAlarms() {
        
        cancelAlarm(REQUEST_CODE_LOCAL_ALARM, false)
        cancelAlarm(REQUEST_CODE_SHARED_ALARM, true)
        cancelAlarm(REQUEST_CODE_LOCAL_ACTIVITY, false)
        cancelAlarm(REQUEST_CODE_SHARED_ACTIVITY, true)
        
        
        clearSharedAlarmData()
        
        lastScheduledSharedAlarmTime = 0
        lastScheduledSharedAlarmId = ""
        lastScheduledLocalAlarmTime = 0
        lastScheduledLocalAlarmId = ""
        
        Log.d("MainActivity", "All alarms canceled")
    }
    
    private fun cancelSpecificAlarm(isShared: Boolean) {
        Log.d("MainActivity", "===== CANCELING SPECIFIC ALARM: ${if (isShared) "SHARED" else "LOCAL"} =====")
        
        if (isShared) {
            cancelAlarm(REQUEST_CODE_SHARED_ALARM, true)
            cancelAlarm(REQUEST_CODE_SHARED_ACTIVITY, true)
            clearSharedAlarmData() // Clear shared alarm data since it just rang
            lastScheduledSharedAlarmTime = 0
            lastScheduledSharedAlarmId = ""
            Log.d("MainActivity", "Shared alarm canceled - Local alarms should be preserved")
            
            
            try {
                val pendingIntent = PendingIntent.getBroadcast(
                    this,
                    REQUEST_CODE_LOCAL_ALARM,
                    Intent(this, AlarmReceiver::class.java),
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                )
                if (pendingIntent != null) {
                    Log.d("MainActivity", "CONFIRMED: Local alarm is still active after shared alarm cancellation")
                } else {
                    Log.d("MainActivity", "WARNING: No local alarm found after shared alarm cancellation")
                }
            } catch (e: Exception) {
                Log.e("MainActivity", "Error checking for local alarms: ${e.message}")
            }
        } else {
            // Cancel only the local alarm that just rang
            cancelAlarm(REQUEST_CODE_LOCAL_ALARM, false)
            cancelAlarm(REQUEST_CODE_LOCAL_ACTIVITY, false)
            lastScheduledLocalAlarmTime = 0
            lastScheduledLocalAlarmId = ""
            Log.d("MainActivity", "Local alarm canceled - Shared alarms should be preserved")
            
            
            try {
                val pendingIntent = PendingIntent.getBroadcast(
                    this,
                    REQUEST_CODE_SHARED_ALARM,
                    Intent(this, AlarmReceiver::class.java).apply {
                        putExtra("isSharedAlarm", true)
                    },
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                )
                if (pendingIntent != null) {
                    Log.d("MainActivity", "CONFIRMED: Shared alarm is still active after local alarm cancellation")
                } else {
                    Log.d("MainActivity", "WARNING: No shared alarm found after local alarm cancellation")
                }
            } catch (e: Exception) {
                Log.e("MainActivity", "Error checking for shared alarms: ${e.message}")
            }
        }
    }
    
    private fun clearSharedAlarmData() {
        AlarmUtils.clearSharedAlarmCacheKeys(context)
        Log.d("MainActivity", "Cleared shared alarm data")
    }
    
    private fun cancelAlarm(requestCode: Int, isShared: Boolean) {
        Log.d("MainActivity", "Attempting to cancel alarm with request code: $requestCode, isShared: $isShared")
        val logdbHelper = LogDatabaseHelper(this)
        
        val intent = Intent(this, AlarmReceiver::class.java).apply {
            if (isShared) {
                putExtra("isSharedAlarm", true)
            }
        }
        
        
        val checkIntent = PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
        )
        
        if (checkIntent == null) {
            Log.d("MainActivity", "No alarm found to cancel for request code: $requestCode, isShared: $isShared")
            val alarmType = if (isShared) "shared" else "local"
            logdbHelper.insertLog(
                "No $alarmType alarm found to cancel (request code: $requestCode)",
                status = LogDatabaseHelper.Status.WARNING,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
            return
        }
        
        try {
            alarmManager?.cancel(checkIntent)
            checkIntent.cancel()
            Log.d("MainActivity", "Successfully canceled alarm with request code: $requestCode, isShared: $isShared")
            
            // Log successful cancellation
            val alarmType = if (isShared) "shared" else "local"
            logdbHelper.insertLog(
                "Successfully cancelled $alarmType alarm (request code: $requestCode)",
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
        } catch (e: Exception) {
            Log.e("MainActivity", "Error canceling alarm: ${e.message}")
            logdbHelper.insertLog(
                "Failed to cancel alarm (request code: $requestCode): ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
        }
    }

    private fun playDefaultAlarm(context: Context) {
        val alarmUri: Uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        ringtone = RingtoneManager.getRingtone(context, alarmUri)
        ringtone?.play()
    }

    private fun stopDefaultAlarm() {
        ringtone?.stop()
    }

    private fun openAndroidPermissionsMenu() {
        val intent = Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS)
        intent.data = Uri.parse("package:${packageName}")
        startActivity(intent)
    }

    private fun scheduleAlarmInternal(
        intervalToAlarm: Long,
        isActivity: Int,
        isLocation: Int,
        location: String,
        locationConditionType: Int,
        isWeather: Int,
        weatherTypesJson: String,
        weatherConditionType: Int,
        isShared: Boolean,
        alarmID: String = "",
        scheduledTriggerAtMsOverride: Long? = null
    ) {
        val triggerAtMillis =
            scheduledTriggerAtMsOverride?.takeIf { it > 0L }
                ?: (System.currentTimeMillis() + intervalToAlarm)
        val alarmType = if (isShared) "shared" else "local"
        val currentTrackedTime =
            if (isShared) lastScheduledSharedAlarmTime else lastScheduledLocalAlarmTime
        val currentTrackedId =
            if (isShared) lastScheduledSharedAlarmId else lastScheduledLocalAlarmId
        
        if (triggerAtMillis == currentTrackedTime && alarmID == currentTrackedId) {
            Log.d("MainActivity", "Skipping duplicate alarm schedule: $alarmType at ${Date(triggerAtMillis)}")
            return
        }
        
        val intent = Intent(this, AlarmReceiver::class.java).apply {
            putExtra("isActivity", isActivity)
            putExtra("isLocation", isLocation)
            putExtra("location", location)
            putExtra("locationConditionType", locationConditionType)
            putExtra("isWeather", isWeather)
            putExtra("weatherTypes", weatherTypesJson)
            putExtra("weatherConditionType", weatherConditionType)
            if (isShared) {
                putExtra("isSharedAlarm", true)
            }
            if (alarmID.isNotEmpty()) {
                putExtra("alarmID", alarmID)
            }
            putExtra("scheduledTriggerAtMs", triggerAtMillis)
        }
        
        val requestCode = if (isShared) REQUEST_CODE_SHARED_ALARM else REQUEST_CODE_LOCAL_ALARM
        
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )
        
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager?.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            } else {
                alarmManager?.setExact(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            }
            
            if (isShared) {
                lastScheduledSharedAlarmTime = triggerAtMillis
                lastScheduledSharedAlarmId = alarmID
            } else {
                lastScheduledLocalAlarmTime = triggerAtMillis
                lastScheduledLocalAlarmId = alarmID
            }
            
            Log.d("MainActivity", "$alarmType alarm scheduled for ${Date(triggerAtMillis)}")
            
            if (isActivity == 1) {
                scheduleActivityMonitoring(isShared, triggerAtMillis)
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "Error scheduling $alarmType alarm: ${e.message}")
        }
    }
    
    private fun scheduleActivityMonitoring(isShared: Boolean, triggerAtMillis: Long) {
        val activityCheckIntent = Intent(this, ScreenMonitorService::class.java).apply {
            if (isShared) {
                putExtra("isSharedAlarm", true)
            }
        }
        
        val requestCode = if (isShared) REQUEST_CODE_SHARED_ACTIVITY else REQUEST_CODE_LOCAL_ACTIVITY
        
        val pendingActivityCheckIntent = PendingIntent.getService(
            this,
            requestCode,
            activityCheckIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        )
        
        val activityCheckTime = triggerAtMillis - (15 * 60 * 1000)
        
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager?.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    activityCheckTime,
                    pendingActivityCheckIntent
                )
            } else {
                alarmManager?.setExact(
                    AlarmManager.RTC_WAKEUP,
                    activityCheckTime,
                    pendingActivityCheckIntent
                )
            }
            
            val alarmType = if (isShared) "shared" else "local"
            Log.d("MainActivity", "Activity monitoring for $alarmType alarm scheduled for ${Date(activityCheckTime)}")
        } catch (e: Exception) {
            Log.e("MainActivity", "Error scheduling activity monitoring: ${e.message}")
        }
    }

    private fun scheduleNextAlarm() {
        try {
            val profile = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.profile", "Default") ?: "Default"
            
            val nextAlarm = determineNextAlarm(context, profile)
            
            if (nextAlarm == null) {
                Log.d("MainActivity", "No alarms to schedule")
                return
            }
            
            val intervalToAlarm = nextAlarm["interval"] as Long
            val isActivity = nextAlarm["isActivity"] as Int
            val isLocation = nextAlarm["isLocation"] as Int
            val location = nextAlarm["location"] as String
            val locationConditionType = nextAlarm["locationConditionType"] as? Int ?: 2
            val isWeather = nextAlarm["isWeather"] as Int
            val weatherTypes = nextAlarm["weatherTypes"] as String
            val weatherConditionType = nextAlarm["weatherConditionType"] as? Int ?: 2
            val isShared = nextAlarm["isSharedAlarm"] as Boolean
            val alarmID = nextAlarm["alarmID"] as? String ?: ""
            val scheduledTriggerAtMs = nextAlarm["scheduledTriggerAtMs"] as? Long
            
            Log.d("MainActivity", "Scheduling next alarm: isShared=$isShared, interval=$intervalToAlarm, alarmID=$alarmID")
            
            scheduleAlarmInternal(
                intervalToAlarm,
                isActivity,
                isLocation,
                location,
                locationConditionType,
                isWeather,
                weatherTypes,
                weatherConditionType,
                isShared,
                alarmID,
                scheduledTriggerAtMs
            )
            
            Log.d("MainActivity", "Successfully scheduled ${if (isShared) "shared" else "local"} alarm")
        } catch (e: Exception) {
            Log.e("MainActivity", "Error scheduling next alarm: ${e.message}")
        }
    }

    private fun getSystemRingtones(category: String): List<Map<String, String>> {
        val ringtonesList = mutableListOf<Map<String, String>>()
        val seenTitles = mutableSetOf<String>()
        
        val ringtoneType = when (category.lowercase()) {
            "alarm" -> RingtoneManager.TYPE_ALARM
            "notification" -> RingtoneManager.TYPE_NOTIFICATION
            "ringtone" -> RingtoneManager.TYPE_RINGTONE
            else -> RingtoneManager.TYPE_ALARM
        }
        
        val ringtoneManager = RingtoneManager(this)
        ringtoneManager.setType(ringtoneType)
        
        val cursor: Cursor = ringtoneManager.cursor
        
        while (cursor.moveToNext()) {
            val title = cursor.getString(RingtoneManager.TITLE_COLUMN_INDEX)
            val uri = ringtoneManager.getRingtoneUri(cursor.position)
            val id = cursor.getString(RingtoneManager.ID_COLUMN_INDEX)
            
            if (title != null && uri != null && !seenTitles.contains(title)) {
                seenTitles.add(title)
                val ringtoneMap = mapOf(
                    "title" to title,
                    "uri" to uri.toString(),
                    "id" to (id ?: ""),
                    "category" to category
                )
                ringtonesList.add(ringtoneMap)
            }
        }
        
        cursor.close()
        return ringtonesList
    }
    
    private fun requestAudioFocus(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ALARM)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            
            audioFocusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(audioAttributes)
                .setAcceptsDelayedFocusGain(false)
                .setWillPauseWhenDucked(false)
                .build()
                
            audioManager?.requestAudioFocus(audioFocusRequest!!) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        } else {
            @Suppress("DEPRECATION")
            audioManager?.requestAudioFocus(
                null,
                AudioManager.STREAM_ALARM,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
            ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        }
    }
    
    private fun abandonAudioFocus() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { audioManager?.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audioManager?.abandonAudioFocus(null)
        }
    }

    private fun playSystemRingtone(ringtoneUri: String) {
        try {
            stopSystemRingtone()
            
            
            if (!requestAudioFocus()) {
                Log.w("SystemRingtone", "Could not gain audio focus")
            }
            
            val uri = Uri.parse(ringtoneUri)
            systemRingtone = RingtoneManager.getRingtone(this, uri)
            
            if (systemRingtone == null) {
                Log.e("SystemRingtone", "Failed to create ringtone from URI: $ringtoneUri")
                playFallbackAlarm()
                return
            }
            
            
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                systemRingtone?.audioAttributes = audioAttributes
                systemRingtone?.isLooping = true
            }
            
            
            val alarmVolume = audioManager?.getStreamVolume(AudioManager.STREAM_ALARM) ?: 0
            val maxAlarmVolume = audioManager?.getStreamMaxVolume(AudioManager.STREAM_ALARM) ?: 1
            
            if (alarmVolume == 0) {
                // Set to 50% of max volume if currently muted
                audioManager?.setStreamVolume(
                    AudioManager.STREAM_ALARM, 
                    maxAlarmVolume / 2, 
                    0
                )
                Log.i("SystemRingtone", "Alarm volume was muted, set to 50%")
            }
            
            Log.i("SystemRingtone", "Playing system ringtone: $ringtoneUri, Volume: $alarmVolume/$maxAlarmVolume")
            systemRingtone?.play()
            
        } catch (e: Exception) {
            Log.e("SystemRingtone", "Error playing system ringtone: ${e.message}")
            playFallbackAlarm()
        }
    }
    
    private fun playFallbackAlarm() {
        try {
            val defaultAlarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            systemRingtone = RingtoneManager.getRingtone(this, defaultAlarmUri)
            
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                systemRingtone?.audioAttributes = audioAttributes
                systemRingtone?.isLooping = true
            }
            
            systemRingtone?.play()
            Log.i("SystemRingtone", "Playing fallback default alarm")
        } catch (fallbackException: Exception) {
            Log.e("SystemRingtone", "Fallback alarm also failed: ${fallbackException.message}")
        }
    }
    
    private fun stopSystemRingtone() {
        try {
            systemRingtone?.stop()
            systemRingtone = null
            abandonAudioFocus()
            Log.i("SystemRingtone", "Stopped system ringtone and abandoned audio focus")
        } catch (e: Exception) {
            Log.e("SystemRingtone", "Error stopping system ringtone: ${e.message}")
        }
    }

    private fun testAudioSetup() {
        Log.i("SystemRingtone", "=== AUDIO DIAGNOSTICS ===")
        
        
        val am = audioManager
        if (am == null) {
            Log.e("SystemRingtone", "AudioManager is null!")
            return
        }
        
        // Check volumes
        val alarmVolume = am.getStreamVolume(AudioManager.STREAM_ALARM)
        val maxAlarmVolume = am.getStreamMaxVolume(AudioManager.STREAM_ALARM)
        val musicVolume = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        val maxMusicVolume = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val ringVolume = am.getStreamVolume(AudioManager.STREAM_RING)
        val maxRingVolume = am.getStreamMaxVolume(AudioManager.STREAM_RING)
        
        Log.i("SystemRingtone", "Alarm Volume: $alarmVolume/$maxAlarmVolume")
        Log.i("SystemRingtone", "Music Volume: $musicVolume/$maxMusicVolume")
        Log.i("SystemRingtone", "Ring Volume: $ringVolume/$maxRingVolume")
        
        
        val ringerMode = am.ringerMode
        val ringerModeText = when (ringerMode) {
            AudioManager.RINGER_MODE_SILENT -> "SILENT"
            AudioManager.RINGER_MODE_VIBRATE -> "VIBRATE"
            AudioManager.RINGER_MODE_NORMAL -> "NORMAL"
            else -> "UNKNOWN($ringerMode)"
        }
        Log.i("SystemRingtone", "Ringer Mode: $ringerModeText")
        
        
        try {
            val defaultAlarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            Log.i("SystemRingtone", "Default alarm URI: $defaultAlarmUri")
            
            val testRingtone = RingtoneManager.getRingtone(this, defaultAlarmUri)
            if (testRingtone != null) {
                Log.i("SystemRingtone", "Default alarm ringtone created successfully")
                
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    val audioAttributes = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    testRingtone.audioAttributes = audioAttributes
                    Log.i("SystemRingtone", "Audio attributes set")
                }
                
                requestAudioFocus()
                testRingtone.play()
                Log.i("SystemRingtone", "Test alarm started")
                
                // Stop after 3 seconds
                android.os.Handler(mainLooper).postDelayed({
                    testRingtone.stop()
                    abandonAudioFocus()
                    Log.i("SystemRingtone", "Test alarm stopped")
                }, 3000)
                
            } else {
                Log.e("SystemRingtone", "Failed to create test ringtone")
            }
        } catch (e: Exception) {
            Log.e("SystemRingtone", "Test audio failed: ${e.message}")
        }
        
        Log.i("SystemRingtone", "=== END DIAGNOSTICS ===")
    }

    private fun showAlarmUpdateNotification(title: String, message: String, alarmTime: String) {
        try {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            
            
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    "alarm_updates",
                    "Alarm Updates",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Notifications for shared alarm updates"
                    enableLights(true)
                    lightColor = Color.BLUE
                    enableVibration(true)
                    vibrationPattern = longArrayOf(100, 200, 300, 400)
                }
                notificationManager.createNotificationChannel(channel)
            }
            
            
            val notification = NotificationCompat.Builder(this, "alarm_updates")
                .setContentTitle(title)
                .setContentText(message)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setStyle(NotificationCompat.BigTextStyle().bigText(message))
                .build()
            
            notificationManager.notify(System.currentTimeMillis().toInt(), notification)
            Log.d("MainActivity", "📬 Showed alarm update notification: $title - $message")
        } catch (e: Exception) {
            Log.e("MainActivity", "❌ Error showing alarm update notification: ${e.message}")
        }
    }
}