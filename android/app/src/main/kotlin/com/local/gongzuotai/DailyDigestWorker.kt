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

/** 早间摘要执行体：读库拼一句今日计划，点击直达今日视图。 */
class DailyDigestWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        // 先续排明天 08:00，保证摘要每天都有，不会因为某次失败断掉。
        DailyDigestScheduler.schedule(applicationContext)

        ReminderNotifications.ensureChannel(applicationContext)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                applicationContext, android.Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return Result.success()
        }

        val digest = WidgetDb.digest(applicationContext)
        // 三条都是 0 时没有可提醒的内容，静默跳过，避免每天一条空通知。
        if (digest.tasksToday <= 0 && digest.habitsPending <= 0 && digest.overdue <= 0) {
            return Result.success()
        }

        val body = StringBuilder()
            .append("今日 ")
            .append(digest.tasksToday)
            .append(" 个任务 · ")
            .append(digest.habitsPending)
            .append(" 个习惯待打卡")
            .apply {
                if (digest.overdue > 0) {
                    append("，逾期 ")
                    append(digest.overdue)
                    append(" 条")
                }
            }
            .toString()

        // 深链进 Today 视图：复用静态快捷方式的动作通道。
        val openIntent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_SHORTCUT, "today")
        }
        val pendingIntent = PendingIntent.getActivity(
            applicationContext,
            DailyDigestScheduler.NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(
            applicationContext, ReminderNotifications.CHANNEL_DIGEST_ID
        )
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("今天要做的事")
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        return try {
            NotificationManagerCompat.from(applicationContext)
                .notify(DailyDigestScheduler.NOTIFICATION_ID, notification)
            Result.success()
        } catch (e: SecurityException) {
            Result.success()
        }
    }
}
