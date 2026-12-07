package com.ccextractor.ultimate_alarm_clock

import android.app.Service
import android.content.Intent
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import kotlinx.coroutines.*
import kotlin.math.max
import com.ccextractor.ultimate_alarm_clock.MainActivity
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper

class SmartControlCombinationService : Service() {
    private val NOTIFICATION_ID = 1003
    private val CHANNEL_ID = "smart_control_combination_channel"
    
    private var serviceJob = SupervisorJob()
    private var serviceScope = CoroutineScope(Dispatchers.IO + serviceJob)
    private val startStateLock = Any()
    private val activeStartIds = mutableSetOf<Int>()
    private var latestStartId: Int = 0
    
    private lateinit var logdbHelper: LogDatabaseHelper
    
    private data class SmartControlRequest(
        val startId: Int,
        val alarmID: String,
        val isSharedAlarm: Boolean,
        val scheduledTriggerAtMs: Long,
        val smartControlCombinationType: Int,
        val isLocationEnabled: Boolean,
        val isWeatherEnabled: Boolean,
        val isActivityEnabled: Boolean
    )

    override fun onCreate() {
        super.onCreate()
        logdbHelper = LogDatabaseHelper(this)
        createNotificationChannel()
    }
    
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d("SmartControlCombination", "Service started")
        
        val notification = createNotification()
        startForeground(NOTIFICATION_ID, notification)

        synchronized(startStateLock) {
            latestStartId = startId
            if (intent != null) {
                activeStartIds.add(startId)
            }
        }

        if (intent != null) {
            handleSmartControlCombination(intent, startId)
        } else {
            stopIfIdle()
        }
        
        return START_STICKY
    }
    
    private fun handleSmartControlCombination(intent: Intent, startId: Int) {
        val request = SmartControlRequest(
            startId = startId,
            alarmID = intent.getStringExtra("alarmID") ?: "",
            isSharedAlarm = intent.getBooleanExtra("isSharedAlarm", false),
            scheduledTriggerAtMs = intent.getLongExtra("scheduledTriggerAtMs", -1L),
            smartControlCombinationType = intent.getIntExtra("smartControlCombinationType", 0),
            isLocationEnabled = intent.getBooleanExtra("isLocationEnabled", false),
            isWeatherEnabled = intent.getBooleanExtra("isWeatherEnabled", false),
            isActivityEnabled = intent.getBooleanExtra("isActivityEnabled", false)
        )
        
        Log.d("SmartControlCombination", "Processing combination type: ${request.smartControlCombinationType}")
        Log.d("SmartControlCombination", "Location: ${request.isLocationEnabled}, Weather: ${request.isWeatherEnabled}, Activity: ${request.isActivityEnabled}")
        
        serviceScope.launch {
            try {
                val locationDeferred = if (request.isLocationEnabled) {
                    CompletableDeferred<Boolean>().also { deferred ->
                        launch { deferred.complete(checkLocationCondition(intent)) }
                    }
                } else {
                    null
                }
                val weatherDeferred = if (request.isWeatherEnabled) {
                    CompletableDeferred<Boolean>().also { deferred ->
                        launch { deferred.complete(checkWeatherCondition(intent)) }
                    }
                } else {
                    null
                }
                val activityDeferred = if (request.isActivityEnabled) {
                    CompletableDeferred<Boolean>().also { deferred ->
                        launch { deferred.complete(checkActivityCondition(intent)) }
                    }
                } else {
                    null
                }

                withTimeoutOrNull(30000) {
                    locationDeferred?.await()
                    weatherDeferred?.await()
                    activityDeferred?.await()
                }

                val results = mutableListOf<Boolean>()
                var expectedResultCount = 0
                if (locationDeferred != null) {
                    expectedResultCount++
                    if (locationDeferred.isCompleted) {
                        results.add(locationDeferred.await())
                    }
                }
                if (weatherDeferred != null) {
                    expectedResultCount++
                    if (weatherDeferred.isCompleted) {
                        results.add(weatherDeferred.await())
                    }
                }
                if (activityDeferred != null) {
                    expectedResultCount++
                    if (activityDeferred.isCompleted) {
                        results.add(activityDeferred.await())
                    }
                }

                evaluateCombinationResult(request, results, expectedResultCount)
            } finally {
                finishStartRequest(request.startId)
            }
        }
    }
    
    private suspend fun checkLocationCondition(intent: Intent): Boolean {
        // For now, delegate to the existing LocationFetcherService
        // This is a simplified version - in practice, we'd need to extract the actual logic
        val locationConditionType = intent.getIntExtra("locationConditionType", 2)
        val location = intent.getStringExtra("location") ?: ""
        
        Log.d("SmartControlCombination", "Location check: type=$locationConditionType, location=$location")
        
        // For testing purposes, simulate the location check based on condition type
        // In a real implementation, this would check actual location
        return when (locationConditionType) {
            1 -> true  // Ring when at location - assume we're at location
            2 -> false // Cancel when at location - assume we're at location, so cancel
            3 -> false // Ring when away from location - assume we're at location, so don't ring
            4 -> true  // Cancel when away from location - assume we're at location, so don't cancel
            else -> true
        }
    }
    
    private suspend fun checkWeatherCondition(intent: Intent): Boolean {
        // For now, delegate to the existing WeatherFetcherService logic
        val weatherConditionType = intent.getIntExtra("weatherConditionType", 2)
        val weatherTypes = intent.getStringExtra("weatherTypes") ?: "[]"
        
        Log.d("SmartControlCombination", "Weather check: type=$weatherConditionType, weather=$weatherTypes")
        
        // For testing purposes, simulate weather matching
        // In a real implementation, this would check actual weather
        val weatherMatches = true // Assume current weather matches selected types
        
        return when (weatherConditionType) {
            1 -> weatherMatches  // Ring when weather matches
            2 -> !weatherMatches // Cancel when weather matches - if matches, return false (cancel)
            3 -> !weatherMatches // Ring when weather different
            4 -> weatherMatches  // Cancel when weather different
            else -> true
        }
    }
    
    private fun checkActivityCondition(intent: Intent): Boolean {
        val activityConditionType = intent.getIntExtra("activityConditionType", 0)
        val activityInterval = intent.getIntExtra("activityInterval", 30)
        val screenOnTime = intent.getLongExtra("screenOnTime", 0L)
        val screenOffTime = intent.getLongExtra("screenOffTime", 0L)
        
        if (activityConditionType == 0) return true // Off condition
        
        val currentTimeMillis = System.currentTimeMillis()
        val intervalInMillis = activityInterval * 60 * 1000L
        val lastActivityTime = kotlin.math.max(screenOnTime, screenOffTime)
        val timeSinceLastActivity = currentTimeMillis - lastActivityTime
        val isActiveWithinInterval = timeSinceLastActivity <= intervalInMillis
        
        return when (activityConditionType) {
            1 -> isActiveWithinInterval      // Ring when active
            2 -> !isActiveWithinInterval     // Cancel when active
            3 -> !isActiveWithinInterval     // Ring when inactive
            4 -> isActiveWithinInterval      // Cancel when inactive
            else -> true
        }
    }
    
    private fun evaluateCombinationResult(
        request: SmartControlRequest,
        results: List<Boolean>,
        expectedResultCount: Int
    ) {
        Log.d("SmartControlCombination", "Results so far: ${results.size}/$expectedResultCount")

        if (results.size >= expectedResultCount && expectedResultCount > 0) {
            val shouldRing = when (request.smartControlCombinationType) {
                0 -> { // AND logic - ALL must pass (return true)
                    val allPass = results.all { it }
                    Log.d("SmartControlCombination", "AND logic: all results must be true. Results: $results, All pass: $allPass")
                    allPass
                }
                1 -> { // OR logic - ANY can pass (return true)
                    val anyPass = results.any { it }
                    Log.d("SmartControlCombination", "OR logic: any result can be true. Results: $results, Any pass: $anyPass")
                    anyPass
                }
                else -> {
                    Log.d("SmartControlCombination", "Unknown combination type: ${request.smartControlCombinationType}")
                    true
                }
            }

            Log.d("SmartControlCombination", "Final decision: shouldRing = $shouldRing (combination type: ${request.smartControlCombinationType})")

            if (shouldRing) {
                ringAlarm(request)
            } else {
                cancelAlarm(request)
            }
        } else {
            Log.d("SmartControlCombination", "Timed out or missing smart control results for ${request.alarmID}")
        }
    }

    private fun finishStartRequest(startId: Int) {
        val stopId = synchronized(startStateLock) {
            activeStartIds.remove(startId)
            if (activeStartIds.isEmpty()) latestStartId else null
        }
        if (stopId != null) {
            stopSelf(stopId)
        }
    }

    private fun stopIfIdle() {
        val stopId = synchronized(startStateLock) {
            if (activeStartIds.isEmpty()) latestStartId else null
        }
        if (stopId != null) {
            stopSelf(stopId)
        }
    }

    private fun ringAlarm(request: SmartControlRequest) {
        Log.d("SmartControlCombination", "Ringing alarm - smart control combination passed")

        val flutterIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            putExtra("initialRoute", "/")
            putExtra("alarmRing", "true")
            putExtra("isAlarm", "true")
            if (request.alarmID.isNotEmpty()) {
                putExtra("alarmID", request.alarmID)
            }
            putExtra("isSharedAlarm", request.isSharedAlarm)
            if (request.scheduledTriggerAtMs > 0L) {
                putExtra("scheduledTriggerAtMs", request.scheduledTriggerAtMs)
            }
        }

        startActivity(flutterIntent)

        val logMessage = when (request.smartControlCombinationType) {
            0 -> "Alarm ringing - ALL smart control conditions passed"
            1 -> "Alarm ringing - AT LEAST ONE smart control condition passed"
            else -> "Alarm ringing - smart control combination logic"
        }

        logdbHelper.insertLog(
            logMessage,
            status = LogDatabaseHelper.Status.SUCCESS,
            type = LogDatabaseHelper.LogType.NORMAL,
            hasRung = 1
        )
    }

    private fun cancelAlarm(request: SmartControlRequest) {
        Log.d("SmartControlCombination", "Canceling alarm - smart control combination failed")
        com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils.recordIgnoredAlarmOccurrence(
            context = this,
            alarmID = request.alarmID,
            isSharedAlarm = request.isSharedAlarm,
            scheduledTriggerAtMs = request.scheduledTriggerAtMs
        )

        val logMessage = when (request.smartControlCombinationType) {
            0 -> "Alarm cancelled - NOT ALL smart control conditions passed"
            1 -> "Alarm cancelled - NO smart control conditions passed"
            else -> "Alarm cancelled - smart control combination logic"
        }

        logdbHelper.insertLog(
            logMessage,
            status = LogDatabaseHelper.Status.WARNING,
            type = LogDatabaseHelper.LogType.NORMAL,
            hasRung = 0
        )
    }
    
    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Smart Control Combination",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Processing smart control combinations"
        }
        
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager.createNotificationChannel(channel)
    }
    
    private fun createNotification(): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Smart Control Check")
            .setContentText("Checking smart control combinations...")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .build()
    }
    
    override fun onBind(intent: Intent?): IBinder? {
        return null
    }
    
    override fun onDestroy() {
        super.onDestroy()
        serviceJob.cancel()
        Log.d("SmartControlCombination", "Service destroyed")
    }
}