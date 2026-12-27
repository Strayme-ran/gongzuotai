import 'dart:convert';

import '../../core/app_formats.dart';
import '../../core/app_theme.dart';
import 'task_item.dart';

/// 习惯频次。
enum HabitFrequency { daily, weekly, custom }

extension HabitFrequencyX on HabitFrequency {
  String get label {
    switch (this) {
      case HabitFrequency.daily:
        return '每日';
      case HabitFrequency.weekly:
        return '每周';
      case HabitFrequency.custom:
        return '自定义';
    }
  }

  static HabitFrequency fromDb(String? value) {
    if (value == null) return HabitFrequency.daily;
    return HabitFrequency.values.firstWhere(
      (f) => f.name == value,
      orElse: () => HabitFrequency.daily,
    );
  }
}

/// 习惯方向：正向（鼓励多做）或反向（约束少做）。
enum HabitDirection { positive, negative }

extension HabitDirectionX on HabitDirection {
  String get label {
    switch (this) {
      case HabitDirection.positive:
        return '正向';
      case HabitDirection.negative:
        return '反向';
    }
  }

  static HabitDirection fromDb(String? value) {
    if (value == null) return HabitDirection.positive;
    return HabitDirection.values.firstWhere(
      (d) => d.name == value,
      orElse: () => HabitDirection.positive,
    );
  }
}

/// 习惯：独立于 Task 的实体，有频次、目标值、方向（正/反）、连击等。
class Habit {
  /// 目标次数的合法区间。下限 1 避免除零；上限取 5 位（99999），
  /// 既能容纳「10000 步」「300 页」这类大目标，又挡住误输入的超长数字。
  static const int minTargetCount = 1;
  static const int maxTargetCount = 99999;

  const Habit({
    required this.id,
    required this.title,
    this.description,
    this.projectId,
    required this.colorValue,
    this.frequency = HabitFrequency.daily,
    this.targetCount = 1,
    this.unit,
    this.direction = HabitDirection.positive,
    this.negativeTarget,
    this.reminderTimes = const [],
    required this.startDate,
    this.archived = false,
    required this.createdAt,
    required this.updatedAt,
    this.timerDirection,
    this.timerDurationSec,
    this.timerStartAt,
    this.totalDurationSec = 0,
    this.sortOrder = 0,
  });

  final int id;
  final String title;
  final String? description;
  final int? projectId;
  final int colorValue;
  final HabitFrequency frequency;
  final int targetCount;
  final String? unit;
  final HabitDirection direction;

  /// 反向习惯的上限（如"每天熬夜 ≤1 次"），正向习惯忽略。
  final int? negativeTarget;

  /// JSON 数组存储的提醒时间，如 ["08:00","21:00"]。
  final List<String> reminderTimes;

  /// YYYY-MM-DD 字符串。
  final String startDate;

  final bool archived;
  final DateTime createdAt;
  final DateTime updatedAt;

  // ---- 习惯计时（与 TaskItem 同构） ----
  final TimerDirection? timerDirection;
  final int? timerDurationSec;
  final DateTime? timerStartAt;

  /// 累计计时总时长（秒），从创建以来所有计时会话累加。
  final int totalDurationSec;

  /// 用户自定义排序优先级（v7 新增）；值越小越靠前。
  final int sortOrder;

  bool get hasTimer => timerDirection != null;

  bool get timerRunning => timerStartAt != null;

  /// 已过秒数；未启动返回 0。
  int get elapsedSec => timerStartAt == null
      ? 0
      : DateTime.now().difference(timerStartAt!).inSeconds;

  /// 剩余秒数（仅反向）；未启动返回 timerDurationSec 本身。
  int get remainingSec {
    if (timerDirection != TimerDirection.reverse) return 0;
    final total = timerDurationSec ?? 0;
    if (timerStartAt == null) return total;
    return (total - elapsedSec).clamp(0, total);
  }

  double get timerProgress {
    if (!hasTimer) return 0;
    final total = timerDurationSec ?? 0;
    if (total <= 0) return 0;
    if (timerDirection == TimerDirection.reverse) {
      return (remainingSec / total).clamp(0.0, 1.0);
    }
    return (elapsedSec / total).clamp(0.0, 1.0);
  }

  factory Habit.fromMap(Map<String, Object?> map) {
    return Habit(
      id: (map['id'] as num?)?.toInt() ?? 0,
      title: (map['title'] as String?) ?? '',
      description: map['description'] as String?,
      projectId: (map['project_id'] as num?)?.toInt(),
      colorValue: (map['color'] as num?)?.toInt() ?? AppColors.accentValue,
      frequency: HabitFrequencyX.fromDb(map['frequency'] as String?),
      targetCount: ((map['target_count'] as num?)?.toInt() ?? 1).clamp(
        minTargetCount,
        maxTargetCount,
      ),
      unit: map['unit'] as String?,
      direction: HabitDirectionX.fromDb(map['direction'] as String?),
      negativeTarget: ((map['negative_target'] as num?)?.toInt())?.clamp(
        0,
        maxTargetCount,
      ),
      reminderTimes: _parseReminders(map['reminder_times'] as String?),
      startDate:
          (map['start_date'] as String?) ??
          startOfDay(DateTime.now()).toIso8601String().substring(0, 10),
      archived: (map['archived'] as num?)?.toInt() == 1,
      createdAt: _parseDate(map['created_at']),
      updatedAt: _parseDate(map['updated_at']),
      timerDirection: TimerDirectionX.fromDb(map['timer_direction'] as String?),
      timerDurationSec: (map['timer_duration_sec'] as num?)?.toInt(),
      timerStartAt: _parseDate(map['timer_start_at']),
      totalDurationSec: (map['total_duration_sec'] as num?)?.toInt() ?? 0,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() {
    return {
      if (id > 0) 'id': id,
      'title': title,
      'description': description,
      'project_id': projectId,
      'color': colorValue,
      'frequency': frequency.name,
      'target_count': targetCount,
      'unit': unit,
      'direction': direction.name,
      'negative_target': negativeTarget,
      'reminder_times': reminderTimes.isEmpty
          ? null
          : jsonEncode(reminderTimes),
      'start_date': startDate,
      'archived': archived ? 1 : 0,
      'sort_order': sortOrder,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
      'timer_direction': timerDirection?.name,
      'timer_duration_sec': timerDurationSec,
      'timer_start_at': timerStartAt?.millisecondsSinceEpoch,
      'total_duration_sec': totalDurationSec,
    };
  }

  Habit copyWith({
    int? id,
    String? title,
    Object? description = _unset,
    Object? projectId = _unset,
    int? colorValue,
    HabitFrequency? frequency,
    int? targetCount,
    Object? unit = _unset,
    HabitDirection? direction,
    Object? negativeTarget = _unset,
    List<String>? reminderTimes,
    String? startDate,
    bool? archived,
    DateTime? createdAt,
    DateTime? updatedAt,
    Object? timerDirection = _unset,
    Object? timerDurationSec = _unset,
    Object? timerStartAt = _unset,
    int? totalDurationSec,
    int? sortOrder,
  }) {
    return Habit(
      id: id ?? this.id,
      title: title ?? this.title,
      description: identical(description, _unset)
          ? this.description
          : description as String?,
      projectId: identical(projectId, _unset)
          ? this.projectId
          : projectId as int?,
      colorValue: colorValue ?? this.colorValue,
      frequency: frequency ?? this.frequency,
      targetCount: targetCount ?? this.targetCount,
      unit: identical(unit, _unset) ? this.unit : unit as String?,
      direction: direction ?? this.direction,
      negativeTarget: identical(negativeTarget, _unset)
          ? this.negativeTarget
          : negativeTarget as int?,
      reminderTimes: reminderTimes ?? this.reminderTimes,
      startDate: startDate ?? this.startDate,
      archived: archived ?? this.archived,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      timerDirection: identical(timerDirection, _unset)
          ? this.timerDirection
          : timerDirection as TimerDirection?,
      timerDurationSec: identical(timerDurationSec, _unset)
          ? this.timerDurationSec
          : timerDurationSec as int?,
      timerStartAt: identical(timerStartAt, _unset)
          ? this.timerStartAt
          : timerStartAt as DateTime?,
      totalDurationSec: totalDurationSec ?? this.totalDurationSec,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  static const Object _unset = Object();
}

DateTime _parseDate(Object? value) {
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  return DateTime.now();
}

List<String> _parseReminders(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is List) return list.map((e) => e.toString()).toList();
  } catch (_) {}
  return const [];
}
