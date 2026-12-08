package com.ccextractor.ultimate_alarm_clock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.content.SharedPreferences
import android.hardware.display.DisplayManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import com.android.volley.DefaultRetryPolicy
import com.android.volley.RequestQueue
import com.android.volley.TimeoutError
import com.android.volley.VolleyError
import com.android.volley.toolbox.Volley
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import android.content.pm.ServiceInfo

class WeatherFetcherService() : Service() {

    private val CHANNEL_ID = "weather_fetcher_channel"
    private val notificationId = 4
    private data class WeatherAlarmRequest(
        val alarmID: String,
        val weatherTypes: String,
        val weatherTypesString: String,
        val weatherConditionType: Int,
        val isSharedAlarm: Boolean,
        val scheduledTriggerAtMs: Long
    )

    companion object {
        internal const val MAX_IGNORE_PERSIST_ATTEMPTS = 3
        internal const val IGNORE_PERSIST_RETRY_DELAY_MS = 200L

        internal class MainThreadRequestCoordinator(
            private val onStopService: (Int) -> Unit
        ) {
            private val pendingStartIds = mutableSetOf<Int>()
            private var latestStartId: Int = -1

            fun registerStart(startId: Int) {
                latestStartId = startId
                pendingStartIds.add(startId)
            }

            fun finish(startId: Int): Int? {
                pendingStartIds.remove(startId)
                if (pendingStartIds.isEmpty() && latestStartId != -1) {
                    val stopId = latestStartId
                    onStopService(stopId)
                    return stopId
                }
                return null
            }

            fun hasPending(): Boolean = pendingStartIds.isNotEmpty()
        }

        internal fun persistIgnoredWithBoundedRetry(
            attempt: Int = 1,
            maxAttempts: Int = MAX_IGNORE_PERSIST_ATTEMPTS,
            persistAttempt: () -> Boolean,
            scheduleNextAttempt: (nextAttempt: Int) -> Unit
        ): Boolean {
            if (persistAttempt()) {
                return true
            }
            if (attempt < maxAttempts) {
                scheduleNextAttempt(attempt + 1)
                return false
            }
            return false
        }
    }

    private lateinit var sharedPreferences: SharedPreferences
    private lateinit var displayManager: DisplayManager
    private val mainHandler: Handler by lazy { Handler(Looper.getMainLooper()) }
    private val requestQueue: RequestQueue by lazy { Volley.newRequestQueue(applicationContext) }
    private val requestCoordinator = MainThreadRequestCoordinator { stopId ->
        stopSelf(stopId)
    }

    // Retry configuration
    private val MAX_RETRIES = 3
    private val LOCATION_TIMEOUT = 20000L // 20 seconds
    private val WEATHER_API_TIMEOUT = 15000L // 15 seconds

    override fun onCreate() {
        super.onCreate()
        sharedPreferences = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        displayManager = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        requestCoordinator.registerStart(startId)
        val rawWeatherTypes = intent?.getStringExtra("weatherTypes") ?: ""
        val alarmRequest = WeatherAlarmRequest(
            alarmID = intent?.getStringExtra("alarmID") ?: "",
            weatherTypes = rawWeatherTypes,
            weatherTypesString = getWeatherConditions(rawWeatherTypes),
            weatherConditionType = intent?.getIntExtra("weatherConditionType", 2) ?: 2,
            isSharedAlarm = intent?.getBooleanExtra("isSharedAlarm", false) ?: false,
            scheduledTriggerAtMs = intent?.getLongExtra("scheduledTriggerAtMs", -1L) ?: -1L
        )

        // CRITICAL: Start foreground service IMMEDIATELY to prevent timeout on strict devices
        try {
            startForeground(notificationId, getNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            Log.d("WeatherFetcherService", "✅ Started foreground service successfully")
        } catch (e: Exception) {
            Log.e("WeatherFetcherService", "❌ Failed to start foreground service: ${e.message}")
            // If we can't start foreground service, ring alarm immediately and stop
            ringAlarm(alarmRequest, startId, "Failed to start weather service: ${e.message}")
            return START_NOT_STICKY
        }

        if (intent != null) {
            Log.d("WeatherFetcherService", "onStartCommand called")
            Log.d("WeatherFetcherService", "Processing alarm - ID: ${alarmRequest.alarmID}, isShared: ${alarmRequest.isSharedAlarm}")
            Log.d("WeatherFetcherService", "Weather types JSON: ${alarmRequest.weatherTypes}, condition type: ${alarmRequest.weatherConditionType}")
            Log.d("WeatherFetcherService", "Converted weather types: ${alarmRequest.weatherTypesString}")

            // Process weather alarm in background
            processWeatherAlarmWithRetry(alarmRequest, startId)
        } else {
            Log.e("WeatherFetcherService", "Intent is null, ringing alarm with error")
            ringAlarm(alarmRequest, startId, "Weather service started with null intent")
        }

        return START_NOT_STICKY
    }
    
    private fun processWeatherAlarmWithRetry(alarmRequest: WeatherAlarmRequest, startId: Int) {
        Thread {
            var attempt = 1
            var success = false
            
            while (attempt <= MAX_RETRIES && !success) {
                Log.d("WeatherFetcherService", "Weather fetch attempt $attempt/$MAX_RETRIES")
                
                try {
                    // Check network connectivity first
                    if (!isNetworkAvailable()) {
                        Log.w("WeatherFetcherService", "No network connectivity - attempt $attempt")
                        if (attempt == MAX_RETRIES) {
                            ringAlarm(alarmRequest, startId, "No network connectivity after $MAX_RETRIES attempts - defaulting to ring")
                            return@Thread
                        }
                        Thread.sleep(3000) // Wait 3 seconds before retry
                        attempt++
                        continue
                    }
                    
                    // Get location with timeout
                    val location = getLocationWithTimeout()
                    Log.d("WeatherLocation", "Location (attempt $attempt): $location")
                    
                    if (location == "null" || location.isEmpty()) {
                        Log.w("WeatherFetcherService", "Failed to get location - attempt $attempt")
                        if (attempt == MAX_RETRIES) {
                            ringAlarm(alarmRequest, startId, "Location unavailable after $MAX_RETRIES attempts - defaulting to ring")
                            return@Thread
                        }
                        Thread.sleep(2000) // Wait 2 seconds before retry
                        attempt++
                        continue
                    }
                    
                    val current = location.split(",")
                    if (current.size == 2) {
                        val currentLatitude = current[0].toDouble()
                        val currentLongitude = current[1].toDouble()
                        val weatherUrl = "https://api.open-meteo.com/v1/forecast?latitude=${currentLatitude}&longitude=${currentLongitude}&current=rain,snowfall,cloud_cover,wind_speed_10m"
                        Log.d("WeatherAPI", "API URL (attempt $attempt): $weatherUrl")
                        
                        // Fetch weather with retry logic
                        fetchWeatherWithRetry(alarmRequest, weatherUrl, attempt, startId)
                        success = true // fetchWeatherWithRetry handles its own logic
                        return@Thread
                    } else {
                        Log.e("WeatherFetcherService", "Invalid location format: $location - attempt $attempt")
                        if (attempt == MAX_RETRIES) {
                            ringAlarm(alarmRequest, startId, "Invalid location format after $MAX_RETRIES attempts - defaulting to ring")
                            return@Thread
                        }
                    }
                } catch (e: Exception) {
                    Log.e("WeatherFetcherService", "Error in attempt $attempt: ${e.message}")
                    if (attempt == MAX_RETRIES) {
                        ringAlarm(alarmRequest, startId, "Weather processing failed after $MAX_RETRIES attempts - defaulting to ring")
                        return@Thread
                    }
                }
                
                // Wait before retry
                Thread.sleep(2000)
                attempt++
            }
        }.start()
    }
    
    private fun isNetworkAvailable(): Boolean {
        val connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = connectivityManager.activeNetwork ?: return false
        val capabilities = connectivityManager.getNetworkCapabilities(network) ?: return false
        return capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || 
               capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
               capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }
    
    private fun getLocationWithTimeout(): String {
        return try {
            val locationHelper = LocationHelper(this)
            val location = locationHelper.getCurrentLocation()
            Log.d("WeatherFetcherService", "Location fetch completed: $location")
            location
        } catch (e: Exception) {
            Log.e("WeatherFetcherService", "Error getting location: ${e.message}")
            "null"
        }
    }

    private fun fetchLocation(): String {
        return LocationHelper(this).getCurrentLocation()
    }
    
    private fun fetchWeatherWithRetry(
        alarmRequest: WeatherAlarmRequest,
        weatherUrl: String,
        currentAttempt: Int,
        startId: Int
    ) {
        val gsonRequest = GsonRequest(weatherUrl, WeatherModel::class.java,
            { response ->
                Log.d("WeatherFetcherService", "Weather API response received successfully")

                val eval = SmartControlCombinationService.evaluateWeatherResponse(
                    weatherModel = response,
                    weatherConditionType = alarmRequest.weatherConditionType,
                    weatherTypesRaw = alarmRequest.weatherTypes
                )
                if (!eval.isRealResult) {
                    Log.w("WeatherFetcherService", "${eval.reason} (attempt $currentAttempt)")
                    retryOrRingWeatherFailure(
                        reason = eval.reason,
                        alarmRequest = alarmRequest,
                        weatherUrl = weatherUrl,
                        currentAttempt = currentAttempt,
                        startId = startId
                    )
                    return@GsonRequest
                }
                val shouldRingThisAlarm = eval.shouldRing
                val conditionMessage = eval.reason
                Log.d("WeatherCondition", conditionMessage)

                if (shouldRingThisAlarm) {
                    ringAlarm(alarmRequest, startId, conditionMessage)
                } else {
                    cancelAlarm(alarmRequest, startId, conditionMessage)
                }
            },
            { error ->
                Log.e("WeatherFetcherService", "Weather API error (attempt $currentAttempt): $error")
                handleWeatherApiError(error, alarmRequest, weatherUrl, currentAttempt, startId)
            })

        // Set custom retry policy with timeouts
        gsonRequest.retryPolicy = DefaultRetryPolicy(
            WEATHER_API_TIMEOUT.toInt(), // timeout
            0, // no Volley retries (we handle our own)
            DefaultRetryPolicy.DEFAULT_BACKOFF_MULT
        )

        // Add the request to the Volley request queue
        requestQueue.add(gsonRequest)
    }

    private fun retryOrRingWeatherFailure(
        reason: String,
        alarmRequest: WeatherAlarmRequest,
        weatherUrl: String,
        currentAttempt: Int,
        startId: Int
    ) {
        if (currentAttempt < MAX_RETRIES) {
            Log.d(
                "WeatherFetcherService",
                "Retrying weather API call in 3 seconds ($reason)... (attempt ${currentAttempt + 1}/$MAX_RETRIES)"
            )
            mainHandler.postDelayed({
                fetchWeatherWithRetry(alarmRequest, weatherUrl, currentAttempt + 1, startId)
            }, 3000L)
        } else {
            Log.e(
                "WeatherFetcherService",
                "Weather API failed after $MAX_RETRIES attempts ($reason) - defaulting to ring"
            )
            ringAlarm(
                alarmRequest,
                startId,
                "Weather API failed after $MAX_RETRIES attempts ($reason) - defaulting to ring"
            )
        }
    }

    private fun handleWeatherApiError(
        error: VolleyError,
        alarmRequest: WeatherAlarmRequest,
        weatherUrl: String,
        currentAttempt: Int,
        startId: Int
    ) {
        val errorMessage = when (error) {
            is TimeoutError -> "API timeout"
            else -> error.message ?: "Unknown error"
        }

        Log.e("WeatherFetcherService", "Weather API error: $errorMessage")
        retryOrRingWeatherFailure(
            reason = errorMessage,
            alarmRequest = alarmRequest,
            weatherUrl = weatherUrl,
            currentAttempt = currentAttempt,
            startId = startId
        )
    }

    private fun scheduleFinishRequest(startId: Int, delayMs: Long) {
        mainHandler.postDelayed({
            requestCoordinator.finish(startId)
        }, delayMs)
    }

    private fun ringAlarm(
        alarmRequest: WeatherAlarmRequest,
        startId: Int,
        logMessage: String
    ) {
        val logdbHelper = LogDatabaseHelper(this@WeatherFetcherService)
        val flutterIntent = Intent(this@WeatherFetcherService, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            putExtra("initialRoute", "/")
            putExtra("alarmRing", "true")
            putExtra("isAlarm", "true")
            if (alarmRequest.alarmID.isNotEmpty()) {
                putExtra("alarmID", alarmRequest.alarmID)
            }
            if (alarmRequest.isSharedAlarm) {
                putExtra("isSharedAlarm", true)
            }
            if (alarmRequest.scheduledTriggerAtMs > 0L) {
                putExtra("scheduledTriggerAtMs", alarmRequest.scheduledTriggerAtMs)
            }
        }

        // Start alarm immediately after weather evaluation
        println("ANDROID STARTING APP")
        this@WeatherFetcherService.startActivity(flutterIntent)
        try {
            logdbHelper.insertLog(
                "Alarm is ringing. $logMessage",
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 1
            )
        } catch (e: Exception) {
            Log.w("WeatherFetcherService", "Failed writing ring log: ${e.message}")
        }

        scheduleFinishRequest(startId, 2000L)
    }

    private fun cancelAlarm(
        alarmRequest: WeatherAlarmRequest,
        startId: Int,
        logMessage: String,
        persistAttempt: Int = 1
    ) {
        val persisted = AlarmUtils.recordIgnoredAlarmOccurrence(
            context = this@WeatherFetcherService,
            alarmID = alarmRequest.alarmID,
            isSharedAlarm = alarmRequest.isSharedAlarm,
            scheduledTriggerAtMs = alarmRequest.scheduledTriggerAtMs
        )
        if (!persisted) {
            if (persistAttempt < MAX_IGNORE_PERSIST_ATTEMPTS) {
                Log.w(
                    "WeatherFetcherService",
                    "Retrying durable ignore persistence for ${alarmRequest.alarmID} (attempt ${persistAttempt + 1}/$MAX_IGNORE_PERSIST_ATTEMPTS)"
                )
                mainHandler.postDelayed({
                    cancelAlarm(alarmRequest, startId, logMessage, persistAttempt + 1)
                }, IGNORE_PERSIST_RETRY_DELAY_MS)
                return
            }
            Log.e(
                "WeatherFetcherService",
                "Failed to durably persist ignored occurrence for ${alarmRequest.alarmID}; falling back to ring"
            )
            ringAlarm(
                alarmRequest,
                startId,
                "Failed to persist ignored alarm state - defaulting to ring"
            )
            return
        }

        val logdbHelper = LogDatabaseHelper(this@WeatherFetcherService)
        try {
            logdbHelper.insertLog(
                "Alarm cancelled. $logMessage",
                status = LogDatabaseHelper.Status.WARNING,
                type = LogDatabaseHelper.LogType.NORMAL,
                hasRung = 0
            )
        } catch (e: Exception) {
            Log.w("WeatherFetcherService", "Failed writing cancel log: ${e.message}")
        }

        scheduleFinishRequest(startId, 1000L)
    }
    
    private fun getWeatherConditions(input: String): String {
        return SmartControlCombinationService.parseWeatherTypes(input)
    }


    private fun createNotificationChannel() {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            val name = "Weather Fetcher"
            val description = "Weather Fetcher Channel"
            val importance = NotificationManager.IMPORTANCE_HIGH

            val channel = NotificationChannel(CHANNEL_ID, name, importance)
            channel.description = description

            // Register the channel with the system; you can also configure its behavior (e.g., sound) here
            val notificationManager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.createNotificationChannel(channel)
        }
    }

    private fun getNotification(): Notification {
        return try {
            val intent = Intent(this, MainActivity::class.java)
            val pendingIntent = PendingIntent.getActivity(
                this,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )

            val notification = NotificationCompat.Builder(this, CHANNEL_ID)
                .setContentTitle("Checking Weather for alarm")
                .setContentText("Evaluating weather conditions...")
                .setSmallIcon(R.mipmap.launcher_icon)
                .setContentIntent(pendingIntent)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setSound(null)
                .setVibrate(null)
                .build()
            
            return notification
        } catch (e: Exception) {
            Log.e("WeatherFetcherService", "Error creating notification: ${e.message}")
            // Fallback: create minimal notification
            return Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("Weather Service")
                .setContentText("Checking weather...")
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .build()
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    override fun onBind(p0: Intent?): IBinder? {
        return null
    }


}