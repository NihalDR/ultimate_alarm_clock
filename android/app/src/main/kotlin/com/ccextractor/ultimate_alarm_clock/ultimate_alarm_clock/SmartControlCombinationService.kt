package com.ccextractor.ultimate_alarm_clock

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.IBinder
import android.os.SystemClock
import android.util.Log
import java.util.Locale
import androidx.core.app.NotificationCompat
import com.ccextractor.ultimate_alarm_clock.LocationHelper
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import com.ccextractor.ultimate_alarm_clock.MainActivity
import com.ccextractor.ultimate_alarm_clock.WeatherModel
import com.google.gson.Gson
import kotlinx.coroutines.*
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

class SmartControlCombinationService : Service() {
    internal enum class CombinationAction {
        RING,
        CANCEL
    }

    internal data class ConditionEvaluation(
        val shouldRing: Boolean,
        val isRealResult: Boolean,
        val reason: String
    )

    internal data class CombinationDecision(
        val action: CombinationAction,
        val recordIgnored: Boolean,
        val reason: String
    )

    companion object {
        private const val LOCATION_RADIUS_METERS = 500.0
        private const val CHECK_TIMEOUT_MS = 30_000L
        internal const val LOCATION_MAX_AGE_MS = LocationHelper.MAX_LOCATION_AGE_MS
        private val ALL_WEATHER_TYPES = setOf("sunny", "cloudy", "rainy", "windy", "stormy")

        internal fun parseCoordinates(raw: String): Pair<Double, Double>? {
            val parts = raw.trim().split(",")
            if (parts.size != 2) return null
            val lat = parts[0].trim().toDoubleOrNull() ?: return null
            val lng = parts[1].trim().toDoubleOrNull() ?: return null
            if (!lat.isFinite() || !lng.isFinite()) return null
            return lat to lng
        }

        internal fun calculateDistanceMeters(
            lat1Deg: Double,
            lng1Deg: Double,
            lat2Deg: Double,
            lng2Deg: Double
        ): Double {
            val earthRadiusKm = 6371.0
            val lat1 = Math.toRadians(lat1Deg)
            val lng1 = Math.toRadians(lng1Deg)
            val lat2 = Math.toRadians(lat2Deg)
            val lng2 = Math.toRadians(lng2Deg)
            val dLat = lat2 - lat1
            val dLng = lng2 - lng1
            val a = sin(dLat / 2).pow(2) + cos(lat1) * cos(lat2) * sin(dLng / 2).pow(2)
            val c = 2 * atan2(sqrt(a), sqrt(1 - a))
            return earthRadiusKm * c * 1000.0
        }

        internal fun evaluateLocationDistance(
            locationConditionType: Int,
            currentLat: Double,
            currentLng: Double,
            targetLat: Double,
            targetLng: Double
        ): ConditionEvaluation {
            val distance = calculateDistanceMeters(currentLat, currentLng, targetLat, targetLng)
            val isWithin500m = distance < LOCATION_RADIUS_METERS
            val shouldRing = when (locationConditionType) {
                0 -> true
                1 -> isWithin500m
                2 -> !isWithin500m
                3 -> !isWithin500m
                4 -> isWithin500m
                else -> true
            }
            return ConditionEvaluation(
                shouldRing = shouldRing,
                isRealResult = true,
                reason = "Location check (type=$locationConditionType, distance=${distance.toInt()}m, shouldRing=$shouldRing)"
            )
        }

        internal fun evaluateLocationFix(
            locationConditionType: Int,
            currentFix: LocationHelper.LocationFix?,
            targetLat: Double,
            targetLng: Double,
            nowMillis: Long = System.currentTimeMillis(),
            nowElapsedNanos: Long = 0L,
            maxAgeMs: Long = LOCATION_MAX_AGE_MS
        ): ConditionEvaluation {
            if (locationConditionType == 0) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = true,
                    reason = "Location condition off"
                )
            }
            if (currentFix == null || !currentFix.latitude.isFinite() || !currentFix.longitude.isFinite()) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = false,
                    reason = "Current location unavailable"
                )
            }
            if (!LocationHelper.isFixFresh(
                    fix = currentFix,
                    nowMillis = nowMillis,
                    nowElapsedNanos = nowElapsedNanos,
                    maxAgeMs = maxAgeMs
                )
            ) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = false,
                    reason = "Current location fix is stale or missing timestamp"
                )
            }
            return evaluateLocationDistance(
                locationConditionType = locationConditionType,
                currentLat = currentFix.latitude,
                currentLng = currentFix.longitude,
                targetLat = targetLat,
                targetLng = targetLng
            )
        }

        internal fun parseWeatherTypes(input: String): String {
            val weatherMap = mapOf(
                0 to "sunny",
                1 to "cloudy",
                2 to "rainy",
                3 to "windy",
                4 to "stormy"
            )
            return try {
                if (input.isEmpty() || input == "[]") return ""
                input
                    .removeSurrounding("[", "]")
                    .split(",")
                    .filter { it.trim().isNotEmpty() }
                    .mapNotNull { weatherMap[it.trim().toIntOrNull()] }
                    .joinToString(",")
            } catch (_: Exception) {
                ""
            }
        }

        internal fun parseWeatherTypeSet(selectedCsv: String): Set<String> {
            return selectedCsv
                .split(",")
                .map { it.trim().lowercase(Locale.ROOT) }
                .filter { it.isNotEmpty() }
                .toSet()
        }

        internal fun classifyWeather(rain: Double, cloudCover: Int, windSpeed10m: Double): String {
            return when {
                rain > 0.0 && windSpeed10m > 40.0 -> "stormy"
                rain > 0.0 -> "rainy"
                cloudCover > 60 -> "cloudy"
                windSpeed10m > 20.0 -> "windy"
                else -> "sunny"
            }
        }

        internal fun evaluateWeatherResponse(
            weatherModel: WeatherModel?,
            weatherConditionType: Int,
            weatherTypesRaw: String
        ): ConditionEvaluation {
            val current = weatherModel?.current
            val rain = current?.rain
            val cloudCover = current?.cloudCover
            val windSpeed = current?.windSpeed10m
            if (rain == null || cloudCover == null || windSpeed == null) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = false,
                    reason = "Incomplete weather API response"
                )
            }
            val currentWeather = classifyWeather(rain, cloudCover, windSpeed)
            return evaluateWeatherMatch(
                weatherConditionType = weatherConditionType,
                weatherTypesRaw = weatherTypesRaw,
                currentWeather = currentWeather
            )
        }

        internal fun evaluateWeatherMatch(
            weatherConditionType: Int,
            weatherTypesRaw: String,
            currentWeather: String
        ): ConditionEvaluation {
            val selectedSet = parseWeatherTypeSet(parseWeatherTypes(weatherTypesRaw))
            val allTypesSelected = selectedSet == ALL_WEATHER_TYPES
            val normalizedCurrent = currentWeather.trim().lowercase(Locale.ROOT)
            val weatherMatches = normalizedCurrent.isNotEmpty() && normalizedCurrent in selectedSet
            val shouldRing = when (weatherConditionType) {
                0 -> true
                1 -> weatherMatches
                2 -> if (allTypesSelected) true else !weatherMatches
                3 -> if (allTypesSelected) false else !weatherMatches
                4 -> if (allTypesSelected) true else weatherMatches
                else -> true
            }
            return ConditionEvaluation(
                shouldRing = shouldRing,
                isRealResult = true,
                reason = "Weather check (type=$weatherConditionType, current=$currentWeather, matches=$weatherMatches, shouldRing=$shouldRing)"
            )
        }

        internal fun evaluateActivityWindow(
            activityConditionType: Int,
            activityIntervalMinutes: Int,
            screenOnTime: Long,
            screenOffTime: Long,
            nowMillis: Long = System.currentTimeMillis()
        ): ConditionEvaluation {
            if (activityConditionType == 0) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = true,
                    reason = "Activity condition off"
                )
            }
            if (screenOnTime == 0L && screenOffTime == 0L) {
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = false,
                    reason = "No screen activity data available"
                )
            }
            val intervalInMillis = activityIntervalMinutes * 60 * 1000L
            val lastActivityTime = max(screenOnTime, screenOffTime)
            val timeSinceLastActivity = nowMillis - lastActivityTime
            val isActiveWithinInterval = timeSinceLastActivity <= intervalInMillis
            val shouldRing = when (activityConditionType) {
                1 -> isActiveWithinInterval
                2 -> !isActiveWithinInterval
                3 -> !isActiveWithinInterval
                4 -> isActiveWithinInterval
                else -> true
            }
            return ConditionEvaluation(
                shouldRing = shouldRing,
                isRealResult = true,
                reason = "Activity check (type=$activityConditionType, active=$isActiveWithinInterval, shouldRing=$shouldRing)"
            )
        }

        internal fun evaluateCombinationDecision(
            combinationType: Int,
            results: List<ConditionEvaluation>,
            timedOut: Boolean
        ): CombinationDecision {
            if (timedOut) {
                return CombinationDecision(
                    action = CombinationAction.RING,
                    recordIgnored = false,
                    reason = "Smart control check timed out - defaulting to ring"
                )
            }
            if (results.isEmpty() || results.any { !it.isRealResult }) {
                return CombinationDecision(
                    action = CombinationAction.RING,
                    recordIgnored = false,
                    reason = "Smart control check unavailable - defaulting to ring"
                )
            }
            val shouldRing = when (combinationType) {
                0 -> results.all { it.shouldRing }
                1 -> results.any { it.shouldRing }
                else -> true
            }
            return if (shouldRing) {
                CombinationDecision(
                    action = CombinationAction.RING,
                    recordIgnored = false,
                    reason = if (combinationType == 1) {
                        "Alarm ringing - AT LEAST ONE smart control condition passed"
                    } else {
                        "Alarm ringing - ALL smart control conditions passed"
                    }
                )
            } else {
                CombinationDecision(
                    action = CombinationAction.CANCEL,
                    recordIgnored = true,
                    reason = if (combinationType == 1) {
                        "Alarm cancelled - NO smart control conditions passed"
                    } else {
                        "Alarm cancelled - NOT ALL smart control conditions passed"
                    }
                )
            }
        }
    }

    private val NOTIFICATION_ID = 1003
    private val CHANNEL_ID = "smart_control_combination_channel"
    private val gson = Gson()
    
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
            val checks = mutableListOf<Deferred<ConditionEvaluation>>()
            try {
                if (request.isLocationEnabled) {
                    checks.add(async { checkLocationConditionSafe(intent) })
                }
                if (request.isWeatherEnabled) {
                    checks.add(async { checkWeatherConditionSafe(intent) })
                }
                if (request.isActivityEnabled) {
                    checks.add(async { checkActivityCondition(intent) })
                }

                val finishedOnTime = if (checks.isEmpty()) {
                    true
                } else {
                    withTimeoutOrNull(CHECK_TIMEOUT_MS) {
                        checks.awaitAll()
                    } != null
                }

                if (!finishedOnTime) {
                    Log.w(
                        "SmartControlCombination",
                        "Timed out after ${CHECK_TIMEOUT_MS}ms waiting for smart control checks on ${request.alarmID}; cancelling outstanding checks"
                    )
                    checks.forEach { deferred ->
                        if (deferred.isActive) {
                            deferred.cancel()
                        }
                    }
                }

                val completedResults = checks.mapNotNull { deferred ->
                    if (deferred.isCompleted && !deferred.isCancelled) {
                        runCatching { deferred.await() }.getOrNull()
                    } else {
                        null
                    }
                }

                evaluateCombinationResult(
                    request = request,
                    results = completedResults,
                    expectedResultCount = checks.size,
                    timedOut = !finishedOnTime
                )
            } finally {
                finishStartRequest(request.startId)
            }
        }
    }

    private suspend fun checkLocationConditionSafe(intent: Intent): ConditionEvaluation {
        return try {
            checkLocationCondition(intent)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.e("SmartControlCombination", "Location check failed: ${e.message}")
            ConditionEvaluation(
                shouldRing = true,
                isRealResult = false,
                reason = "Location check error: ${e.message}"
            )
        }
    }

    private suspend fun checkWeatherConditionSafe(intent: Intent): ConditionEvaluation {
        return try {
            checkWeatherCondition(intent)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.e("SmartControlCombination", "Weather check failed: ${e.message}")
            ConditionEvaluation(
                shouldRing = true,
                isRealResult = false,
                reason = "Weather check error: ${e.message}"
            )
        }
    }

    private fun checkLocationCondition(intent: Intent): ConditionEvaluation {
        val locationConditionType = intent.getIntExtra("locationConditionType", 2)
        val targetLocation = intent.getStringExtra("location") ?: ""
        if (locationConditionType == 0) {
            return ConditionEvaluation(
                shouldRing = true,
                isRealResult = true,
                reason = "Location condition off"
            )
        }

        val targetCoords = parseCoordinates(targetLocation)
        if (targetCoords == null) {
            Log.e("SmartControlCombination", "Invalid target location format: $targetLocation")
            return ConditionEvaluation(
                shouldRing = true,
                isRealResult = false,
                reason = "Invalid target location"
            )
        }

        val currentFix = LocationHelper(this).getCurrentLocationFix(maxAgeMs = LOCATION_MAX_AGE_MS)
        return evaluateLocationFix(
            locationConditionType = locationConditionType,
            currentFix = currentFix,
            targetLat = targetCoords.first,
            targetLng = targetCoords.second,
            nowMillis = System.currentTimeMillis(),
            nowElapsedNanos = SystemClock.elapsedRealtimeNanos(),
            maxAgeMs = LOCATION_MAX_AGE_MS
        )
    }

    private fun isNetworkAvailable(): Boolean {
        val connectivityManager =
            getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        val network = connectivityManager.activeNetwork ?: return false
        val capabilities = connectivityManager.getNetworkCapabilities(network) ?: return false
        return capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    private fun checkWeatherCondition(intent: Intent): ConditionEvaluation {
        val weatherConditionType = intent.getIntExtra("weatherConditionType", 2)
        val weatherTypes = intent.getStringExtra("weatherTypes") ?: "[]"
        if (weatherConditionType == 0) {
            return ConditionEvaluation(
                shouldRing = true,
                isRealResult = true,
                reason = "Weather condition off"
            )
        }
        if (!isNetworkAvailable()) {
            Log.w("SmartControlCombination", "No network connectivity for weather check")
            return ConditionEvaluation(
                shouldRing = true,
                isRealResult = false,
                reason = "No network connectivity"
            )
        }

        val currentFix = LocationHelper(this).getCurrentLocationFix(maxAgeMs = LOCATION_MAX_AGE_MS)
        if (currentFix == null || !LocationHelper.isFixFresh(
                fix = currentFix,
                nowMillis = System.currentTimeMillis(),
                nowElapsedNanos = SystemClock.elapsedRealtimeNanos(),
                maxAgeMs = LOCATION_MAX_AGE_MS
            )
        ) {
            Log.w("SmartControlCombination", "Fresh location unavailable for weather check")
            return ConditionEvaluation(
                shouldRing = true,
                isRealResult = false,
                reason = "Location unavailable for weather"
            )
        }

        val weatherUrl =
            "https://api.open-meteo.com/v1/forecast?latitude=${currentFix.latitude}&longitude=${currentFix.longitude}&current=rain,snowfall,cloud_cover,wind_speed_10m"
        val connection = (URL(weatherUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 10_000
            readTimeout = 10_000
        }
        val body = try {
            val code = connection.responseCode
            if (code !in 200..299) {
                Log.w("SmartControlCombination", "Weather API HTTP $code")
                return ConditionEvaluation(
                    shouldRing = true,
                    isRealResult = false,
                    reason = "Weather API returned HTTP $code"
                )
            }
            connection.inputStream.bufferedReader().use { it.readText() }
        } finally {
            connection.disconnect()
        }

        val parsed = runCatching { gson.fromJson(body, WeatherModel::class.java) }.getOrNull()
        val eval = evaluateWeatherResponse(
            weatherModel = parsed,
            weatherConditionType = weatherConditionType,
            weatherTypesRaw = weatherTypes
        )
        if (!eval.isRealResult) {
            Log.w("SmartControlCombination", eval.reason)
        }
        return eval
    }

    private fun checkActivityCondition(intent: Intent): ConditionEvaluation {
        val activityConditionType = intent.getIntExtra("activityConditionType", 0)
        val activityInterval = intent.getIntExtra("activityInterval", 30)
        val screenOnTime = intent.getLongExtra("screenOnTime", 0L)
        val screenOffTime = intent.getLongExtra("screenOffTime", 0L)
        return evaluateActivityWindow(
            activityConditionType = activityConditionType,
            activityIntervalMinutes = activityInterval,
            screenOnTime = screenOnTime,
            screenOffTime = screenOffTime
        )
    }

    private fun evaluateCombinationResult(
        request: SmartControlRequest,
        results: List<ConditionEvaluation>,
        expectedResultCount: Int,
        timedOut: Boolean
    ) {
        Log.d(
            "SmartControlCombination",
            "Results: ${results.size}/$expectedResultCount, timedOut=$timedOut, reasons=${results.map { it.reason }}"
        )

        val decision = evaluateCombinationDecision(
            combinationType = request.smartControlCombinationType,
            results = results,
            timedOut = timedOut
        )
        Log.d(
            "SmartControlCombination",
            "Final decision: action=${decision.action}, recordIgnored=${decision.recordIgnored}, reason=${decision.reason}"
        )

        if (decision.action == CombinationAction.RING) {
            ringAlarm(request, decision.reason)
        } else {
            cancelAlarm(request, decision.recordIgnored, decision.reason)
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

    private fun ringAlarm(request: SmartControlRequest, logMessage: String? = null) {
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

        val resolvedLog = logMessage ?: when (request.smartControlCombinationType) {
            0 -> "Alarm ringing - ALL smart control conditions passed"
            1 -> "Alarm ringing - AT LEAST ONE smart control condition passed"
            else -> "Alarm ringing - smart control combination logic"
        }

        logdbHelper.insertLog(
            resolvedLog,
            status = LogDatabaseHelper.Status.SUCCESS,
            type = LogDatabaseHelper.LogType.NORMAL,
            hasRung = 1
        )
    }

    private fun cancelAlarm(
        request: SmartControlRequest,
        recordIgnored: Boolean,
        logMessage: String? = null
    ) {
        Log.d("SmartControlCombination", "Canceling alarm - smart control combination failed")
        if (recordIgnored) {
            com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils.recordIgnoredAlarmOccurrence(
                context = this,
                alarmID = request.alarmID,
                isSharedAlarm = request.isSharedAlarm,
                scheduledTriggerAtMs = request.scheduledTriggerAtMs
            )
        }

        val resolvedLog = logMessage ?: when (request.smartControlCombinationType) {
            0 -> "Alarm cancelled - NOT ALL smart control conditions passed"
            1 -> "Alarm cancelled - NO smart control conditions passed"
            else -> "Alarm cancelled - smart control combination logic"
        }

        logdbHelper.insertLog(
            resolvedLog,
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