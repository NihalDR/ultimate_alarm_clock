package com.ccextractor.ultimate_alarm_clock

import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.SystemClock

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
    }

    private val locationManager: LocationManager by lazy {
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    }

    fun getCurrentLocationFix(maxAgeMs: Long = MAX_LOCATION_AGE_MS): LocationFix? {
        try {
            val nowMillis = System.currentTimeMillis()
            val nowElapsedNanos = SystemClock.elapsedRealtimeNanos()
            val candidateProviders = linkedSetOf(
                LocationManager.GPS_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.PASSIVE_PROVIDER
            )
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
                    val fix = LocationFix(
                        latitude = location.latitude,
                        longitude = location.longitude,
                        timeMs = location.time,
                        elapsedRealtimeNanos = location.elapsedRealtimeNanos,
                        accuracyMeters = location.accuracy
                    )
                    if (!isFixFresh(fix, nowMillis, nowElapsedNanos, maxAgeMs)) {
                        android.util.Log.w(
                            "LocationHelper",
                            "Ignoring stale location from $provider (time=${fix.timeMs}, elapsedNanos=${fix.elapsedRealtimeNanos})"
                        )
                        continue
                    }
                    if (bestFreshFix == null ||
                        fix.timeMs > bestFreshFix.timeMs ||
                        (fix.timeMs == bestFreshFix.timeMs && fix.accuracyMeters < bestFreshFix.accuracyMeters)
                    ) {
                        bestFreshFix = fix
                    }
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
        } catch (e: SecurityException) {
            android.util.Log.e("LocationHelper", "Security exception getting location: ${e.message}")
        } catch (e: Exception) {
            android.util.Log.e("LocationHelper", "Error getting location: ${e.message}")
        }

        android.util.Log.w("LocationHelper", "No fresh location available from any provider")
        return null
    }

    fun getCurrentLocation(maxAgeMs: Long = MAX_LOCATION_AGE_MS): String {
        val fix = getCurrentLocationFix(maxAgeMs = maxAgeMs) ?: return "null"
        return "${fix.latitude},${fix.longitude}"
    }
}