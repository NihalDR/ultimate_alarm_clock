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
import java.util.concurrent.atomic.AtomicBoolean

class SmartControlCombinationService : Service() {
    private val NOTIFICATION_ID = 1003
    private val CHANNEL_ID = "smart_control_combination_channel"
    
    private var serviceJob = SupervisorJob()
    private var serviceScope = CoroutineScope(Dispatchers.IO + serviceJob)
    
    private lateinit var logdbHelper: LogDatabaseHelper

    private val requestLock = Any()
    private var activeRequests = 0
    private var latestStartId = 0

    private data class CombinationRequest(
        val startId: Int,
        val alarmID: String,
        val isSharedAlarm: Boolean,
        val smartControlCombinationType: Int,
        val isLocationEnabled: Boolean,
        val locationConditionType: Int,
        val location: String,
        val isWeatherEnabled: Boolean,
        val weatherConditionType: Int,
        val weatherTypes: String,
        val isActivityEnabled: Boolean,
        val activityConditionType: Int,
        val activityInterval: Int,
        val screenOnTime: Long,
        val screenOffTime: Long,
        val finished: AtomicBoolean = AtomicBoolean(false)
    )
    
    override fun onCreate() {
        super.onCreate()
        logdbHelper = LogDatabaseHelper(this)
        createNotificationChannel()
    }

    private fun beginRequest(startId: Int) {
        synchronized(requestLock) {
            activeRequests++
            latestStartId = startId
        }
    }

    private fun finishRequest(request: CombinationRequest) {
        if (!request.finished.compareAndSet(false, true)) return
        val stopId = synchronized(requestLock) {
            if (activeRequests > 0) activeRequests--
            if (activeRequests == 0) latestStartId else null
        }
        if (stopId != null) {
            stopSelf(stopId)
        }
    }
    
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d("SmartControlCombination", "Service started")

        val request = intent?.let {
            CombinationRequest(
                startId = startId,
                alarmID = it.getStringExtra("alarmID") ?: "",
                isSharedAlarm = it.getBooleanExtra("isSharedAlarm", false),
                smartControlCombinationType = it.getIntExtra("smartControlCombinationType", 0),
                isLocationEnabled = it.getBooleanExtra("isLocationEnabled", false),
                locationConditionType = it.getIntExtra("locationConditionType", 2),
                location = it.getStringExtra("location") ?: "",
                isWeatherEnabled = it.getBooleanExtra("isWeatherEnabled", false),
                weatherConditionType = it.getIntExtra("weatherConditionType", 2),
                weatherTypes = it.getStringExtra("weatherTypes") ?: "[]",
                isActivityEnabled = it.getBooleanExtra("isActivityEnabled", false),
                activityConditionType = it.getIntExtra("activityConditionType", 0),
                activityInterval = it.getIntExtra("activityInterval", 30),
                screenOnTime = it.getLongExtra("screenOnTime", 0L),
                screenOffTime = it.getLongExtra("screenOffTime", 0L)
            )
        }

        beginRequest(startId)

        try {
            val notification = createNotification()
            startForeground(NOTIFICATION_ID, notification)
        } catch (e: Exception) {
            Log.e("SmartControlCombination", "Failed to start foreground service: ${e.message}")
            if (request != null) {
                try {
                    ringAlarm(request)
                } catch (failure: Exception) {
                    Log.e("SmartControlCombination", "Fallback failed", failure)
                } finally {
                    finishRequest(request)
                }
            } else {
                synchronized(requestLock) {
                    if (activeRequests > 0) activeRequests--
                    if (activeRequests == 0) stopSelf(latestStartId)
                }
            }
            return START_NOT_STICKY
        }

        if (request == null) {
            synchronized(requestLock) {
                if (activeRequests > 0) activeRequests--
                if (activeRequests == 0) stopSelf(latestStartId)
            }
            return START_NOT_STICKY
        }

        handleSmartControlCombination(request)
        return START_NOT_STICKY
    }
    
    private fun handleSmartControlCombination(request: CombinationRequest) {
        Log.d(
            "SmartControlCombination",
            "Processing combination type: ${request.smartControlCombinationType} (alarmID=${request.alarmID})"
        )
        Log.d(
            "SmartControlCombination",
            "Location: ${request.isLocationEnabled}, Weather: ${request.isWeatherEnabled}, Activity: ${request.isActivityEnabled}"
        )

        serviceScope.launch {
            try {
                val deferredResults = mutableListOf<Deferred<Boolean>>()

                if (request.isLocationEnabled) {
                    deferredResults.add(async {
                        val result = checkLocationCondition(request)
                        Log.d("SmartControlCombination", "Location result: $result")
                        result
                    })
                }

                if (request.isWeatherEnabled) {
                    deferredResults.add(async {
                        val result = checkWeatherCondition(request)
                        Log.d("SmartControlCombination", "Weather result: $result")
                        result
                    })
                }

                if (request.isActivityEnabled) {
                    deferredResults.add(async {
                        val result = checkActivityCondition(request)
                        Log.d("SmartControlCombination", "Activity result: $result")
                        result
                    })
                }

                if (deferredResults.isEmpty()) {
                    ringAlarm(request)
                    return@launch
                }

                val results = withTimeoutOrNull(30000) {
                    deferredResults.awaitAll()
                }

                val shouldRing = if (results == null) {
                    Log.w("SmartControlCombination", "Smart control check timed out, ringing alarm")
                    true
                } else {
                    when (request.smartControlCombinationType) {
                        0 -> results.all { it }
                        1 -> results.any { it }
                        else -> {
                            Log.d(
                                "SmartControlCombination",
                                "Unknown combination type: ${request.smartControlCombinationType}"
                            )
                            true
                        }
                    }
                }

                Log.d(
                    "SmartControlCombination",
                    "Final decision: shouldRing = $shouldRing (combination type: ${request.smartControlCombinationType})"
                )

                if (shouldRing) {
                    ringAlarm(request)
                } else {
                    cancelAlarm(request)
                }
            } finally {
                finishRequest(request)
            }
        }
    }
    
    private suspend fun checkLocationCondition(request: CombinationRequest): Boolean {
        Log.d(
            "SmartControlCombination",
            "Location check: type=${request.locationConditionType}, location=${request.location}"
        )

        return when (request.locationConditionType) {
            1 -> true  // Ring when at location - assume we're at location
            2 -> false // Cancel when at location - assume we're at location, so cancel
            3 -> false // Ring when away from location - assume we're at location, so don't ring
            4 -> true  // Cancel when away from location - assume we're at location, so don't cancel
            else -> true
        }
    }
    
    private suspend fun checkWeatherCondition(request: CombinationRequest): Boolean {
        Log.d(
            "SmartControlCombination",
            "Weather check: type=${request.weatherConditionType}, weather=${request.weatherTypes}"
        )

        val weatherMatches = true // Assume current weather matches selected types

        return when (request.weatherConditionType) {
            1 -> weatherMatches  // Ring when weather matches
            2 -> !weatherMatches // Cancel when weather matches - if matches, return false (cancel)
            3 -> !weatherMatches // Ring when weather different
            4 -> weatherMatches  // Cancel when weather different
            else -> true
        }
    }
    
    private fun checkActivityCondition(request: CombinationRequest): Boolean {
        if (request.activityConditionType == 0) return true // Off condition

        val currentTimeMillis = System.currentTimeMillis()
        val intervalInMillis = request.activityInterval * 60 * 1000L
        val lastActivityTime = max(request.screenOnTime, request.screenOffTime)
        val timeSinceLastActivity = currentTimeMillis - lastActivityTime
        val isActiveWithinInterval = timeSinceLastActivity <= intervalInMillis

        return when (request.activityConditionType) {
            1 -> isActiveWithinInterval      // Ring when active
            2 -> !isActiveWithinInterval     // Cancel when active
            3 -> !isActiveWithinInterval     // Ring when inactive
            4 -> isActiveWithinInterval      // Cancel when inactive
            else -> true
        }
    }
    
    private fun ringAlarm(request: CombinationRequest) {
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
    
    private fun cancelAlarm(request: CombinationRequest) {
        Log.d("SmartControlCombination", "Canceling alarm - smart control combination failed")
        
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
