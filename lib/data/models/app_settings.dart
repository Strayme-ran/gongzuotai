import 'dart:convert';

class AppSettings {
  AppSettings({
    this.seeded = false,
    this.lockEnabled = false,
    this.biometricEnabled = false,
    this.morningDigest = true,
    this.eveningReview = true,
    this.dayPlanner = true,
    this.lastPlannerShownDate,
    this.pinSalt,
    this.pinHash,
    this.deviceId,
    this.deviceName,
    List<String>? dashboardOrder,
    List<String>? dashboardHidden,
    List<String>? reviewOrder,
    List<String>? reviewHidden,
  })  : dashboardOrder = dashboardOrder ?? const [],
        dashboardHidden = dashboardHidden ?? const [],
        reviewOrder = reviewOrder ?? const [],
        reviewHidden = reviewHidden ?? const [];

  bool seeded;
  bool lockEnabled;
  bool biometricEnabled;

  /// 每天 08:00 的今日摘要通知；老版本没有这个字段时按「开启」处理。
  bool morningDigest;

  /// 每天 23:00 的晚间回顾提醒；老版本默认开。
  bool eveningReview;

  /// 今日视图顶部的排期建议小卡；老版本默认开。
  bool dayPlanner;

  /// 上次展示排期建议按钮脉冲提示的日期（yyyy-MM-dd），null 表示从未展示过。
  String? lastPlannerShownDate;

  String? pinSalt;
  String? pinHash;

  /// 本机标识与显示名，仅用于局域网同步时区分设备，不参与同步内容。
  String? deviceId;
  String? deviceName;

  /// 全局工作台模块顺序（id 列表，含隐藏模块，隐藏模块保持在末尾）。
  /// 空列表表示未自定义过，按 [DashboardLayout.defaultOrder] 展示。
  List<String> dashboardOrder;

  /// 全局工作台中被用户隐藏的模块 id 列表。
  List<String> dashboardHidden;

  /// 每周复盘页区块顺序（id 列表：task_rate / habit_rate / habit_duration /
  /// streak / project / chart / summary）。空列表表示未自定义过，按默认顺序展示。
  List<String> reviewOrder;

  /// 每周复盘页中被用户隐藏的区块 id 列表。
  List<String> reviewHidden;

  factory AppSettings.fromJson(Map<String, Object?> map) {
    return AppSettings(
      seeded: map['seeded'] == true,
      lockEnabled: map['lock_enabled'] == true,
      biometricEnabled: map['biometric_enabled'] == true,
      morningDigest: map['morning_digest'] != false,
      eveningReview: map['evening_review'] != false,
      dayPlanner: map['day_planner'] != false,
      lastPlannerShownDate: map['last_planner_shown_date'] as String?,
      pinSalt: map['pin_salt'] as String?,
      pinHash: map['pin_hash'] as String?,
      deviceId: map['device_id'] as String?,
      deviceName: map['device_name'] as String?,
      dashboardOrder: _stringList(map['dashboard_order']),
      dashboardHidden: _stringList(map['dashboard_hidden']),
      reviewOrder: _stringList(map['review_order']),
      reviewHidden: _stringList(map['review_hidden']),
    );
  }

  Map<String, Object?> toJson() => {
    'seeded': seeded,
    'lock_enabled': lockEnabled,
    'biometric_enabled': biometricEnabled,
    'morning_digest': morningDigest,
    'evening_review': eveningReview,
    'day_planner': dayPlanner,
    'last_planner_shown_date': lastPlannerShownDate,
    'pin_salt': pinSalt,
    'pin_hash': pinHash,
    'device_id': deviceId,
    'device_name': deviceName,
    // 列表以 JSON 字符串嵌套保存，兼容旧的 settings 行结构。
    'dashboard_order': jsonEncode(dashboardOrder),
    'dashboard_hidden': jsonEncode(dashboardHidden),
    'review_order': jsonEncode(reviewOrder),
    'review_hidden': jsonEncode(reviewHidden),
  };

  String encode() => jsonEncode(toJson());

  static AppSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return AppSettings();
    try {
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) return AppSettings.fromJson(data);
      if (data is Map) {
        return AppSettings.fromJson(Map<String, Object?>.from(data));
      }
    } catch (_) {
      // 忽略损坏的设置，按默认值启动。
    }
    return AppSettings();
  }

  /// 从设置 JSON 中读取字符串数组；损坏或缺失时返回空列表。
  static List<String> _stringList(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      if (data is List) {
        return [for (final e in data) if (e is String) e];
      }
    } catch (_) {
      // 忽略损坏的数组字段。
    }
    return const [];
  }
}
