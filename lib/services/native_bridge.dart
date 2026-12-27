import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 与 Android 原生层通信的桥接：
/// - WorkManager 提醒调度
/// - 生物识别
/// - 通知权限
/// - SAF 备份文件导出/导入
///
/// 所有能力均在本地完成，不含任何网络调用。
class NativeBridge {
  NativeBridge._();

  static final NativeBridge instance = NativeBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.local.gongzuotai/native',
  );

  bool _handlerBound = false;
  void Function(int taskId)? onTaskOpen;

  /// 静态快捷方式（长按桌面图标）要求打开的功能：new_task / habits / review。
  void Function(String shortcut)? onShortcut;

  bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void bindTaskOpenHandler(void Function(int taskId) handler) {
    onTaskOpen = handler;
    if (_handlerBound) return;
    _handlerBound = true;
    _channel.setMethodCallHandler((call) async {
      final value = call.arguments;
      switch (call.method) {
        case 'onTaskOpen':
          if (value is num) onTaskOpen?.call(value.toInt());
        case 'onShortcut':
          if (value is String && value.isNotEmpty) onShortcut?.call(value);
      }
    });
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    if (!isAndroid) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _invokeVoid(String method, [Map<String, Object?>? args]) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException {
      // 忽略原生端异常，UI 层会给出提示。
    } on MissingPluginException {
      // 非 Android 环境（测试/预览）直接跳过。
    }
  }

  Future<bool> notificationPermission() async =>
      await _invoke<bool>('notificationPermission') ?? false;

  Future<bool> requestNotificationPermission() async =>
      await _invoke<bool>('requestNotificationPermission') ?? false;

  /// 电池优化白名单：检测系统是否已把本应用列为「允许后台活动」。
  /// 国产 ROM（小米/华为/OPPO/vivo）默认禁止后台活动，
  /// 不进白名单会导致 WorkManager 提醒不触发、桌面小组件不刷新。
  Future<bool> batteryWhitelist() async =>
      await _invoke<bool>('batteryWhitelist') ?? true;

  /// 跳转系统电池优化设置页（所有 ROM 都能打开），
  /// 不弹系统权限对话框、不写 REQUEST_IGNORE_BATTERY_OPTIMIZATIONS 权限声明。
  Future<bool> openBatteryOptimizationSettings() async =>
      await _invoke<bool>('openBatteryOptimizationSettings') ?? false;

  Future<bool> scheduleReminder({
    required int id,
    required Duration delay,
    required int taskId,
    required String title,
    required String body,
  }) async {
    final result = await _invoke<bool>('reminders.schedule', {
      'id': id,
      'delayMs': delay.inMilliseconds,
      'taskId': taskId,
      'title': title,
      'body': body,
    });
    return result ?? false;
  }

  Future<void> cancelReminder(int id) =>
      _invokeVoid('reminders.cancel', {'id': id});

  Future<void> cancelAllReminders() => _invokeVoid('reminders.cancelAll');

  Future<int> takeLaunchTaskId() async {
    final id = await _invoke<int>('launch.taskId');
    return id ?? -1;
  }

  /// 冷启动时由静态快捷方式带入的动作，没有则为 null。
  Future<String?> takeLaunchShortcut() => _invoke<String>('launch.shortcut');

  /// 反向倒计时结束提醒：到点由 WorkManager 弹出本地通知。
  Future<bool> scheduleTimerNotification({
    required int taskId,
    required Duration delay,
    required String title,
  }) async {
    final result = await _invoke<bool>('timer.schedule', {
      'taskId': taskId,
      'delayMs': delay.inMilliseconds,
      'title': title,
    });
    return result ?? false;
  }

  Future<void> cancelTimerNotification(int taskId) =>
      _invokeVoid('timer.cancel', {'taskId': taskId});

  /// 启动 Android 前台计时服务：状态栏常驻显示「标题 · MM:SS」，
  /// App 退后台时继续运行。iOS / 无原生实现时静默跳过。
  Future<void> startForegroundTimer({
    required String title,
    required String timerType, // 'task' or 'habit'
    required int entityId,
    String direction = 'forward', // 'forward' 正向累计, 'reverse' 反向倒计时
    int durationSec = 0, // 反向倒计时目标秒数（正向时忽略）
  }) async {
    await _invokeVoid('timer.foreground.start', {
      'title': title,
      'timerType': timerType,
      'entityId': entityId,
      'direction': direction,
      'durationSec': durationSec,
    });
  }

  Future<void> stopForegroundTimer() =>
      _invokeVoid('timer.foreground.stop');

  /// 数据变化后让桌面小组件刷新（纯本地广播，无网络）。
  Future<void> refreshWidgets() => _invokeVoid('widgets.refresh');

  /// 习惯到点提醒全量重登记：每个习惯的每个提醒时间登记一条 Work。
  /// 传空列表等于清空全部习惯提醒。
  Future<void> syncHabitReminders(List<Map<String, Object?>> habits) =>
      _invokeVoid('habitReminders.sync', {'habits': habits});

  /// 每日 08:00 今日摘要开关（本地 WorkManager，不联网）。
  Future<void> setMorningDigest(bool enabled) =>
      _invokeVoid('digest.setEnabled', {'enabled': enabled});

  Future<void> setEveningReview(bool enabled) =>
      _invokeVoid('eveningReview.setEnabled', {'enabled': enabled});

  Future<bool> biometricAvailable() async =>
      await _invoke<bool>('security.biometricAvailable') ?? false;

  Future<bool> authenticateBiometric({
    String title = '解锁目标工作台',
    String subtitle = '验证指纹或面容以继续',
  }) async {
    final result = await _invoke<bool>('security.authenticate', {
      'title': title,
      'subtitle': subtitle,
    });
    return result ?? false;
  }

  Future<bool> exportFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final result = await _invoke<bool>('files.export', {
      'fileName': fileName,
      'bytes': bytes,
    });
    return result ?? false;
  }

  Future<Uint8List?> importFile() => _invoke<Uint8List>('files.import');

  /// 局域网同步：持有 Wifi MulticastLock，使 UDP 组播/广播发现能收到对端应答。
  /// 国产 ROM 默认丢弃未持锁应用的组播包，扫描前后各调用一次。
  Future<bool> acquireWifiMulticastLock() async =>
      await _invoke<bool>('wifi.multicast.acquire') ?? false;

  Future<void> releaseWifiMulticastLock() =>
      _invokeVoid('wifi.multicast.release');

  /// 复制文本到系统剪贴板。
  Future<void> copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }
}
