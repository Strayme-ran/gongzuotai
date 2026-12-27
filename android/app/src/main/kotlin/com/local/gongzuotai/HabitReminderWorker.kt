package com.local.gongzuotai

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Worker
import androidx.work.WorkerParameters

/**
 * 习惯到点提醒的执行体：读库拿今日进度 → 弹通知（可直接打卡）→ 续排明天。
 *
 * 今日已完成的习惯不再打扰；数据库被删 / 恢复备份后习惯不存在时静默退出。
 */
class HabitReminderWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        val habitId = inputData.getInt("habit_id", -1)
        val index = inputData.getInt("index", 0)
        val title = inputData.getString("title") ?: "习惯提醒"
        val hour = inputData.getInt("hour", 8)
        val minute = inputData.getInt("minute", 0)
        if (habitId <= 0) return Result.success()

        // 先续订明天的同一时刻：无论下面是否成功弹通知，明天的提醒都不能丢。
        HabitReminderScheduler.schedule(
            applicationContext, habitId, index, title, hour, minute
        )

        ReminderNotifications.ensureChannel(applicationContext)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                applicationContext, android.Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return Result.success()
        }

        val progress = WidgetDb.habitProgress(applicationContext, habitId)
            ?: return Result.success()
        if (progress.done) return Result.success()

        val notificationId = HabitReminderScheduler.notificationId(habitId, index)
        val body = StringBuilder("今日 ")
            .append(progress.valueText())
            .append('/')
            .append(progress.targetText())
            .apply {
                if (!progress.unit.isNullOrEmpty()) append(' ').append(progress.unit)
            }
            .toString()

        // 点通知正文进 App 的习惯页（复用静态快捷方式的跳转通道）。
        val openIntent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_SHORTCUT, "habits")
        }
        val openPending = PendingIntent.getActivity(
            applicationContext,
            notificationId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val doneIntent = Intent(
            applicationContext, NotificationActionReceiver::class.java
        ).apply {
            action = NotificationActionReceiver.ACTION_HABIT_DONE
            putExtra(NotificationActionReceiver.EXTRA_HABIT_ID, habitId)
            putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, notificationId)
        }
        val donePending = PendingIntent.getBroadcast(
            applicationContext,
            notificationId * 10 + 1,
            doneIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(
            applicationContext, ReminderNotifications.CHANNEL_HABIT_ID
        )
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(openPending)
            .addAction(0, "已完成", donePending)
            .build()

        return try {
            NotificationManagerCompat.from(applicationContext)
                .notify(notificationId, notification)
            Result.success()
        } catch (e: SecurityException) {
            Result.success()
        }
    }
}
