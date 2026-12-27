import '../../core/app_formats.dart';

/// 一周复盘快照：复盘页打开时补写上一周，之后「历史」只读这份聚合结果，
/// 不再回算明细 —— 这样历史数字不会因为后来补打卡 / 改任务而变化。
class ReviewSnapshot {
  const ReviewSnapshot({
    required this.id,
    required this.weekStart,
    required this.weekEnd,
    required this.tasksDone,
    required this.tasksTotal,
    required this.tasksOverdue,
    required this.habitsStreakAvg,
    required this.habitsCompletionRate,
    this.autoSummary,
    required this.createdAt,
  });

  final int id;
  final String weekStart;
  final String weekEnd;
  final int tasksDone;
  final int tasksTotal;
  final int tasksOverdue;
  final double habitsStreakAvg;
  final double habitsCompletionRate;
  final String? autoSummary;
  final DateTime createdAt;

  double get taskRate =>
      tasksTotal <= 0 ? 0 : (tasksDone / tasksTotal).clamp(0.0, 1.0);

  /// 列表里一行的摘要文案。
  String get oneLineSummary {
    final parts = <String>[
      '任务 $tasksDone/$tasksTotal',
      '习惯 ${(habitsCompletionRate * 100).round()}%',
      if (tasksOverdue > 0) '逾期 $tasksOverdue',
    ];
    return parts.join(' · ');
  }

  /// 周区间标题：`10月20日 - 10月26日`。
  String get rangeLabel {
    final start = DateTime.tryParse(weekStart);
    final end = DateTime.tryParse(weekEnd);
    if (start == null || end == null) return '$weekStart - $weekEnd';
    return '${monthDay(start)} - ${monthDay(end)}';
  }

  factory ReviewSnapshot.fromMap(Map<String, Object?> map) {
    return ReviewSnapshot(
      id: (map['id'] as num?)?.toInt() ?? 0,
      weekStart: (map['week_start'] as String?) ?? '',
      weekEnd: (map['week_end'] as String?) ?? '',
      tasksDone: (map['tasks_done'] as num?)?.toInt() ?? 0,
      tasksTotal: (map['tasks_total'] as num?)?.toInt() ?? 0,
      tasksOverdue: (map['tasks_overdue'] as num?)?.toInt() ?? 0,
      habitsStreakAvg: (map['habits_streak_avg'] as num?)?.toDouble() ?? 0,
      habitsCompletionRate:
          (map['habits_completion_rate'] as num?)?.toDouble() ?? 0,
      autoSummary: map['auto_summary'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['created_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Map<String, Object?> toMap() => {
    'week_start': weekStart,
    'week_end': weekEnd,
    'tasks_done': tasksDone,
    'tasks_total': tasksTotal,
    'tasks_overdue': tasksOverdue,
    'habits_streak_avg': habitsStreakAvg,
    'habits_completion_rate': habitsCompletionRate,
    'auto_summary': autoSummary,
    'created_at': createdAt.millisecondsSinceEpoch,
  };
}
