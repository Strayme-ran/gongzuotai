package com.local.gongzuotai

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat

/**
 * 专注计时前台服务：在状态栏常驻显示「任务/习惯名 · MM:SS」，
 * App 退后台时继续运行，计时不中断。
 *
 * - 启动模式 START_STICKY：系统回收后自动重建
 * - IMORTANCE_LOW：不弹横幅、不响铃，只在状态栏静默显示
 * - 每秒更新通知文本，零额外权限（仅 POST_NOTIFICATIONS + FOREGROUND_SERVICE）
 */
class ForegroundTimerService : Service() {

    private var title: String = ""
    private var entityId: Int = 0
    private var timerType: String = "task"
    private var direction: String = "forward"     // 'forward' 正向累计, 'reverse' 反向倒计时
    private var durationSec: Int = 0                // 反向倒计时目标总秒数
    private var startAtMs: Long = 0L                // 本次计时开始的系统时钟
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var notificationManager: NotificationManager

    private val updateRunnable = object : Runnable {
        override fun run() {
            val elapsedMs = System.currentTimeMillis() - startAtMs
            val seconds = when (direction) {
                "reverse" -> {
                    val remaining = durationSec - elapsedMs / 1000
                    if (remaining <= 0) {
                        // 倒计时结束，停止服务
                        stopSelf()
                        return
                    }
                    remaining.toInt()
                }
                else -> (elapsedMs / 1000).toInt()
            }
            updateNotification(formatTime(seconds))
            handler.postDelayed(this, 1000L)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent != null) {
            title = intent.getStringExtra(EXTRA_TITLE) ?: "专注计时"
            timerType = intent.getStringExtra(EXTRA_TIMER_TYPE) ?: "task"
            entityId = intent.getIntExtra(EXTRA_ENTITY_ID, 0)
            direction = intent.getStringExtra(EXTRA_DIRECTION) ?: "forward"
            durationSec = intent.getIntExtra(EXTRA_DURATION_SEC, 0)
            startAtMs = System.currentTimeMillis()
        }
        ensureChannel()
        startForeground(NOTIFICATION_ID, buildNotification("00:00"))
        handler.removeCallbacksAndMessages(null)
        handler.post(updateRunnable)
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    /**
     * 更新状态栏通知文本：「标题 · MM:SS」
     */
    private fun updateNotification(timeText: String) {
        val notification = buildNotification(timeText)
        notificationManager.notify(NOTIFICATION_ID, notification)
    }

    private fun buildNotification(timeText: String): Notification {
        // 点击通知回到 App
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val contentPi = PendingIntent.getActivity(
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val label = when (timerType) {
            "habit" -> "习惯计时"
            else -> "任务计时"
        }
        val text = "$title · $timeText"

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(label)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .setContentIntent(contentPi)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setSilent(true)
            .build()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val existing = notificationManager.getNotificationChannel(CHANNEL_ID)
        if (existing != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "专注计时",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "任务/习惯计时期间在状态栏显示进度"
            setShowBadge(false)
        }
        notificationManager.createNotificationChannel(channel)
    }

    private fun formatTime(totalSec: Int): String {
        val mins = (totalSec / 60).toString().padStart(2, '0')
        val secs = (totalSec % 60).toString().padStart(2, '0')
        return "$mins:$secs"
    }

    companion object {
        private const val CHANNEL_ID = "gzt_fg_timer"
        private const val NOTIFICATION_ID = 800001

        private const val EXTRA_TITLE = "title"
        private const val EXTRA_TIMER_TYPE = "timerType"
        private const val EXTRA_ENTITY_ID = "entityId"
        private const val EXTRA_DIRECTION = "direction"
        private const val EXTRA_DURATION_SEC = "durationSec"

        fun start(
            context: Context,
            title: String,
            timerType: String,
            entityId: Int,
            direction: String = "forward",
            durationSec: Int = 0,
        ) {
            val intent = Intent(context, ForegroundTimerService::class.java).apply {
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TIMER_TYPE, timerType)
                putExtra(EXTRA_ENTITY_ID, entityId)
                putExtra(EXTRA_DIRECTION, direction)
                putExtra(EXTRA_DURATION_SEC, durationSec)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context, ForegroundTimerService::class.java)
            context.stopService(intent)
        }
    }
}
