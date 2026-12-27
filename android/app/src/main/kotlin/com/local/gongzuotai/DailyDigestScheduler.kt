package com.local.gongzuotai

import android.content.Context
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/**
 * 早间今日摘要：每天 08:00 提醒今天的任务数 / 待打卡习惯数 / 逾期数。
 *
 * 与习惯提醒同一套机制：一次性 Work 触发后由 [DailyDigestWorker] 续排明天，
 * 不做周期 Work —— 周期 Work 的时间漂移会逐天累积，最后可能跑到下午才提醒。
 */
object DailyDigestScheduler {
    private const val WORK_NAME = "gzt_daily_digest"
    private const val HOUR = 8
    private const val MINUTE = 0
    const val NOTIFICATION_ID = 700000

    fun schedule(context: Context): Boolean {
        return try {
            val delay = (HabitReminderScheduler.nextTriggerMillis(HOUR, MINUTE) -
                System.currentTimeMillis()).coerceAtLeast(0L)
            val request = OneTimeWorkRequestBuilder<DailyDigestWorker>()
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
