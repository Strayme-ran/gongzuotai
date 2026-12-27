package com.local.gongzuotai

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationManagerCompat

/** 处理提醒通知上的快捷按钮：任务的「完成 / 10 分钟后」、习惯的「已完成」。 */
class NotificationActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val taskId = intent.getIntExtra(ReminderScheduler.EXTRA_TASK_ID, -1)
        val habitId = intent.getIntExtra(EXTRA_HABIT_ID, -1)
        val notificationId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, taskId)
        if (notificationId > 0) {
            NotificationManagerCompat.from(context).cancel(notificationId)
        }

        when (intent.action) {
            ACTION_DONE -> {
                if (taskId > 0 && WidgetDb.completeTask(context, taskId)) {
                    WidgetRefresher.refresh(context)
                }
            }

            ACTION_SNOOZE -> {
                if (notificationId > 0) {
                    ReminderScheduler.schedule(
                        context,
                        notificationId,
                        SNOOZE_MS,
                        taskId,
                        intent.getStringExtra("title") ?: "任务提醒",
                        intent.getStringExtra("body") ?: ""
                    )
                }
            }

            // 通知栏直接打卡：与 App 内打卡同一写库口径，顺手刷新小组件。
            ACTION_HABIT_DONE -> {
                if (habitId > 0 && WidgetDb.checkHabit(context, habitId)) {
                    WidgetRefresher.refresh(context)
                }
            }
        }
    }

    companion object {
        const val ACTION_DONE = "com.local.gongzuotai.ACTION_REMINDER_DONE"
        const val ACTION_SNOOZE = "com.local.gongzuotai.ACTION_REMINDER_SNOOZE"
        const val ACTION_HABIT_DONE = "com.local.gongzuotai.ACTION_HABIT_DONE"
        const val EXTRA_NOTIFICATION_ID = "notification_id"
        const val EXTRA_HABIT_ID = "habit_id"
        private const val SNOOZE_MS = 10 * 60 * 1000L
    }
}
