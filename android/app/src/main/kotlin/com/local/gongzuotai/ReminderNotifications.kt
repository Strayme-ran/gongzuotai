package com.local.gongzuotai

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

object ReminderNotifications {
    const val CHANNEL_ID = "gzt_task_reminders"
    const val CHANNEL_HABIT_ID = "gzt_habit_reminders"
    const val CHANNEL_DIGEST_ID = "gzt_daily_digest"

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "任务提醒",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "任务截止前的本地提醒，完全离线，不会联网"
            enableVibration(true)
            enableLights(true)
        }
        manager.createNotificationChannel(channel)
        // 习惯提醒单独一个渠道：用户可以在系统设置里单独关掉习惯提醒，
        // 而不影响任务截止这种更重要的提醒。
        val habitChannel = NotificationChannel(
            CHANNEL_HABIT_ID,
            "习惯提醒",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "到点提醒今天要打的习惯卡，通知栏可直接打卡，完全离线"
            enableVibration(true)
            enableLights(true)
        }
        manager.createNotificationChannel(habitChannel)
        // 早间摘要用默认重要级：它是「看一眼今天」的信息，
        // 不该像截止提醒那样强制响铃打断用户。
        val digestChannel = NotificationChannel(
            CHANNEL_DIGEST_ID,
            "早间摘要",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "每天 08:00 推送今日任务与习惯摘要，完全离线"
        }
        manager.createNotificationChannel(digestChannel)
    }

    /**
     * 任务提醒通知的唯一定义处：WorkManager 与精确闹钟两条链路都走这里，
     * 避免同一类通知出现两套文案或两套按钮。
     */
    fun post(context: Context, notificationId: Int, taskId: Int, title: String, body: String) {
        ensureChannel(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context, Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val openIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(ReminderScheduler.EXTRA_TASK_ID, taskId)
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            if (taskId > 0) taskId else notificationId,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val doneIntent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = NotificationActionReceiver.ACTION_DONE
            putExtra(ReminderScheduler.EXTRA_TASK_ID, taskId)
            putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, notificationId)
        }
        val snoozeIntent = Intent(context, NotificationActionReceiver::class.java).apply {
            action = NotificationActionReceiver.ACTION_SNOOZE
            putExtra(ReminderScheduler.EXTRA_TASK_ID, taskId)
            putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, notificationId)
            putExtra("title", title)
            putExtra("body", body)
        }
        val doneAction = PendingIntent.getBroadcast(
            context,
            notificationId * 10 + 1,
            doneIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val snoozeAction = PendingIntent.getBroadcast(
            context,
            notificationId * 10 + 2,
            snoozeIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .addAction(0, "完成", doneAction)
            .addAction(0, "10 分钟后", snoozeAction)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(notificationId, notification)
        } catch (_: SecurityException) {
            // 权限刚被收回时静默失败，不重试。
        }
    }
}
