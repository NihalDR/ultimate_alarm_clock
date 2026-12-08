package com.ccextractor.ultimate_alarm_clock

import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.HandlerThread
import android.os.SystemClock
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.function.Consumer

class LocationHelper(private val context: Context) {

    data class LocationFix(
        val latitude: Double,
        val longitude: Double,
        val timeMs: Long,
        val elapsedRealtimeNanos: Long = 0L,
        val accuracyMeters: Float = Float.MAX_VALUE
    )

    companion object {
        const val MAX_LOCATION_AGE_MS = 10L * 60_000L
        const val DEFAULT_ACTIVE_LOCATION_TIMEOUT_MS = 5_000L

        internal fun isFixFresh(
            fix: LocationFix,
            nowMillis: Long = System.currentTimeMillis(),
            nowElapsedNanos: Long = 0L,
            maxAgeMs: Long = MAX_LOCATION_AGE_MS
        ): Boolean {
            if (!fix.latitude.isFinite() || !fix.longitude.isFinite()) {
                return false
            }
            if (fix.elapsedRealtimeNanos > 0L && nowElapsedNanos > 0L) {
                val ageNanos = nowElapsedNanos - fix.elapsedRealtimeNanos
                return ageNanos >= 0L && ageNanos <= maxAgeMs * 1_000_000L
            }
            if (fix.timeMs > 0L) {
                val ageMs = nowMillis - fix.timeMs
                return ageMs in 0L..maxAgeMs
            }
            return false
        }

        internal fun selectBetterFreshFix(
            currentBest: LocationFix?,
            candidate: LocationFix
        ): LocationFix {
            if (currentBest == null) return candidate
            val candAccuracy =
                if (candidate.accuracyMeters.isFinite() && candidate.accuracyMeters >= 0f) {
                    candidate.accuracyMeters
                } else {
                    Float.MAX_VALUE
                }
            val bestAccuracy =
                if (currentBest.accuracyMeters.isFinite() && currentBest.accuracyMeters >= 0f) {
                    currentBest.accuracyMeters
                } else {
                    Float.MAX_VALUE
                }
            if (candidate.elapsedRealtimeNanos > 0L && currentBest.elapsedRealtimeNanos > 0L) {
                if (candidate.elapsedRealtimeNanos != currentBest.elapsedRealtimeNanos) {
                    return if (candidate.elapsedRealtimeNanos > currentBest.elapsedRealtimeNanos) {
                        candidate
                    } else {
                        currentBest
                    }
                }
                return if (candAccuracy < bestAccuracy) candidate else currentBest
            }
            if (candidate.timeMs != currentBest.timeMs) {
                return if (candidate.timeMs > currentBest.timeMs) candidate else currentBest
            }
            return if (candAccuracy < bestAccuracy) candidate else currentBest
        }

        internal class ProviderWaitTracker(
            totalProviders: Int,
            private val onRelease: () -> Unit
        ) {
            private val lock = Any()
            private var pending = totalProviders.coerceAtLeast(0)
            private var bestFix: LocationFix? = null
            private var released = false

            fun onFreshFix(candidate: LocationFix) {
                var shouldRelease = false
                synchronized(lock) {
                    bestFix = selectBetterFreshFix(bestFix, candidate)
                    if (pending > 0) {
                        pending -= 1
                    }
                    if (!released) {
                        released = true
                        shouldRelease = true
                    }
                }
                if (shouldRelease) {
                    onRelease()
                }
            }

            fun onProviderTerminated() {
                var shouldRelease = false
                synchronized(lock) {
                    if (pending > 0) {
                        pending -= 1
                    }
                    if (!released && pending == 0) {
                        released = true
                        shouldRelease = true
                    }
                }
                if (shouldRelease) {
                    onRelease()
                }
            }

            fun hasPendingWithoutResult(): Boolean = synchronized(lock) {
                !released && pending > 0 && bestFix == null
            }

            fun bestResult(): LocationFix? = synchronized(lock) { bestFix }
        }
    }

    private val locationManager: LocationManager by lazy {
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    }

    private fun toLocationFix(location: Location): LocationFix {
        return LocationFix(
            latitude = location.latitude,
            longitude = location.longitude,
            timeMs = location.time,
            elapsedRealtimeNanos = location.elapsedRealtimeNanos,
            accuracyMeters = location.accuracy
        )
    }

    private fun requestActiveFreshFix(
        candidateProviders: Collection<String>,
        maxAgeMs: Long,
        timeoutMs: Long
    ): LocationFix? {
        if (timeoutMs <= 0L) return null
        val activeProviders = candidateProviders.filter { provider ->
            provider != LocationManager.PASSIVE_PROVIDER &&
                runCatching { locationManager.isProviderEnabled(provider) }.getOrDefault(false)
        }
        if (activeProviders.isEmpty()) return null

        val latch = CountDownLatch(1)
        val tracker = ProviderWaitTracker(activeProviders.size) { latch.countDown() }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val executor = Executors.newSingleThreadExecutor()
            val signals = mutableListOf<CancellationSignal>()
            try {
                for (provider in activeProviders) {
                    val signal = CancellationSignal()
                    signals.add(signal)
                    try {
                        locationManager.getCurrentLocation(
                            provider,
                            signal,
                            executor,
                            Consumer<Location?> { location ->
                                if (location == null) {
                                    tracker.onProviderTerminated()
                                    return@Consumer
                                }
                                val fix = toLocationFix(location)
                                val nowMs = System.currentTimeMillis()
                                val nowElapsed = SystemClock.elapsedRealtimeNanos()
                                if (isFixFresh(fix, nowMs, nowElapsed, maxAgeMs)) {
                                    tracker.onFreshFix(fix)
                                } else {
                                    tracker.onProviderTerminated()
                                }
                            }
                        )
                    } catch (_: SecurityException) {
                        android.util.Log.w("LocationHelper", "No permission for active provider $provider")
                        tracker.onProviderTerminated()
                    } catch (_: Exception) {
                        tracker.onProviderTerminated()
                    }
                }
                if (tracker.hasPendingWithoutResult()) {
                    latch.await(timeoutMs, TimeUnit.MILLISECONDS)
                }
            } finally {
                signals.forEach { it.cancel() }
                executor.shutdownNow()
            }
        } else {
            val handlerThread = HandlerThread("LocationHelperActiveFix").apply { start() }
            val registeredListeners = mutableListOf<LocationListener>()
            try {
                for (provider in activeProviders) {
                    var completed = false
                    val listener = object : LocationListener {
                        override fun onLocationChanged(location: Location) {
                            val fix = toLocationFix(location)
                            val nowMs = System.currentTimeMillis()
                            val nowElapsed = SystemClock.elapsedRealtimeNanos()
                            if (isFixFresh(fix, nowMs, nowElapsed, maxAgeMs)) {
                                if (!completed) {
                                    completed = true
                                    tracker.onFreshFix(fix)
                                }
                            } else if (!completed) {
                                completed = true
                                tracker.onProviderTerminated()
                            }
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                        override fun onProviderEnabled(provider: String) {}
                        override fun onProviderDisabled(provider: String) {
                            if (!completed) {
                                completed = true
                                tracker.onProviderTerminated()
                            }
                        }
                    }
                    try {
                        @Suppress("DEPRECATION")
                        locationManager.requestSingleUpdate(provider, listener, handlerThread.looper)
                        registeredListeners.add(listener)
                    } catch (_: SecurityException) {
                        android.util.Log.w("LocationHelper", "No permission for active provider $provider")
                        if (!completed) {
                            completed = true
                            tracker.onProviderTerminated()
                        }
                    } catch (_: Exception) {
                        if (!completed) {
                            completed = true
                            tracker.onProviderTerminated()
                        }
                    }
                }
                if (registeredListeners.isNotEmpty() && tracker.hasPendingWithoutResult()) {
                    latch.await(timeoutMs, TimeUnit.MILLISECONDS)
                }
            } finally {
                registeredListeners.forEach { listener ->
                    runCatching { locationManager.removeUpdates(listener) }
                }
                handlerThread.quitSafely()
            }
        }

        return tracker.bestResult()
    }

    fun getCurrentLocationFix(
        maxAgeMs: Long = MAX_LOCATION_AGE_MS,
        activeRequestTimeoutMs: Long = DEFAULT_ACTIVE_LOCATION_TIMEOUT_MS
    ): LocationFix? {
        try {
            val nowMillis = System.currentTimeMillis()
            val nowElapsedNanos = SystemClock.elapsedRealtimeNanos()
            val candidateProviders = linkedSetOf(
                LocationManager.GPS_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.PASSIVE_PROVIDER
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                candidateProviders.add(LocationManager.FUSED_PROVIDER)
            }
            try {
                candidateProviders.addAll(locationManager.getProviders(true))
            } catch (_: Exception) {
            }

            var bestFreshFix: LocationFix? = null
            for (provider in candidateProviders) {
                try {
                    if (!locationManager.isProviderEnabled(provider)) {
                        android.util.Log.d("LocationHelper", "Provider $provider is not enabled")
                        continue
                    }
                    val location = locationManager.getLastKnownLocation(provider) ?: continue
                    val fix = toLocationFix(location)
                    if (!isFixFresh(fix, nowMillis, nowElapsedNanos, maxAgeMs)) {
                        android.util.Log.w(
                            "LocationHelper",
                            "Ignoring stale location from $provider (time=${fix.timeMs}, elapsedNanos=${fix.elapsedRealtimeNanos})"
                        )
                        continue
                    }
                    bestFreshFix = selectBetterFreshFix(bestFreshFix, fix)
                } catch (e: SecurityException) {
                    android.util.Log.w("LocationHelper", "No permission for provider $provider")
                }
            }

            if (bestFreshFix != null) {
                android.util.Log.d(
                    "LocationHelper",
                    "Using fresh location: ${bestFreshFix.latitude},${bestFreshFix.longitude} (accuracy=${bestFreshFix.accuracyMeters}m)"
                )
                return bestFreshFix
            }

            val activeFix = requestActiveFreshFix(
                candidateProviders = candidateProviders,
                maxAgeMs = maxAgeMs,
                timeoutMs = activeRequestTimeoutMs
            )
            if (activeFix != null) {
                android.util.Log.d(
                    "LocationHelper",
                    "Using active fresh location: ${activeFix.latitude},${activeFix.longitude} (accuracy=${activeFix.accuracyMeters}m)"
                )
                return activeFix
            }
        } catch (e: SecurityException) {
            android.util.Log.e("LocationHelper", "Security exception getting location: ${e.message}")
        } catch (e: Exception) {
            android.util.Log.e("LocationHelper", "Error getting location: ${e.message}")
        }

        android.util.Log.w("LocationHelper", "No fresh location available from any provider")
        return null
    }

    fun getCurrentLocation(
        maxAgeMs: Long = MAX_LOCATION_AGE_MS,
        activeRequestTimeoutMs: Long = DEFAULT_ACTIVE_LOCATION_TIMEOUT_MS
    ): String {
        val fix = getCurrentLocationFix(
            maxAgeMs = maxAgeMs,
            activeRequestTimeoutMs = activeRequestTimeoutMs
        ) ?: return "null"
        return "${fix.latitude},${fix.longitude}"
    }
}