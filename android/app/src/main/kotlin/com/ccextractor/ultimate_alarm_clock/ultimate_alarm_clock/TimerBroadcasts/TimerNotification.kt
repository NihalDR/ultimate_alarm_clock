package com.ccextractor.ultimate_alarm_clock
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteException
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat

class TimerNotification : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val appContext = context.applicationContext ?: context
        val notificationManager =
            appContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (intent.action == "com.ccextractor.ultimate_alarm_clock.STOP_TIMERNOTIF") {
            CommonTimerManager.stopCurrentTimer()
            notificationManager.cancel(1)
            return
        }

        if (intent.action != "com.ccextractor.ultimate_alarm_clock.START_TIMERNOTIF" &&
            intent.action != Intent.ACTION_BOOT_COMPLETED
        ) {
            return
        }

        val timerdbhelper = TimerDatabaseHelper(appContext)
        val time = try {
            timerdbhelper.readableDatabase.use { timerdb ->
                getLatestTimer(timerdb)
            }
        } catch (e: SQLiteException) {
            Log.w("TimerNotification", "Failed to open timers database: ${e.message}")
            null
        } finally {
            timerdbhelper.close()
        }

        if (time != null && time.second > 0L) {
            val timerTitle = time.third.ifBlank { "Timer" }
            val commonTimer = CommonTimerManager.getCommonTimer(object : TimerListener {
                override fun onTick(millisUntilFinished: Long) {
                    showTimerNotification(millisUntilFinished, timerTitle, appContext)
                }

                override fun onFinish() {
                    notificationManager.cancel(1)
                }
            })
            createNotificationChannel(appContext)
            commonTimer.startTimer(time.second)
        } else {
            CommonTimerManager.stopCurrentTimer()
            notificationManager.cancel(1)
        }
    }

    private fun createNotificationChannel(context: Context) {

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                TimerService.TIMER_CHANNEL_ID,
                "Timer Channel",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            val notificationManager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            notificationManager.createNotificationChannel(channel)
        }
    }


    private fun showTimerNotification(milliseconds: Long, timerName: String, context: Context) {
        val notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val deleteIntent = Intent(context, TimerNotification::class.java)
        deleteIntent.action = "com.ccextractor.ultimate_alarm_clock.STOP_TIMERNOTIF"
        val deletePendingIntent = PendingIntent.getBroadcast(
            context, 5, deleteIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, TimerService.TIMER_CHANNEL_ID)
            .setSmallIcon(R.mipmap.launcher_icon)
            .setContentTitle(timerName.ifBlank { "Timer" })
            .setContentText(formatTimerDuration(milliseconds))
            .setOnlyAlertOnce(true)
            .setDeleteIntent(deletePendingIntent)
            .build()
        notificationManager.notify(1, notification)
    }
}