package com.local.gongzuotai

import android.content.Context
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.workDataOf
import java.util.Calendar
import java.util.concurrent.TimeUnit

/**
 * 习惯到点提醒：每个习惯的每个提醒时间各登记一条一次性 Work。
 *
 * WorkManager 没有「每天固定几点」的精确周期能力，所以采用链式重排：
 * 每次触发后由 [HabitReminderWorker] 立刻为明天同一时刻再排一条，
 * 这样即使某天错过触发，后续日期也不会整体丢失。
 * 通知 id 使用 800000 + habitId*10 + 序号，避开任务提醒（自增）与倒计时（900000+）。
 */
object HabitReminderScheduler {
    private const val WORK_TAG = "gzt_habit_reminder"
    private const val NOTIFICATION_BASE = 800000

    fun notificationId(habitId: Int, index: Int): Int =
        NOTIFICATION_BASE + habitId * 10 + index

    private fun workName(habitId: Int, index: Int) = "gzt_habit_${habitId}_$index"

    /** 下一次 HH:mm 的绝对毫秒；今天已过则该时刻落在明天。 */
    fun nextTriggerMillis(hour: Int, minute: Int): Long {
        val cal = Calendar.getInstance()
        cal.set(Calendar.HOUR_OF_DAY, hour)
        cal.set(Calendar.MINUTE, minute)
        cal.set(Calendar.SECOND, 0)
        cal.set(Calendar.MILLISECOND, 0)
        if (cal.timeInMillis <= System.currentTimeMillis()) {
            cal.add(Calendar.DAY_OF_YEAR, 1)
        }
        return cal.timeInMillis
    }

    fun schedule(
        context: Context,
        habitId: Int,
        index: Int,
        title: String,
        hour: Int,
        minute: Int
    ): Boolean {
        if (habitId <= 0) return false
        return try {
            val delay = (nextTriggerMillis(hour, minute) - System.currentTimeMillis())
                .coerceAtLeast(0L)
            val request = OneTimeWorkRequestBuilder<HabitReminderWorker>()
                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                .setInputData(
                    workDataOf(
                        "habit_id" to habitId,
                        "index" to index,
                        "title" to title,
                        "hour" to hour,
                        "minute" to minute
                    )
                )
                .addTag(WORK_TAG)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniqueWork(workName(habitId, index), ExistingWorkPolicy.REPLACE, request)
            true
        } catch (e: Exception) {
            false
        }
    }

    fun cancelAll(context: Context) {
        try {
            WorkManager.getInstance(context).cancelAllWorkByTag(WORK_TAG)
        } catch (_: Exception) {
        }
    }

    /**
     * 全量重登记：习惯新增 / 编辑 / 删除 / 恢复后统一调用。
     *
     * 先清空再按最新配置排，避免逐条 diff 时漏掉某条已取消的时间点，
     * 留下一个「幽灵提醒」。习惯数量本身很小，全量重排成本可以忽略。
     */
    fun syncAll(context: Context, habits: List<Map<*, *>>) {
        cancelAll(context)
        for (habit in habits) {
            val habitId = (habit["id"] as? Number)?.toInt() ?: continue
            val title = habit["title"] as? String ?: "习惯提醒"
            val times = habit["times"] as? List<*> ?: continue
            // 通知 id 用 *10 的位段，最多 10 个提醒时间足够覆盖日常使用。
            times.take(10).forEachIndexed { index, raw ->
                val parts = raw?.toString()?.split(":") ?: return@forEachIndexed
                if (parts.size != 2) return@forEachIndexed
                val hour = parts[0].toIntOrNull() ?: return@forEachIndexed
                val minute = parts[1].toIntOrNull() ?: return@forEachIndexed
                if (hour !in 0..23 || minute !in 0..59) return@forEachIndexed
                schedule(context, habitId, index, title, hour, minute)
            }
        }
    }
}
