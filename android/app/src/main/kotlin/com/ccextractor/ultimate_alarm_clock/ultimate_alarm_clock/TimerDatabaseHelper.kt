package com.ccextractor.ultimate_alarm_clock
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

internal const val CREATE_TIMERS_TABLE_SQL = """
    CREATE TABLE IF NOT EXISTS timers (
        id integer primary key autoincrement,
        startedOn text not null,
        timerValue integer not null,
        timeElapsed integer not null,
        ringtoneName text not null,
        timerName text not null,
        isPaused integer not null
    )
"""

class TimerDatabaseHelper(context: Context) : SQLiteOpenHelper(context, DATABASE_NAME, null, DATABASE_VERSION) {

    companion object {
        private const val DATABASE_VERSION = 1
        private const val DATABASE_NAME = "timer.db"
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(CREATE_TIMERS_TABLE_SQL)
    }

    override fun onOpen(db: SQLiteDatabase) {
        super.onOpen(db)
        if (!db.isReadOnly) {
            db.execSQL(CREATE_TIMERS_TABLE_SQL)
        }
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
    }
}