package com.ccextractor.ultimate_alarm_clock
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

class DatabaseHelper(context: Context) : SQLiteOpenHelper(context, DATABASE_NAME, null, DATABASE_VERSION) {

    companion object {
        const val DATABASE_VERSION = 7
        const val DATABASE_NAME = "alarms.db"

        fun upgradeAlarmsTable(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            if (oldVersion < 2) {
                addColumnIfMissing(db, "weatherConditionType INTEGER NOT NULL DEFAULT 2")
            }
            if (oldVersion < 3) {
                addColumnIfMissing(db, "activityConditionType INTEGER NOT NULL DEFAULT 2")
            }
            if (oldVersion < 4) {
                addColumnIfMissing(db, "isSunriseEnabled INTEGER NOT NULL DEFAULT 0")
                addColumnIfMissing(db, "sunriseDuration INTEGER NOT NULL DEFAULT 30")
                addColumnIfMissing(db, "sunriseIntensity REAL NOT NULL DEFAULT 1.0")
                addColumnIfMissing(db, "sunriseColorScheme INTEGER NOT NULL DEFAULT 0")
            }
            if (oldVersion < 5) {
                addColumnIfMissing(db, "smartControlCombinationType INTEGER NOT NULL DEFAULT 0")
            }
            if (oldVersion < 6) {
                addColumnIfMissing(db, "timezoneId TEXT NOT NULL DEFAULT ''")
                addColumnIfMissing(db, "isTimezoneEnabled INTEGER NOT NULL DEFAULT 0")
                addColumnIfMissing(db, "targetTimezoneOffset INTEGER NOT NULL DEFAULT 0")
            }
            if (oldVersion < 7) {
                addColumnIfMissing(db, "maxSnoozeCount INTEGER DEFAULT 3")
                addColumnIfMissing(db, "targetAlarmTime TEXT")
                addColumnIfMissing(db, "targetAlarmDate TEXT")
            }
        }

        private fun addColumnIfMissing(db: SQLiteDatabase, definition: String) {
            try {
                db.execSQL("ALTER TABLE alarms ADD COLUMN $definition")
            } catch (e: Exception) {
                if (e.message?.contains("duplicate column name", ignoreCase = true) != true) {
                    throw e
                }
            }
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TABLE alarms (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                firestoreId TEXT,
                alarmTime TEXT NOT NULL,
                alarmID TEXT NOT NULL UNIQUE,
                isEnabled INTEGER NOT NULL DEFAULT 1,
                isLocationEnabled INTEGER NOT NULL DEFAULT 0,
                locationConditionType INTEGER NOT NULL DEFAULT 2,
                isSharedAlarmEnabled INTEGER NOT NULL DEFAULT 0,
                isWeatherEnabled INTEGER NOT NULL DEFAULT 0,
                weatherConditionType INTEGER NOT NULL DEFAULT 2,
                activityConditionType INTEGER NOT NULL DEFAULT 2,
                location TEXT,
                activityInterval INTEGER,
                minutesSinceMidnight INTEGER NOT NULL,
                days TEXT NOT NULL,
                weatherTypes TEXT NOT NULL,
                isMathsEnabled INTEGER NOT NULL DEFAULT 0,
                mathsDifficulty INTEGER,
                numMathsQuestions INTEGER,
                isShakeEnabled INTEGER NOT NULL DEFAULT 0,
                shakeTimes INTEGER,
                isQrEnabled INTEGER NOT NULL DEFAULT 0,
                qrValue TEXT,
                isPedometerEnabled INTEGER NOT NULL DEFAULT 0,
                numberOfSteps INTEGER,
                intervalToAlarm INTEGER,
                isActivityEnabled INTEGER NOT NULL DEFAULT 0,
                sharedUserIds TEXT,
                ownerId TEXT NOT NULL,
                ownerName TEXT NOT NULL,
                lastEditedUserId TEXT,
                mutexLock INTEGER NOT NULL DEFAULT 0,
                mutexLockTimestamp INTEGER NOT NULL DEFAULT 0,
                mainAlarmTime TEXT,
                label TEXT,
                isOneTime INTEGER NOT NULL DEFAULT 0,
                snoozeDuration INTEGER,
                maxSnoozeCount INTEGER DEFAULT 3,
                gradient INTEGER,
                ringtoneName TEXT,
                note TEXT,
                deleteAfterGoesOff INTEGER NOT NULL DEFAULT 0,
                showMotivationalQuote INTEGER NOT NULL DEFAULT 0,
                volMin REAL,
                volMax REAL,
                activityMonitor INTEGER,
                alarmDate TEXT NOT NULL,
                profile TEXT NOT NULL,
                isGuardian INTEGER,
                guardianTimer INTEGER,
                guardian TEXT,
                isCall INTEGER,
                ringOn INTEGER,
                isSunriseEnabled INTEGER NOT NULL DEFAULT 0,
                sunriseDuration INTEGER NOT NULL DEFAULT 30,
                sunriseIntensity REAL NOT NULL DEFAULT 1.0,
                sunriseColorScheme INTEGER NOT NULL DEFAULT 0,
                smartControlCombinationType INTEGER NOT NULL DEFAULT 0,
                timezoneId TEXT NOT NULL DEFAULT '',
                isTimezoneEnabled INTEGER NOT NULL DEFAULT 0,
                targetTimezoneOffset INTEGER NOT NULL DEFAULT 0,
                targetAlarmTime TEXT,
                targetAlarmDate TEXT
            )
        """)
        
        db.execSQL("""
            CREATE TABLE ringtones (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                ringtoneName TEXT NOT NULL,
                ringtonePath TEXT NOT NULL,
                currentCounterOfUsage INTEGER NOT NULL DEFAULT 0
            )
        """)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        upgradeAlarmsTable(db, oldVersion, newVersion)
    }
}