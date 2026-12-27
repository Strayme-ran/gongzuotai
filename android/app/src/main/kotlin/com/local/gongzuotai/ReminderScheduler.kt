package com.local.gongzuotai

import android.content.Context
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import java.util.concurrent.TimeUnit

/**
 * 使用 WorkManager 调度一次性提醒任务。
 * WorkManager 会把任务持久化到本地数据库，设备重启后仍会自动恢复调度。
 */
object ReminderScheduler {
    const val EXTRA_TASK_ID = "gzt_task_id"
    private const val WORK_TAG = "gzt_reminder"
    /** 倒计时提醒的 id 段（与 MainActivity 的 TIMER_NOTIFICATION_BASE 对齐）。 */
    private const val TIMER_ID_BASE = 900000

    private fun workName(id: Int) = "gzt_reminder_$id"

    fun schedule(
        context: Context,
        id: Int,
        delayMs: Long,
        taskId: Int,
        title: String,
        body: String
    ): Boolean {
        return try {
            val delay = if (delayMs > 0) delayMs else 0L
            val request = OneTimeWorkRequestBuilder<ReminderWorker>()
                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                .setInputData(
                    workDataOf(
                        "notification_id" to id,
                        "task_id" to taskId,
                        "title" to title,
                        "body" to body
                    )
                )
                .addTag(WORK_TAG)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniqueWork(workName(id), ExistingWorkPolicy.REPLACE, request)
            true
        } catch (e: Exception) {
            false
        }
    }

    fun cancel(context: Context, id: Int) {
        try {
            WorkManager.getInstance(context).cancelUniqueWork(workName(id))
        } catch (_: Exception) {
        }
    }

    fun cancelAll(context: Context) {
        try {
            WorkManager.getInstance(context).cancelAllWorkByTag(WORK_TAG)
        } catch (_: Exception) {
        }
    }
}
