import 'package:gongzuotai/core/app_formats.dart';

/// 习惯日志：每次打卡的记录。
/// - 正向习惯：value = 本次完成次数/量（如喝水 3 杯 → value=3）
/// - 反向习惯：value = 实际值（如熬夜 1 次 → value=1，上限 negativeTarget 为 0 表示一天不熬夜）
class HabitLog {
  const HabitLog({
    required this.id,
    required this.habitId,
    required this.logDate,
    this.value,
    this.note,
    required this.createdAt,
  });

  final int id;
  final int habitId;

  /// YYYY-MM-DD。
  final String logDate;

  /// 打卡值（次数 / 量），null 表示"纯布尔打卡"。
  final double? value;

  final String? note;
  final DateTime createdAt;

  factory HabitLog.fromMap(Map<String, Object?> map) {
    return HabitLog(
      id: (map['id'] as num?)?.toInt() ?? 0,
      habitId: (map['habit_id'] as num?)?.toInt() ?? 0,
      logDate: (map['log_date'] as String?) ?? '',
      value: (map['value'] as num?)?.toDouble(),
      note: map['note'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  Map<String, Object?> toMap() {
    return {
      if (id > 0) 'id': id,
      'habit_id': habitId,
      'log_date': logDate,
      'value': value,
      'note': note,
      'created_at': createdAt.millisecondsSinceEpoch,
    };
  }

  HabitLog copyWith({
    int? id,
    int? habitId,
    String? logDate,
    Object? value = _unset,
    Object? note = _unset,
    DateTime? createdAt,
  }) {
    return HabitLog(
      id: id ?? this.id,
      habitId: habitId ?? this.habitId,
      logDate: logDate ?? this.logDate,
      value: identical(value, _unset) ? this.value : value as double?,
      note: identical(note, _unset) ? this.note : note as String?,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// 今天的习惯日志辅助构造。
  factory HabitLog.today({
    int id = 0,
    required int habitId,
    double? value,
    String? note,
    DateTime? createdAt,
  }) {
    final now = DateTime.now();
    return HabitLog(
      id: id,
      habitId: habitId,
      logDate: startOfDay(now).toIso8601String().substring(0, 10),
      value: value,
      note: note,
      createdAt: createdAt ?? now,
    );
  }

  static const Object _unset = Object();
}
