package com.local.gongzuotai

import android.content.Context
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/**
 * 晚间回顾：每天 23:00 提醒今日完成与未完成情况。
 * 与早间摘要同一套 WorkManager 机制：一次性 Work 触发后由 Worker 续排明天。
 */
object EveningReviewScheduler {
    private const val WORK_NAME = "gzt_evening_review"
    private const val HOUR = 23
    private const val MINUTE = 0
    const val NOTIFICATION_ID = 700001

    fun schedule(context: Context): Boolean {
        return try {
            val delay = (HabitReminderScheduler.nextTriggerMillis(HOUR, MINUTE) -
                System.currentTimeMillis()).coerceAtLeast(0L)
            val request = OneTimeWorkRequestBuilder<EveningReviewWorker>()
                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                .addTag(WORK_NAME)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.REPLACE, request)
            true
        } catch (e: Exception) {
            false
        }
    }

    fun cancel(context: Context) {
        try {
            WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        } catch (_: Exception) {
        }
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        if (enabled) schedule(context) else cancel(context)
    }
}
