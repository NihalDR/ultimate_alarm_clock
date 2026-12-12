package com.ccextractor.ultimate_alarm_clock

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.util.Log
import java.text.ParseException
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

internal data class TimerRow(
    val id: Int,
    val timerValue: Long,
    val timerName: String,
    val startedOn: String,
    val isPaused: Int = 0,
)

private val STARTED_ON_REGEX =
    Regex("^(\\d{4}-\\d{2}-\\d{2})[ T](\\d{2}:\\d{2}:\\d{2})(?:\\.(\\d+))?([Zz]|[+-]\\d{2}:?\\d{2})?$")

@JvmOverloads
fun getLatestTimer(
    db: SQLiteDatabase,
    nowMillis: Long = System.currentTimeMillis(),
    timeZone: TimeZone = TimeZone.getDefault(),
): Triple<Int, Long, String>? {
    return try {
        val rows = mutableListOf<TimerRow>()
        db.rawQuery(
            """
            SELECT id, timerValue, timerName, startedOn
            FROM timers
            WHERE isPaused = 0
            """.trimIndent(),
            null,
        ).use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow("id")
            val timerValueCol = cursor.getColumnIndexOrThrow("timerValue")
            val timerNameCol = cursor.getColumnIndexOrThrow("timerName")
            val startedOnCol = cursor.getColumnIndexOrThrow("startedOn")
            while (cursor.moveToNext()) {
                rows.add(
                    TimerRow(
                        id = cursor.getInt(idCol),
                        timerValue = cursor.getLong(timerValueCol),
                        timerName = cursor.getString(timerNameCol) ?: "",
                        startedOn = cursor.getString(startedOnCol) ?: "",
                        isPaused = 0,
                    ),
                )
            }
        }
        selectLatestTimer(rows, nowMillis, timeZone)
    } catch (e: SQLiteException) {
        Log.w("TimerFunctions", "Failed to read timers table: ${e.message}")
        null
    } catch (e: IllegalArgumentException) {
        Log.w("TimerFunctions", "Unexpected timers schema: ${e.message}")
        null
    }
}

fun pauseTimer(db: SQLiteDatabase, timerId: Int): Boolean {
    val contentValues = ContentValues()
    contentValues.put("isPaused", 1)

    val rowsAffected = db.update("timers", contentValues, "id = ?", arrayOf(timerId.toString()))

    return rowsAffected > 0
}

@JvmOverloads
fun isFutureDatetimeWithMillis(
    datetimeString: String,
    milliseconds: Long,
    nowMillis: Long = System.currentTimeMillis(),
    timeZone: TimeZone = TimeZone.getDefault(),
): Long {
    if (milliseconds <= 0L) {
        return 0L
    }
    val startMillis = parseStartedOnMillis(datetimeString, timeZone) ?: return 0L
    val endMillis = if (startMillis > Long.MAX_VALUE - milliseconds) {
        Long.MAX_VALUE
    } else {
        startMillis + milliseconds
    }
    val remaining = endMillis - nowMillis
    return if (remaining > 0L) remaining else 0L
}

internal fun parseStartedOnMillis(
    datetimeString: String,
    timeZone: TimeZone = TimeZone.getDefault(),
): Long? {
    val match = STARTED_ON_REGEX.matchEntire(datetimeString.trim()) ?: return null
    val (datePart, timePart, fractionPart, tzPart) = match.destructured
    val effectiveTimeZone = when {
        tzPart.isEmpty() -> timeZone
        tzPart.equals("Z", ignoreCase = true) -> TimeZone.getTimeZone("UTC")
        else -> {
            val sign = tzPart[0]
            val digits = tzPart.substring(1).replace(":", "")
            val hours = digits.substring(0, 2).toInt()
            val minutes = digits.substring(2, 4).toInt()
            if (hours !in 0..23 || minutes !in 0..59) {
                return null
            }
            TimeZone.getTimeZone("GMT$sign${digits.substring(0, 2)}:${digits.substring(2, 4)}")
        }
    }
    val baseDate = try {
        SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).apply {
            this.timeZone = effectiveTimeZone
            isLenient = false
        }.parse("$datePart $timePart")
    } catch (e: ParseException) {
        return null
    } ?: return null

    val millis = if (fractionPart.isEmpty()) {
        0L
    } else {
        fractionPart.take(3).padEnd(3, '0').toLong()
    }
    return baseDate.time + millis
}

internal fun selectLatestTimer(
    candidates: Iterable<TimerRow>,
    nowMillis: Long = System.currentTimeMillis(),
    timeZone: TimeZone = TimeZone.getDefault(),
): Triple<Int, Long, String>? {
    var bestRow: TimerRow? = null
    var bestRemaining = Long.MAX_VALUE
    for (row in candidates) {
        if (row.isPaused != 0 || row.timerValue <= 0L) {
            continue
        }
        val remaining = isFutureDatetimeWithMillis(
            datetimeString = row.startedOn,
            milliseconds = row.timerValue,
            nowMillis = nowMillis,
            timeZone = timeZone,
        )
        if (remaining <= 0L) {
            continue
        }
        if (bestRow == null ||
            remaining < bestRemaining ||
            (remaining == bestRemaining && row.id < bestRow.id)
        ) {
            bestRow = row
            bestRemaining = remaining
        }
    }
    return bestRow?.let { Triple(it.id, bestRemaining, it.timerName) }
}

internal fun formatTimerDuration(milliseconds: Long): String {
    val totalSeconds = milliseconds.coerceAtLeast(0L) / 1000L
    val seconds = totalSeconds % 60L
    val minutes = (totalSeconds / 60L) % 60L
    val hours = totalSeconds / 3600L
    return if (hours > 0L) {
        String.format(Locale.US, "%02d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format(Locale.US, "%02d:%02d", minutes, seconds)
    }
}
