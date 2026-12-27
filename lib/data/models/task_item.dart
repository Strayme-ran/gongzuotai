import 'package:flutter/material.dart';

import '../../core/app_theme.dart';

/// 三栏看板状态。
enum TaskStatus { todo, doing, done }

extension TaskStatusX on TaskStatus {
  String get label {
    switch (this) {
      case TaskStatus.todo:
        return '待开始';
      case TaskStatus.doing:
        return '进行中';
      case TaskStatus.done:
        return '已完成';
    }
  }

  String get emptyText {
    switch (this) {
      case TaskStatus.todo:
        return '还没有待开始的任务';
      case TaskStatus.doing:
        return '还没有进行中的任务';
      case TaskStatus.done:
        return '今天还没有完成任何事';
    }
  }

  IconData get icon {
    switch (this) {
      case TaskStatus.todo:
        return Icons.radio_button_unchecked_rounded;
      case TaskStatus.doing:
        return Icons.contrast_rounded;
      case TaskStatus.done:
        return Icons.check_circle_rounded;
    }
  }

  static TaskStatus fromDb(Object? value) {
    final v = value is num ? value.toInt() : 0;
    if (v < 0 || v >= TaskStatus.values.length) return TaskStatus.todo;
    return TaskStatus.values[v];
  }
}

/// 优先级：低 / 中 / 高。
enum TaskPriority { low, medium, high }

extension TaskPriorityX on TaskPriority {
  String get label {
    switch (this) {
      case TaskPriority.low:
        return '低';
      case TaskPriority.medium:
        return '中';
      case TaskPriority.high:
        return '高';
    }
  }

  Color get color {
    switch (this) {
      case TaskPriority.low:
        return AppColors.low;
      case TaskPriority.medium:
        return AppColors.medium;
      case TaskPriority.high:
        return AppColors.high;
    }
  }

  static TaskPriority fromDb(Object? value) {
    final v = value is num ? value.toInt() : 1;
    if (v < 0 || v >= TaskPriority.values.length) return TaskPriority.medium;
    return TaskPriority.values[v];
  }
}

/// 限时任务计时方向：
/// - forward 正向累计（"专注 45 分钟"——从 0 往上）
/// - reverse 反向倒计时（"番茄钟 25 分钟"——从目标时间往下减）
enum TimerDirection { forward, reverse }

extension TimerDirectionX on TimerDirection {
  String get label {
    switch (this) {
      case TimerDirection.forward:
        return '正向累计';
      case TimerDirection.reverse:
        return '反向倒计时';
    }
  }

  static TimerDirection? fromDb(String? value) {
    if (value == null) return null;
    return TimerDirection.values.firstWhere(
      (d) => d.name == value,
      orElse: () => TimerDirection.forward,
    );
  }
}

DateTime? _parseDate(Object? value) {
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  return null;
}

class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    this.projectId,
    this.notes,
    this.status = TaskStatus.todo,
    this.priority = TaskPriority.medium,
    this.dueAt,
    this.completedAt,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.reminderOffsets = const [],
    this.timerDirection,
    this.timerDurationSec,
    this.timerStartAt,
    this.repeatDaily = false,
  });

  final int id;
  final int? projectId;
  final String title;
  final String? notes;
  final TaskStatus status;
  final TaskPriority priority;
  final DateTime? dueAt;
  final DateTime? completedAt;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 提醒偏移（分钟），例如 30 表示"提前 30 分钟"。
  final List<int> reminderOffsets;

  // ---- 限时任务计时 ----
  final TimerDirection? timerDirection;
  final int? timerDurationSec;
  final DateTime? timerStartAt;

  /// 每日重复：完成后次日零点自动回到「待开始」，用于每天固定打卡类任务。
  final bool repeatDaily;

  /// 是不是重复任务。
  bool get isRecurring => repeatDaily;

  /// 每天重复。
  bool get isDailyRepeat => repeatDaily;

  static const Object _unset = Object();

  bool get isDone => status == TaskStatus.done;

  /// 逾期：未完成且截止日早于今天（今天到期的任务当天内不算逾期，
  /// 否则下午 2 点就把今天 9 点的任务标红，和「今日」语义冲突）。
  bool get isOverdue {
    if (isDone || dueAt == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return dueAt!.isBefore(today);
  }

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

  factory TaskItem.fromMap(
    Map<String, Object?> map, {
    List<int> reminderOffsets = const [],
  }) {
    return TaskItem(
      id: (map['id'] as num?)?.toInt() ?? 0,
      projectId: (map['project_id'] as num?)?.toInt(),
      title: (map['title'] as String?) ?? '',
      notes: map['notes'] as String?,
      status: TaskStatusX.fromDb(map['status']),
      priority: TaskPriorityX.fromDb(map['priority']),
      dueAt: _parseDate(map['due_at']),
      completedAt: _parseDate(map['completed_at']),
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      createdAt: _parseDate(map['created_at']) ?? DateTime.now(),
      updatedAt: _parseDate(map['updated_at']) ?? DateTime.now(),
      reminderOffsets: reminderOffsets,
      timerDirection: TimerDirectionX.fromDb(map['timer_direction'] as String?),
      timerDurationSec: (map['timer_duration_sec'] as num?)?.toInt(),
      timerStartAt: _parseDate(map['timer_start_at']),
      repeatDaily: ((map['repeat_daily'] as num?)?.toInt() ?? 0) != 0,
    );
  }

  Map<String, Object?> toMap() {
    return {
      if (id > 0) 'id': id,
      'project_id': projectId,
      'title': title,
      'notes': notes,
      'status': status.index,
      'priority': priority.index,
      'due_at': dueAt?.millisecondsSinceEpoch,
      'completed_at': completedAt?.millisecondsSinceEpoch,
      'sort_order': sortOrder,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
      'timer_direction': timerDirection?.name,
      'timer_duration_sec': timerDurationSec,
      'timer_start_at': timerStartAt?.millisecondsSinceEpoch,
      'repeat_daily': repeatDaily ? 1 : 0,
    };
  }

  TaskItem copyWith({
    int? id,
    Object? projectId = _unset,
    String? title,
    Object? notes = _unset,
    TaskStatus? status,
    TaskPriority? priority,
    Object? dueAt = _unset,
    Object? completedAt = _unset,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<int>? reminderOffsets,
    Object? timerDirection = _unset,
    Object? timerDurationSec = _unset,
    Object? timerStartAt = _unset,
    bool? repeatDaily,
  }) {
    return TaskItem(
      id: id ?? this.id,
      projectId: identical(projectId, _unset)
          ? this.projectId
          : projectId as int?,
      title: title ?? this.title,
      notes: identical(notes, _unset) ? this.notes : notes as String?,
      status: status ?? this.status,
      priority: priority ?? this.priority,
      dueAt: identical(dueAt, _unset) ? this.dueAt : dueAt as DateTime?,
      completedAt: identical(completedAt, _unset)
          ? this.completedAt
          : completedAt as DateTime?,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      reminderOffsets: reminderOffsets ?? this.reminderOffsets,
      timerDirection: identical(timerDirection, _unset)
          ? this.timerDirection
          : timerDirection as TimerDirection?,
      timerDurationSec: identical(timerDurationSec, _unset)
          ? this.timerDurationSec
          : timerDurationSec as int?,
      timerStartAt: identical(timerStartAt, _unset)
          ? this.timerStartAt
          : timerStartAt as DateTime?,
      repeatDaily: repeatDaily ?? this.repeatDaily,
    );
  }
}
