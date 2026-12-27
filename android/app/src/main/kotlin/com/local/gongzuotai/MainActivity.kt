package com.local.gongzuotai

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/**
 * 本地能力桥接：通知权限、WorkManager 提醒调度、生物识别、SAF 备份文件读写。
 * 全部在设备本地完成，不涉及任何网络请求。
 */
class MainActivity : FlutterFragmentActivity() {

    private val channelName = "com.local.gongzuotai/native"
    private var channel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportBytes: ByteArray? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private var biometricResult: MethodChannel.Result? = null
    private var multicastLock: android.net.wifi.WifiManager.MulticastLock? = null

    private val createDocumentLauncher =
        registerForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri: Uri? ->
            val result = pendingExportResult
            val bytes = pendingExportBytes
            pendingExportResult = null
            pendingExportBytes = null
            if (result == null) return@registerForActivityResult
            if (uri == null || bytes == null) {
                result.success(false)
                return@registerForActivityResult
            }
            try {
                contentResolver.openOutputStream(uri, "wt")?.use { it.write(bytes) }
                result.success(true)
            } catch (e: Exception) {
                result.success(false)
            }
        }

    private val openDocumentLauncher =
        registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
            val result = pendingImportResult
            pendingImportResult = null
            if (result == null) return@registerForActivityResult
            if (uri == null) {
                result.success(null)
                return@registerForActivityResult
            }
            try {
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val buffer = java.io.ByteArrayOutputStream()
                    val chunk = ByteArray(64 * 1024)
                    var total = 0
                    while (true) {
                        val read = input.read(chunk)
                        if (read <= 0) break
                        total += read
                        if (total > 32 * 1024 * 1024) throw IllegalStateException("file too large")
                        buffer.write(chunk, 0, read)
                    }
                    buffer.toByteArray()
                }
                result.success(bytes)
            } catch (e: Exception) {
                result.error("read_failed", e.message, null)
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel?.setMethodCallHandler { call, result -> handleCall(call, result) }
        ReminderNotifications.ensureChannel(this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 主动对齐系统最高可用刷新率：Flutter 默认可能锁 60Hz，
        // 这里把 Activity 的 frame rate 声明为设备支持的最大值，
        // 让 PlatformDispatcher 自动跟进并消除高刷设备上的"不跟手"感。
        requestHighestRefreshRate()
        // ensureChannel 在 configureFlutterEngine 里（MethodChannel 设置好之后）
        // 也会再跑一次，这里先跑一次保证首次通知不会因 channel 未创建被丢弃。
        ReminderNotifications.ensureChannel(this)
    }

    override fun onResume() {
        super.onResume()
        // 部分 ROM 在分屏、锁屏或后台切换后会重置窗口刷新率，回到前台再声明一次。
        requestHighestRefreshRate()
    }

    /**
     * 主动对齐系统最高可用刷新率。
     *
     * 只设 preferredRefreshRate 对不少 ROM 只是"弱提示"，窗口仍可能被固定在 60Hz；
     * 所以额外用 preferredDisplayModeId 直接指定「同分辨率下刷新率最高」的显示模式
     * （不强制改分辨率，避免切模式时闪屏）。窗口声明为高刷后，
     * Flutter 的 vsync 会跟随显示刷新率，全局动画自然跑满 120Hz。
     */
    @Suppress("DEPRECATION")
    private fun requestHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        runCatching {
            val dp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                window.windowManager.defaultDisplay
            }
            val current = dp?.mode ?: return
            val modes = dp.supportedModes ?: return
            val sameResolutionBest = modes
                .filter {
                    it.physicalWidth == current.physicalWidth &&
                        it.physicalHeight == current.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
            val highest = sameResolutionBest ?: modes.maxByOrNull { it.refreshRate } ?: return
            if (highest.refreshRate <= 0f) return

            window.attributes = window.attributes.apply {
                preferredRefreshRate = highest.refreshRate
                // 只有存在同分辨率的更高刷新模式时才切 mode，避免分辨率跳变。
                if (sameResolutionBest != null) {
                    preferredDisplayModeId = sameResolutionBest.modeId
                }
            }
        }
    }

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "notificationPermission" -> result.success(hasNotificationPermission())
            "requestNotificationPermission" -> requestNotificationPermission(result)
            "batteryWhitelist" -> result.success(isBatteryWhitelisted())
            "openBatteryOptimizationSettings" -> openBatteryOptimizationSettings(result)
            "reminders.schedule" -> {
                val id = (call.argument<Int>("id")) ?: return result.success(false)
                val delayMs = (call.argument<Number>("delayMs"))?.toLong() ?: return result.success(false)
                val taskId = (call.argument<Int>("taskId")) ?: -1
                val title = call.argument<String>("title") ?: "任务提醒"
                val body = call.argument<String>("body") ?: ""
                val ok = ReminderScheduler.schedule(this, id, delayMs, taskId, title, body)
                result.success(ok)
            }
            "reminders.cancel" -> {
                val id = (call.argument<Int>("id")) ?: return result.success(false)
                ReminderScheduler.cancel(this, id)
                result.success(true)
            }
            "reminders.cancelAll" -> {
                ReminderScheduler.cancelAll(this)
                result.success(true)
            }
            "habitReminders.sync" -> {
                // 习惯提醒是全量重登记：Dart 侧每次增删改习惯都把最新清单推下来。
                val habits = (call.argument<Any>("habits") as? List<*>)
                    ?.filterIsInstance<Map<*, *>>() ?: emptyList()
                HabitReminderScheduler.syncAll(this, habits)
                result.success(true)
            }
            "digest.setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                DailyDigestScheduler.setEnabled(this, enabled)
                result.success(true)
            }
            "eveningReview.setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                EveningReviewScheduler.setEnabled(this, enabled)
                result.success(true)
            }
            "launch.taskId" -> {
                val taskId = intent?.getIntExtra(ReminderScheduler.EXTRA_TASK_ID, -1) ?: -1
                intent?.removeExtra(ReminderScheduler.EXTRA_TASK_ID)
                result.success(taskId)
            }
            "launch.shortcut" -> {
                val key = intent?.getStringExtra(EXTRA_SHORTCUT) ?: ""
                intent?.removeExtra(EXTRA_SHORTCUT)
                result.success(key)
            }
            "timer.schedule" -> {
                val taskId = (call.argument<Int>("taskId")) ?: return result.success(false)
                val delayMs = (call.argument<Number>("delayMs"))?.toLong() ?: return result.success(false)
                val title = call.argument<String>("title") ?: "任务"
                val ok = ReminderScheduler.schedule(
                    this,
                    TIMER_NOTIFICATION_BASE + taskId,
                    delayMs,
                    taskId,
                    "⏰ 倒计时结束",
                    "「$title」的倒计时已结束"
                )
                result.success(ok)
            }
            "timer.cancel" -> {
                val taskId = (call.argument<Int>("taskId")) ?: return result.success(false)
                ReminderScheduler.cancel(this, TIMER_NOTIFICATION_BASE + taskId)
                result.success(true)
            }
            "timer.foreground.start" -> {
                val title = call.argument<String>("title") ?: return result.success(false)
                val timerType = call.argument<String>("timerType") ?: "task"
                val entityId = call.argument<Int>("entityId") ?: 0
                val direction = call.argument<String>("direction") ?: "up"
                val durationSec = call.argument<Int>("durationSec") ?: 0
                ForegroundTimerService.start(this, title, timerType, entityId, direction, durationSec)
                result.success(true)
            }
            "timer.foreground.stop" -> {
                ForegroundTimerService.stop(this)
                result.success(true)
            }
            "widgets.refresh" -> {
                WidgetRefresher.refresh(this)
                result.success(true)
            }
            "security.biometricAvailable" -> result.success(biometricAvailable())
            "security.authenticate" -> authenticate(
                call.argument<String>("title") ?: "解锁目标工作台",
                call.argument<String>("subtitle") ?: "验证指纹或面容以继续",
                result
            )
            "files.export" -> {
                val fileName = call.argument<String>("fileName") ?: "backup.gzb"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.success(false)
                } else {
                    pendingExportResult = result
                    pendingExportBytes = bytes
                    try {
                        createDocumentLauncher.launch(fileName)
                    } catch (e: Exception) {
                        pendingExportResult = null
                        pendingExportBytes = null
                        result.success(false)
                    }
                }
            }
            "files.import" -> {
                pendingImportResult = result
                try {
                    openDocumentLauncher.launch(arrayOf("*/*"))
                } catch (e: Exception) {
                    pendingImportResult = null
                    result.success(null)
                }
            }
            // 局域网同步：UDP 组播发现需要 MulticastLock 才能收包。
            "wifi.multicast.acquire" -> result.success(acquireMulticastLock())
            "wifi.multicast.release" -> {
                releaseMulticastLock()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this, Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (hasNotificationPermission()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATION)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_NOTIFICATION) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    /**
     * 局域网同步用的组播锁：Wi-Fi 下接收 UDP 组播/广播必须有 MulticastLock，
     * 否则国产 ROM（小米/华为/OPPO/vivo 等）默认丢弃组播包，扫描发现会失败。
     * 持有期间持续收包；扫描结束 / 停止应答时释放。
     */
    private fun acquireMulticastLock(): Boolean {
        return runCatching {
            val wifi = applicationContext.getSystemService(android.content.Context.WIFI_SERVICE)
                as android.net.wifi.WifiManager
            val lock = multicastLock ?: wifi.createMulticastLock("gongzuotai_sync").apply {
                setReferenceCounted(false)
            }
            if (!lock.isHeld) lock.acquire()
            multicastLock = lock
            true
        }.getOrDefault(false)
    }

    private fun releaseMulticastLock() {
        runCatching {
            multicastLock?.let {
                if (it.isHeld) it.release()
            }
            multicastLock = null
        }
    }

    private fun biometricAvailable(): Boolean {        val manager = BiometricManager.from(this)
        return manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_WEAK) ==
            BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun authenticate(title: String, subtitle: String, result: MethodChannel.Result) {
        if (biometricResult != null) {
            result.success(false)
            return
        }
        biometricResult = result
        val executor: Executor = ContextCompat.getMainExecutor(this)
        val prompt = BiometricPrompt(this, executor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                biometricResult?.success(true)
                biometricResult = null
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                biometricResult?.success(false)
                biometricResult = null
            }

            override fun onAuthenticationFailed() {
                // 单次失败不结束，等待用户重试。
            }
        })
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK)
            .setNegativeButtonText("使用密码")
            .setConfirmationRequired(false)
            .build()
        try {
            prompt.authenticate(info)
        } catch (e: Exception) {
            biometricResult = null
            result.success(false)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val taskId = intent.getIntExtra(ReminderScheduler.EXTRA_TASK_ID, -1)
        if (taskId > 0) {
            intent.removeExtra(ReminderScheduler.EXTRA_TASK_ID)
            channel?.invokeMethod("onTaskOpen", taskId)
        }
        val shortcut = intent.getStringExtra(EXTRA_SHORTCUT)
        if (!shortcut.isNullOrEmpty()) {
            intent.removeExtra(EXTRA_SHORTCUT)
            channel?.invokeMethod("onShortcut", shortcut)
        }
    }

    /**
     * 电池优化白名单：检测系统是否已把本应用列为"允许后台活动"。
     * 不申请 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS 权限，
     * 只在用户确认时跳转系统设置页手动添加（失败静默降级）。
     */
    @Suppress("DEPRECATION")
    private fun isBatteryWhitelisted(): Boolean {
        return runCatching {
            val pm = getSystemService(Activity.POWER_SERVICE) as android.os.PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        }.getOrDefault(true) // 检测失败时乐观返回，避免误报
    }

    private fun openBatteryOptimizationSettings(result: MethodChannel.Result) {
        runCatching {
            val intent = Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            startActivity(intent)
            result.success(true)
        }.getOrElse {
            result.success(false)
        }
    }

    companion object {
        private const val REQ_NOTIFICATION = 43
        // 倒计时通知用负偏移的 id 空间，避免和任务提醒（reminders 表自增 id）撞车。
        private const val TIMER_NOTIFICATION_BASE = 900000
        const val EXTRA_SHORTCUT = "gzt_shortcut"
    }
}
