package com.ccextractor.ultimate_alarm_clock

import android.os.CountDownTimer

object CommonTimerManager {
    private var commonTimer: CommonTimer? = null

    @Synchronized
    fun getCommonTimer(listener: TimerListener): CommonTimer {
        val existing = commonTimer
        if (existing != null) {
            existing.updateListener(listener)
            return existing
        }
        return CommonTimer(listener).also { commonTimer = it }
    }

    @Synchronized
    fun stopCurrentTimer() {
        commonTimer?.stopTimer()
    }
}

class CommonTimer(private var listener: TimerListener) {
    private var timer: CountDownTimer? = null

    @Synchronized
    fun updateListener(listener: TimerListener) {
        this.listener = listener
    }

    @Synchronized
    fun startTimer(durationMillis: Long) {
        timer?.cancel() // Cancel any existing timer
        timer = null
        if (durationMillis <= 0L) {
            listener.onFinish()
            return
        }
        val activeListener = listener
        timer = object : CountDownTimer(durationMillis, 1000) {
            override fun onTick(millisUntilFinished: Long) {
                val isCurrent = synchronized(this@CommonTimer) { timer === this }
                if (isCurrent) {
                    activeListener.onTick(millisUntilFinished)
                }
            }

            override fun onFinish() {
                val shouldNotify = synchronized(this@CommonTimer) {
                    if (timer === this) {
                        timer = null
                        true
                    } else {
                        false
                    }
                }
                if (shouldNotify) {
                    activeListener.onFinish()
                }
            }
        }.start()
    }

    @Synchronized
    fun stopTimer() {
        timer?.cancel()
        timer = null
    }
}

interface TimerListener {
    fun onTick(millisUntilFinished: Long)
    fun onFinish()
}
