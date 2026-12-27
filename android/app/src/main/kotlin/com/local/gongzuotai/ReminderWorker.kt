package com.local.gongzuotai

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters

/**
 * 后台提醒执行体：显示本地通知，点击进入对应任务。
 * 通知内容与精确闹钟链路共用 [ReminderNotifications.post]，保持口径一致。
 */
class ReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {

    override fun doWork(): Result {
        ReminderNotifications.post(
            applicationContext,
            inputData.getInt("notification_id", 0),
            inputData.getInt("task_id", -1),
            inputData.getString("title") ?: "任务提醒",
            inputData.getString("body") ?: ""
        )
        return Result.success()
    }
}
