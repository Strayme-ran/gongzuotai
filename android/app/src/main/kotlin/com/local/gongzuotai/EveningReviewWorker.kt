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

/** 晚间回顾执行体：统计今日完成/未完成/逾期，拼三档文案。 */
class EveningReviewWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        EveningReviewScheduler.schedule(applicationContext)

        ReminderNotifications.ensureChannel(applicationContext)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                applicationContext, android.Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return Result.success()
        }

        val digest = WidgetDb.digest(applicationContext)
        // 今天啥也没发生（没完成、没待办、没逾期、没待打卡），静默跳过。
        if (digest.todayDone == 0 && digest.tasksToday == 0 &&
            digest.habitsPending == 0 && digest.overdue == 0
        ) {
            return Result.success()
        }

        val totalToday = digest.todayDone + digest.tasksToday
        val body = when {
            digest.overdue > 0 && digest.todayDone == 0 ->
                "今日没有完成任何事，还有 ${digest.overdue} 件逾期，明天优先补上 🔴"
            digest.overdue > 0 ->
                "今日完成 ${digest.todayDone} 件，但还有 ${digest.overdue} 件逾期没补"
            digest.tasksToday == 0 && digest.habitsPending == 0 ->
                "今日任务清零，早点休息 🌙"
            digest.todayDone >= totalToday / 2 && totalToday > 0 ->
                "今日完成 ${digest.todayDone} / $totalToday，做得不错 👍"
            else ->
                "今日完成 ${digest.todayDone} 件，还有 ${digest.tasksToday} 件待办"
        }

        val openIntent = Intent(applicationContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(MainActivity.EXTRA_SHORTCUT, "today")
        }
        val pendingIntent = PendingIntent.getActivity(
            applicationContext,
            EveningReviewScheduler.NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(
            applicationContext, ReminderNotifications.CHANNEL_DIGEST_ID
        )
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("今日回顾")
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        return try {
            NotificationManagerCompat.from(applicationContext)
                .notify(EveningReviewScheduler.NOTIFICATION_ID, notification)
            Result.success()
        } catch (e: SecurityException) {
            Result.success()
        }
    }
}
