package com.ccextractor.ultimate_alarm_clock


import android.app.AlarmManager
import android.content.Context
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.Date
import java.util.Locale
import android.util.Log
import android.icu.text.SimpleDateFormat
import com.ccextractor.ultimate_alarm_clock.MainActivity
import com.ccextractor.ultimate_alarm_clock.ultimate_alarm_clock.AlarmUtils
import com.ccextractor.ultimate_alarm_clock.LogDatabaseHelper
import java.util.Calendar
import android.app.PendingIntent
import android.content.Intent
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import androidx.core.app.NotificationCompat
import android.app.ActivityManager
import com.google.android.gms.tasks.Tasks
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.Source
import java.util.concurrent.TimeUnit

class FirebaseMessagingService : FirebaseMessagingService() {

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)
        
        Log.d("FCM", "📱 FCM Message received: ${remoteMessage.data}")
        Log.d("FCM", "📱 Notification: ${remoteMessage.notification}")
        Log.d("FCM", "📱 App state: ${if (isAppInForeground()) "FOREGROUND" else "BACKGROUND/KILLED"}")
        
        val data = remoteMessage.data
        val notificationType = data["type"]
        val silent = data["silent"]
        
        Log.d("FCM", "🔍 Notification type: $notificationType, Silent: $silent")
        
        // Handle silent notifications (don't show UI notification)
        if (silent == "true") {
            Log.d("FCM", "🔇 Silent notification - processing without UI")
            when (notificationType) {
                "rescheduleAlarm" -> handleRescheduleAlarm(data)
                "sharedAlarm" -> handleSharedAlarmData(data)
            }
            return
        }
        
        // Handle notifications that should show UI
        when (notificationType) {
            "rescheduleAlarm" -> {
                Log.d("FCM", "🔔 Received reschedule alarm notification")
                handleRescheduleAlarm(data)
                
                val alarmTime = data["newAlarmTime"] ?: "Unknown"
                val ownerName = data["ownerName"] ?: "Someone"
                showNotification(
                    "🔔 Shared Alarm Updated!",
                    "$ownerName updated your shared alarm to $alarmTime",
                    "alarm_updates"
                )
            }
            "sharedAlarm", "sharedItem" -> {
                Log.d("FCM", "🔔 Received shared alarm notification")
                handleSharedAlarmData(data)
                
                val title = remoteMessage.notification?.title ?: "🔔 New Shared Alarm!"
                val body = remoteMessage.notification?.body ?: "You have received a new shared alarm"
                
                showNotification(title, body, "shared_alarms")
            }
            else -> {
                Log.d("FCM", "🔔 Received general notification")
                
                if (remoteMessage.notification != null) {
                    showNotification(
                        remoteMessage.notification!!.title ?: "Notification",
                        remoteMessage.notification!!.body ?: "You have a new notification",
                        "default_channel"
                    )
                }
            }
        }
    }

    private fun handleSharedAlarmData(data: Map<String, String>) {
        try {
            Log.d("FCM", "🔄 Processing shared alarm data: $data")
            
            val sharedItemId = data["sharedItemId"]
            val message = data["message"]
            
            Log.d("FCM", "📦 Shared item ID: $sharedItemId")
            Log.d("FCM", "💬 Message: $message")
            
            // Store received shared alarm info for app to process
            val sharedPreferences = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val editor = sharedPreferences.edit()
            
            editor.putString("flutter.last_received_shared_alarm_id", sharedItemId ?: "")
            editor.putString("flutter.last_received_shared_alarm_message", message ?: "")
            editor.putLong("flutter.last_received_shared_alarm_timestamp", System.currentTimeMillis())
            editor.apply()
            
            Log.d("FCM", "✅ Shared alarm data stored for app processing")
        } catch (e: Exception) {
            Log.e("FCM", "❌ Error processing shared alarm data: ${e.message}")
        }
    }

    private sealed class FirestoreRefreshResult {
        data class Authoritative(
            val schedule: AlarmUtils.FcmAuthoritativeSchedule,
            val displayAlarmTime: String
        ) : FirestoreRefreshResult()
        object ConfirmedInactive : FirestoreRefreshResult()
        object Unavailable : FirestoreRefreshResult()
    }

    private fun decodeBooleanDaysToSundayFirst(rawDays: Any?): String {
        val list = rawDays as? List<*> ?: return "0000000"
        if (list.size != 7) return "0000000"
        fun bit(v: Any?) = if (v == true || (v as? Number)?.toInt() == 1) '1' else '0'
        return buildString(7) {
            append(bit(list[6]))
            for (i in 0..5) {
                append(bit(list[i]))
            }
        }
    }

    private fun parseOffsetEntry(entry: Map<*, *>): Pair<Int, Boolean> {
        val dur = (entry["offsetDuration"] as? Number)?.toInt()
            ?: entry["offsetDuration"]?.toString()?.toIntOrNull()
            ?: 0
        val rawBefore = entry["isOffsetBefore"]
        val before = when (rawBefore) {
            is Boolean -> rawBefore
            is Number -> rawBefore.toInt() != 0
            is String -> rawBefore.equals("true", ignoreCase = true) || rawBefore == "1"
            else -> true
        }
        return dur.coerceAtLeast(0) to before
    }

    private fun parseMemberOffsetFromDoc(
        doc: DocumentSnapshot,
        userId: String,
        fallbackMinutes: Int,
        fallbackBefore: Boolean
    ): Pair<Int, Boolean> {
        if (userId.isEmpty()) return fallbackMinutes to fallbackBefore
        val rawOffsets = doc.get("offsetDetails") ?: return fallbackMinutes to fallbackBefore
        if (rawOffsets is Map<*, *>) {
            val mapEntry = rawOffsets[userId] as? Map<*, *>
            if (mapEntry != null) {
                return parseOffsetEntry(mapEntry)
            }
            return fallbackMinutes to fallbackBefore
        }
        if (rawOffsets is List<*>) {
            for (entry in rawOffsets) {
                val map = entry as? Map<*, *> ?: continue
                if (map["userId"]?.toString() != userId) continue
                return parseOffsetEntry(map)
            }
        }
        return fallbackMinutes to fallbackBefore
    }

    private fun fetchAuthoritativeScheduleFromFirestore(
        alarmId: String,
        cachedUserId: String,
        fallbackOffsetMinutes: Int,
        fallbackOffsetBefore: Boolean
    ): FirestoreRefreshResult {
        val maxAttempts = 2
        for (attempt in 1..maxAttempts) {
            try {
                val docRef = FirebaseFirestore.getInstance()
                    .collection("sharedAlarms")
                    .document(alarmId)
                val snap = Tasks.await(docRef.get(Source.SERVER), 4L, TimeUnit.SECONDS)
                if (!snap.exists()) {
                    return FirestoreRefreshResult.ConfirmedInactive
                }
                if (snap.getBoolean("isEnabled") == false) {
                    return FirestoreRefreshResult.ConfirmedInactive
                }
                if (cachedUserId.isNotEmpty()) {
                    val dismissed = snap.get("dismissedByUsers") as? List<*>
                    if (dismissed?.any { it?.toString() == cachedUserId } == true) {
                        return FirestoreRefreshResult.ConfirmedInactive
                    }
                }
                val daysMask = decodeBooleanDaysToSundayFirst(snap.get("days"))
                val baseDate = (snap.getString("mainAlarmDate") ?: snap.getString("alarmDate"))?.trim() ?: ""
                val ringOnBool = snap.getBoolean("mainRingOn") ?: snap.getBoolean("ringOn") ?: false
                val isTzEnabled = if (snap.getBoolean("isTimezoneEnabled") == true) 1 else 0
                val tzId = snap.getString("timezoneId")?.trim() ?: ""
                val targetTime = snap.getString("targetAlarmTime")?.trim()
                val targetDate = snap.getString("targetAlarmDate")?.trim()
                val mainTime = (snap.getString("mainAlarmTime") ?: snap.getString("alarmTime"))?.trim() ?: ""
                val scheduleVersion = snap.getLong("scheduleVersion")
                val (offsetMin, offsetBefore) = parseMemberOffsetFromDoc(
                    snap,
                    cachedUserId,
                    fallbackOffsetMinutes,
                    fallbackOffsetBefore
                )
                return FirestoreRefreshResult.Authoritative(
                    schedule = AlarmUtils.FcmAuthoritativeSchedule(
                        days = daysMask,
                        alarmDate = baseDate,
                        ringOn = if (ringOnBool) 1 else 0,
                        isTimezoneEnabled = isTzEnabled,
                        timezoneId = tzId,
                        targetAlarmTime = targetTime,
                        targetAlarmDate = targetDate,
                        mainAlarmTime = mainTime,
                        offsetMinutes = offsetMin,
                        isOffsetBefore = offsetBefore,
                        scheduleVersion = scheduleVersion
                    ),
                    displayAlarmTime = mainTime
                )
            } catch (e: Exception) {
                Log.w("FCM", "Firestore authoritative fetch attempt $attempt failed for $alarmId: ${e.message}")
                if (attempt < maxAttempts) {
                    try {
                        Thread.sleep(500L)
                    } catch (_: InterruptedException) {
                        return FirestoreRefreshResult.Unavailable
                    }
                }
            }
        }
        return FirestoreRefreshResult.Unavailable
    }

    private fun applyAuthoritativeMetadataToEditor(
        editor: android.content.SharedPreferences.Editor,
        meta: AlarmUtils.FcmAuthoritativeSchedule
    ) {
        editor.putString(AlarmUtils.PREF_SHARED_ALARM_DAYS, meta.days)
        editor.putString(AlarmUtils.PREF_SHARED_ALARM_DATE, meta.alarmDate ?: "")
        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_RING_ON, meta.ringOn == 1)
        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, meta.isTimezoneEnabled == 1)
        editor.putString(AlarmUtils.PREF_SHARED_ALARM_TZ_ID, meta.timezoneId)
        if (!meta.targetAlarmTime.isNullOrEmpty()) {
            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME, meta.targetAlarmTime)
        } else {
            editor.remove(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME)
        }
        if (!meta.targetAlarmDate.isNullOrEmpty()) {
            editor.putString(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE, meta.targetAlarmDate)
        } else {
            editor.remove(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE)
        }
        if (!meta.mainAlarmTime.isNullOrEmpty()) {
            editor.putString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, meta.mainAlarmTime)
        }
        editor.putInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, meta.offsetMinutes)
        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, meta.isOffsetBefore)
        meta.scheduleVersion?.takeIf { it > 0L }?.let { version ->
            editor.putLong(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION, version)
        }
    }

    private fun armRescheduledOutcomeUnderLock(
        sharedPreferences: android.content.SharedPreferences,
        alarmId: String,
        displayTime: String,
        outcome: AlarmUtils.FcmRescheduleOutcome.Scheduled,
        nowMillis: Long,
        payloadScheduleVersion: Long? = null
    ): Boolean {
        if (outcome.triggerAtMillis <= nowMillis) {
            val editor = sharedPreferences.edit()
                .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                .putString(
                    AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                    AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
                )
            AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
            editor.apply()
            Log.w("FCM", "⏳ Computed trigger is not in the future; retaining active alarm for full refresh")
            return false
        }

        val previousTriggerAtMs =
            sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
        val triggerAtMillis = outcome.triggerAtMillis
        val newIntervalToAlarm = (triggerAtMillis - nowMillis).coerceAtLeast(1L)

        val isActivityEnabled =
            sharedPreferences.getInt("flutter.shared_alarm_activity", 0) == 1
        val isLocationEnabled =
            sharedPreferences.getInt("flutter.shared_alarm_location", 0) == 1
        val location =
            sharedPreferences.getString("flutter.shared_alarm_location_data", "0.0,0.0")
                ?: "0.0,0.0"
        val locationConditionType =
            sharedPreferences.getInt("flutter.shared_alarm_location_condition", 2)
        val isWeatherEnabled =
            sharedPreferences.getInt("flutter.shared_alarm_weather", 0) == 1
        val weatherTypes =
            sharedPreferences.getString("flutter.shared_alarm_weather_types", "[]") ?: "[]"
        val weatherConditionType =
            sharedPreferences.getInt("flutter.shared_alarm_weather_condition", 2)

        val armed = AlarmUtils.scheduleAlarm(
            this,
            newIntervalToAlarm,
            if (isActivityEnabled) 1 else 0,
            if (isLocationEnabled) 1 else 0,
            location,
            locationConditionType,
            if (isWeatherEnabled) 1 else 0,
            weatherTypes,
            weatherConditionType,
            true,
            alarmId,
            scheduledTriggerAtMsOverride = triggerAtMillis,
            fireAtMillisOverride = triggerAtMillis
        )
        if (!armed) {
            var previousRestored = false
            if (previousTriggerAtMs > nowMillis) {
                previousRestored = AlarmUtils.scheduleAlarm(
                    this,
                    (previousTriggerAtMs - nowMillis).coerceAtLeast(1L),
                    if (isActivityEnabled) 1 else 0,
                    if (isLocationEnabled) 1 else 0,
                    location,
                    locationConditionType,
                    if (isWeatherEnabled) 1 else 0,
                    weatherTypes,
                    weatherConditionType,
                    true,
                    alarmId,
                    scheduledTriggerAtMsOverride = previousTriggerAtMs,
                    fireAtMillisOverride = previousTriggerAtMs
                )
            }
            val editor = sharedPreferences.edit()
                .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                .putString(
                    AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                    AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
                )
            AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
            editor.apply()
            if (!previousRestored) {
                BootReceiver.scheduleSharedAlarmRetry(
                    this,
                    0,
                    BootReceiver.BOOT_SHARED_ALARM_RETRY_DELAY_MS
                )
            }
            Log.e(
                "FCM",
                "❌ Failed to register rescheduled shared alarm $alarmId (previousRestored=$previousRestored); keeping resync pending"
            )
            return false
        }

        if (!isActivityEnabled) {
            cancelSharedActivityMonitor()
        }

        val timeFormat = SimpleDateFormat("HH:mm", Locale.getDefault())
        val formattedTime = timeFormat.format(Date(triggerAtMillis))
        val effectiveDisplay = if (formattedTime.isNotEmpty()) formattedTime else displayTime

        val editor = sharedPreferences.edit()
        editor.putString("flutter.shared_alarm_time", effectiveDisplay)
        editor.putLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, triggerAtMillis)
        editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
        editor.putString(
            AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
            AlarmUtils.SYNC_STATE_FCM_ARMED
        )
        editor.putLong(AlarmUtils.PREF_SHARED_ALARM_FCM_ARMED_AT_MS, nowMillis)
        val meta = outcome.appliedMetadata
        val effectiveRevision = meta?.scheduleVersion ?: payloadScheduleVersion
        if (effectiveRevision != null && effectiveRevision > 0L) {
            editor.putLong(AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION, effectiveRevision)
        }
        if (meta != null) {
            applyAuthoritativeMetadataToEditor(editor, meta)
        } else {
            outcome.recoveredMainAlarmTime?.let { recoveredMain ->
                editor.putString(AlarmUtils.PREF_SHARED_ALARM_MAIN_TIME, recoveredMain)
            }
            if (outcome.scheduleTimeChanged &&
                sharedPreferences.getInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, 0) == 0
            ) {
                editor.putBoolean(AlarmUtils.PREF_SHARED_ALARM_IS_TZ_ENABLED, false)
                editor.remove(AlarmUtils.PREF_SHARED_ALARM_TARGET_TIME)
                editor.remove(AlarmUtils.PREF_SHARED_ALARM_TARGET_DATE)
            }
        }
        AlarmUtils.bumpFcmArmGeneration(sharedPreferences, editor)
        AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
        editor.apply()
        return true
    }

    private fun handleRescheduleAlarm(data: Map<String, String>) {
        try {
            val alarmId = data["alarmId"] ?: data["firestoreAlarmId"] ?: ""
            val newAlarmTime = data["newAlarmTime"] ?: ""
            
            Log.d("FCM", "🔄 Handling reschedule for alarm: $alarmId to time: $newAlarmTime")
            
            if (alarmId.isEmpty() || newAlarmTime.isEmpty()) {
                Log.e("FCM", "❌ Missing required data for reschedule: alarmId=$alarmId, newTime=$newAlarmTime")
                return
            }

            val hasAuthoritativeSchedule = data["hasAuthoritativeSchedule"] == "true"
            val payloadDays = data["days"]
            val payloadRingOn = data["ringOn"]?.toIntOrNull()
            val payloadIsTzEnabled = data["isTimezoneEnabled"]?.toIntOrNull()
            val payloadTimezoneId = data["timezoneId"]
            val payloadTargetTime = data["targetAlarmTime"]
            val payloadTargetDate = data["targetAlarmDate"]
            val payloadOffsetMinutes = data["offsetMinutes"]?.toIntOrNull()
            val payloadScheduleVersion = data["scheduleVersion"]?.toLongOrNull()
            val payloadIsOffsetBefore = when (data["isOffsetBefore"]?.lowercase(Locale.ROOT)) {
                "true", "1" -> true
                "false", "0" -> false
                else -> null
            }

            val sharedPreferences = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            var rescheduled = false
            var needsBackgroundRefresh = false
            var stopProcessingPush = false
            var cachedTriggerAtMs = -1L
            var preFetchCacheGen = 0L
            var cachedRevision = -1L
            var previousCachedTime: String? = null
            var cachedUserId = ""
            var cachedOffsetMinutes = 0
            var cachedOffsetBefore = true

            synchronized(AlarmUtils.sharedCacheLock) {
                val currentAlarmId = sharedPreferences.getString("flutter.shared_alarm_id", "")
                val hasActiveSharedAlarm =
                    sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
                cachedTriggerAtMs = sharedPreferences.getLong(
                    AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS,
                    -1L
                )
                preFetchCacheGen = sharedPreferences.getLong(
                    AlarmUtils.PREF_SHARED_ALARM_CACHE_GENERATION,
                    0L
                )
                cachedRevision = sharedPreferences.getLong(
                    AlarmUtils.PREF_SHARED_ALARM_SCHEDULE_REVISION,
                    -1L
                )
                val cachedSyncState = sharedPreferences.getString(
                    AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                    ""
                ) ?: ""
                previousCachedTime = sharedPreferences.getString("flutter.shared_alarm_time", null)
                cachedUserId = sharedPreferences.getString(AlarmUtils.PREF_SHARED_ALARM_USER_ID, "") ?: ""
                cachedOffsetMinutes = sharedPreferences.getInt(AlarmUtils.PREF_SHARED_ALARM_OFFSET_MINUTES, 0)
                cachedOffsetBefore = sharedPreferences.getBoolean(AlarmUtils.PREF_SHARED_ALARM_OFFSET_BEFORE, true)

                if (!hasActiveSharedAlarm || currentAlarmId != alarmId) {
                    Log.d("FCM", "⚠️ This alarm is not currently active on this device, ignoring reschedule")
                    stopProcessingPush = true
                    return@synchronized
                }

                val hasNativeSharedTimer = PendingIntent.getBroadcast(
                    this,
                    MainActivity.REQUEST_CODE_SHARED_ALARM,
                    Intent(this, AlarmReceiver::class.java).apply {
                        putExtra("isSharedAlarm", true)
                    },
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
                ) != null

                when (
                    AlarmUtils.evaluateFcmPushRevisionGate(
                        hasAuthoritativeSchedule = hasAuthoritativeSchedule,
                        payloadScheduleVersion = payloadScheduleVersion,
                        cachedScheduleVersion = cachedRevision,
                        hasNativeTimer = hasNativeSharedTimer,
                        syncState = cachedSyncState
                    )
                ) {
                    AlarmUtils.FcmRevisionDecision.REJECT_STALE -> {
                        Log.w(
                            "FCM",
                            "Ignoring stale FCM reschedule push for $alarmId (payloadVersion=$payloadScheduleVersion < cachedVersion=$cachedRevision)"
                        )
                        stopProcessingPush = true
                        return@synchronized
                    }
                    AlarmUtils.FcmRevisionDecision.SKIP_ALREADY_APPLIED -> {
                        Log.d(
                            "FCM",
                            "Skipping duplicate FCM reschedule push for $alarmId at version $payloadScheduleVersion"
                        )
                        stopProcessingPush = true
                        return@synchronized
                    }
                    AlarmUtils.FcmRevisionDecision.NEEDS_SERVER_REFRESH -> {
                        needsBackgroundRefresh = true
                        return@synchronized
                    }
                    AlarmUtils.FcmRevisionDecision.PROCEED_AUTHORITATIVE -> Unit
                }

                val nowMillis = System.currentTimeMillis()
                val fcmOutcome = AlarmUtils.resolveFcmRescheduleSchedule(
                    context = this,
                    sharedPreferences = sharedPreferences,
                    sharedAlarmId = alarmId,
                    newAlarmTime = newAlarmTime,
                    nowMillis = nowMillis,
                    payloadAlarmDate = data["alarmDate"],
                    payloadTriggerAtMs = data["scheduledTriggerAtMs"]?.toLongOrNull(),
                    payloadMainAlarmTime = data["mainAlarmTime"],
                    hasAuthoritativeSchedule = hasAuthoritativeSchedule,
                    payloadDays = payloadDays,
                    payloadRingOn = payloadRingOn,
                    payloadIsTimezoneEnabled = payloadIsTzEnabled,
                    payloadTimezoneId = payloadTimezoneId,
                    payloadTargetAlarmTime = payloadTargetTime,
                    payloadTargetAlarmDate = payloadTargetDate,
                    payloadOffsetMinutes = payloadOffsetMinutes,
                    payloadIsOffsetBefore = payloadIsOffsetBefore
                )
                when (fcmOutcome) {
                    is AlarmUtils.FcmRescheduleOutcome.RetryableLookupFailure,
                    is AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh -> {
                        needsBackgroundRefresh = true
                    }
                    is AlarmUtils.FcmRescheduleOutcome.ConfirmedNoOccurrence -> {
                        Log.e("FCM", "❌ Confirmed no future occurrence remains for $alarmId ($newAlarmTime)")
                        cancelSharedAlarm()
                        clearSharedAlarmData(
                            expectedAlarmId = alarmId,
                            expectedTriggerAtMs = cachedTriggerAtMs,
                            expectedCacheGeneration = preFetchCacheGen
                        )
                    }
                    is AlarmUtils.FcmRescheduleOutcome.Scheduled -> {
                        rescheduled = armRescheduledOutcomeUnderLock(
                            sharedPreferences = sharedPreferences,
                            alarmId = alarmId,
                            displayTime = newAlarmTime,
                            outcome = fcmOutcome,
                            nowMillis = nowMillis,
                            payloadScheduleVersion = payloadScheduleVersion
                        )
                    }
                }
            }

            if (stopProcessingPush) {
                return
            }

            if (needsBackgroundRefresh) {
                val refreshResult = fetchAuthoritativeScheduleFromFirestore(
                    alarmId = alarmId,
                    cachedUserId = cachedUserId,
                    fallbackOffsetMinutes = payloadOffsetMinutes ?: cachedOffsetMinutes,
                    fallbackOffsetBefore = payloadIsOffsetBefore ?: cachedOffsetBefore
                )
                synchronized(AlarmUtils.sharedCacheLock) {
                    val currentIdNow = sharedPreferences.getString("flutter.shared_alarm_id", "")
                    val activeNow = sharedPreferences.getBoolean("flutter.has_active_shared_alarm", false)
                    val triggerNow = sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_TRIGGER_AT_MS, -1L)
                    val cacheGenNow = sharedPreferences.getLong(AlarmUtils.PREF_SHARED_ALARM_CACHE_GENERATION, 0L)
                    if (!activeNow ||
                        currentIdNow != alarmId ||
                        triggerNow != cachedTriggerAtMs ||
                        cacheGenNow != preFetchCacheGen
                    ) {
                        Log.d("FCM", "Aborting deferred FCM refresh for $alarmId; shared cache changed concurrently")
                        return@synchronized
                    }
                    when (refreshResult) {
                        is FirestoreRefreshResult.ConfirmedInactive -> {
                            cancelSharedAlarm()
                            clearSharedAlarmData(
                                expectedAlarmId = alarmId,
                                expectedTriggerAtMs = cachedTriggerAtMs,
                                expectedCacheGeneration = preFetchCacheGen
                            )
                        }
                        is FirestoreRefreshResult.Unavailable -> {
                            val editor = sharedPreferences.edit()
                                .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                                .putString(
                                    AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                                    AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
                                )
                            AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
                            editor.apply()
                            Log.w("FCM", "⏳ Background Firestore refresh unavailable for $alarmId; preserving active alarm")
                        }
                        is FirestoreRefreshResult.Authoritative -> {
                            val fetchedVersion = refreshResult.schedule.scheduleVersion
                            if (fetchedVersion != null && cachedRevision > 0L && fetchedVersion < cachedRevision) {
                                Log.w("FCM", "Aborting deferred FCM refresh for $alarmId; server version $fetchedVersion < cached $cachedRevision")
                                return@synchronized
                            }
                            val nowAfterFetch = System.currentTimeMillis()
                            val effectiveTime = refreshResult.displayAlarmTime.ifBlank { newAlarmTime }
                            val authOutcome = AlarmUtils.computeFcmRescheduledTriggerAtMillis(
                                newAlarmTime = effectiveTime,
                                previousCachedTime = previousCachedTime,
                                days = refreshResult.schedule.days,
                                alarmDate = refreshResult.schedule.alarmDate,
                                ringOn = refreshResult.schedule.ringOn,
                                isTimezoneEnabled = refreshResult.schedule.isTimezoneEnabled,
                                timezoneId = refreshResult.schedule.timezoneId,
                                targetAlarmTime = refreshResult.schedule.targetAlarmTime,
                                targetAlarmDate = refreshResult.schedule.targetAlarmDate,
                                hasScheduleMetadata = true,
                                nowMillis = nowAfterFetch,
                                mainAlarmTime = refreshResult.schedule.mainAlarmTime,
                                offsetMinutes = refreshResult.schedule.offsetMinutes,
                                isOffsetBefore = refreshResult.schedule.isOffsetBefore,
                                hasAuthoritativeSchedule = true,
                                payloadDays = refreshResult.schedule.days,
                                payloadAlarmDate = refreshResult.schedule.alarmDate,
                                payloadRingOn = refreshResult.schedule.ringOn,
                                payloadIsTimezoneEnabled = refreshResult.schedule.isTimezoneEnabled,
                                payloadTimezoneId = refreshResult.schedule.timezoneId,
                                payloadTargetAlarmTime = refreshResult.schedule.targetAlarmTime,
                                payloadTargetAlarmDate = refreshResult.schedule.targetAlarmDate,
                                payloadMainAlarmTime = refreshResult.schedule.mainAlarmTime,
                                payloadOffsetMinutes = refreshResult.schedule.offsetMinutes,
                                payloadIsOffsetBefore = refreshResult.schedule.isOffsetBefore
                            )
                            when (authOutcome) {
                                is AlarmUtils.FcmRescheduleOutcome.ConfirmedNoOccurrence -> {
                                    cancelSharedAlarm()
                                    clearSharedAlarmData(
                                        expectedAlarmId = alarmId,
                                        expectedTriggerAtMs = cachedTriggerAtMs,
                                        expectedCacheGeneration = preFetchCacheGen
                                    )
                                }
                                is AlarmUtils.FcmRescheduleOutcome.RetryableLookupFailure,
                                is AlarmUtils.FcmRescheduleOutcome.NeedsFullRefresh -> {
                                    val editor = sharedPreferences.edit()
                                        .putBoolean(AlarmUtils.PREF_SHARED_ALARM_FCM_RESCHEDULED, true)
                                        .putString(
                                            AlarmUtils.PREF_SHARED_ALARM_NATIVE_SYNC_STATE,
                                            AlarmUtils.SYNC_STATE_NEEDS_FULL_REFRESH
                                        )
                                    AlarmUtils.bumpSharedCacheGeneration(sharedPreferences, editor)
                                    editor.apply()
                                }
                                is AlarmUtils.FcmRescheduleOutcome.Scheduled -> {
                                    val outcomeWithVersion = if (fetchedVersion != null && authOutcome.appliedMetadata != null) {
                                        authOutcome.copy(
                                            appliedMetadata = authOutcome.appliedMetadata.copy(
                                                scheduleVersion = fetchedVersion
                                            )
                                        )
                                    } else {
                                        authOutcome
                                    }
                                    rescheduled = armRescheduledOutcomeUnderLock(
                                        sharedPreferences = sharedPreferences,
                                        alarmId = alarmId,
                                        displayTime = effectiveTime,
                                        outcome = outcomeWithVersion,
                                        nowMillis = nowAfterFetch,
                                        payloadScheduleVersion = fetchedVersion
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if (!rescheduled) {
                return
            }
            
            Log.d("FCM", "✅ Successfully rescheduled shared alarm to: $newAlarmTime")
            
            // Log the rescheduling
            val logdbHelper = LogDatabaseHelper(this)
            logdbHelper.insertLog(
                "Shared alarm rescheduled remotely to $newAlarmTime (ID: $alarmId)",
                status = LogDatabaseHelper.Status.SUCCESS,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0,
                alarmID = alarmId
            )
            
            showNotification(
                "Alarm Updated",
                "Your shared alarm has been updated to $newAlarmTime"
            )
            
        } catch (e: Exception) {
            Log.e("FCM", "❌ Error handling reschedule alarm: ${e.message}")
            
            // Log the error
            val logdbHelper = LogDatabaseHelper(this)
            logdbHelper.insertLog(
                "Failed to reschedule shared alarm remotely: ${e.message}",
                status = LogDatabaseHelper.Status.ERROR,
                type = LogDatabaseHelper.LogType.DEV,
                hasRung = 0
            )
        }
    }
    
    private fun cancelSharedActivityMonitor() {
        try {
            val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(this, ScreenMonitorService::class.java).apply {
                putExtra("isSharedAlarm", true)
            }
            val pendingIntent = PendingIntent.getService(
                this,
                MainActivity.REQUEST_CODE_SHARED_ACTIVITY,
                intent,
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_MUTABLE
            ) ?: return
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
        } catch (e: Exception) {
            Log.e("FCM", "❌ Error canceling shared activity monitor: ${e.message}")
        }
    }

    private fun cancelSharedAlarm() {
        cancelSharedActivityMonitor()
        try {
            val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(this, AlarmReceiver::class.java).apply {
                putExtra("isSharedAlarm", true)
            }
            
            val pendingIntent = PendingIntent.getBroadcast(
                this,
                MainActivity.REQUEST_CODE_SHARED_ALARM,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            
            alarmManager.cancel(pendingIntent)
            pendingIntent.cancel()
            Log.d("FCM", "🗑️ Canceled existing shared alarm")
        } catch (e: Exception) {
            Log.e("FCM", "❌ Error canceling shared alarm: ${e.message}")
        }
    }
    
    private fun clearSharedAlarmData(
        expectedAlarmId: String? = null,
        expectedTriggerAtMs: Long? = null,
        expectedCacheGeneration: Long? = null
    ) {
        AlarmUtils.clearSharedAlarmCacheKeys(
            this,
            expectedAlarmId = expectedAlarmId,
            expectedTriggerAtMs = expectedTriggerAtMs,
            expectedCacheGeneration = expectedCacheGeneration
        )
        Log.d("FCM", "🧹 Cleared shared alarm data")
    }

    private fun showNotification(title: String, message: String, channelId: String = "alarm_updates") {
        try {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            
            // Create notification channels
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                createNotificationChannels(notificationManager)
            }
            
            // Create intent for when notification is tapped
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
                putExtra("from_notification", true)
                putExtra("notification_type", channelId)
            }
            
            val pendingIntent = PendingIntent.getActivity(
                this, 
                System.currentTimeMillis().toInt(), 
                intent, 
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            )
            
            val notification = NotificationCompat.Builder(this, channelId)
                .setContentTitle(title)
                .setContentText(message)
                .setStyle(NotificationCompat.BigTextStyle().bigText(message))
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setContentIntent(pendingIntent)
                .build()
            
            val notificationId = System.currentTimeMillis().toInt()
            notificationManager.notify(notificationId, notification)
            
            Log.d("FCM", "📬 Notification shown: $title - $message (Channel: $channelId, ID: $notificationId)")
        } catch (e: Exception) {
            Log.e("FCM", "❌ Error showing notification: ${e.message}")
        }
    }

    private fun createNotificationChannels(notificationManager: NotificationManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Alarm updates channel
            val alarmUpdatesChannel = NotificationChannel(
                "alarm_updates",
                "Alarm Updates", 
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notifications for shared alarm updates"
                enableVibration(true)
                enableLights(true)
                setSound(android.provider.Settings.System.DEFAULT_NOTIFICATION_URI, null)
            }
            
            // Shared alarms channel
            val sharedAlarmsChannel = NotificationChannel(
                "shared_alarms",
                "Shared Alarms",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notifications for new shared alarms"
                enableVibration(true)
                enableLights(true)
                setSound(android.provider.Settings.System.DEFAULT_NOTIFICATION_URI, null)
            }
            
            // Default channel
            val defaultChannel = NotificationChannel(
                "default_channel",
                "General Notifications",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "General app notifications"
            }
            
            notificationManager.createNotificationChannel(alarmUpdatesChannel)
            notificationManager.createNotificationChannel(sharedAlarmsChannel)
            notificationManager.createNotificationChannel(defaultChannel)
            
            Log.d("FCM", "✅ Notification channels created")
        }
    }

    private fun isAppInForeground(): Boolean {
        val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val appProcesses = activityManager.runningAppProcesses ?: return false
        
        val packageName = packageName
        for (appProcess in appProcesses) {
            if (appProcess.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND 
                && appProcess.processName == packageName) {
                return true
            }
        }
        return false
    }
}