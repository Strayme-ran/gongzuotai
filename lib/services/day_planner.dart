import '../data/models/task_item.dart';
import '../state/app_state.dart';

/// 今日排期建议：基于截止时间、优先级、逾期天数给任务打分，
/// 返回今日最该先做的 N 件事。打分规则故意简单、可解释：
///
/// score = overdueDays * 20 + priorityWeight + urgency
///
/// - overdueDays：逾期任务天数，过一天就 20 分，确保逾期始终置顶
/// - priorityWeight：高 = 30，中 = 15，低 = 0
/// - urgency：截止时间越近分越高（<=2h 给 100，每多一小时减 10）
class DayPlanner {
  DayPlanner._();

  /// 返回今日最该先做的 [limit] 件事（仅 TaskItem），分数越高越靠前。
  static List<TaskItem> suggest(AppState state, {int limit = 3}) {
    return suggestDetailed(state, limit: limit).map((s) => s.task).toList();
  }

  /// 返回带分数明细的建议项，供 BottomSheet 展示"为什么建议你做这个"。
  static List<ScoredTask> suggestDetailed(AppState state, {int limit = 3}) {
    final todayTasks = state
        .tasksFor(TaskStatus.todo)
        .where((t) => !t.isDone)
        .toList();
    if (todayTasks.isEmpty) return const [];

    final scored = <ScoredTask>[];
    final now = DateTime.now();

    for (final task in todayTasks) {
      int overdueDays = 0;
      int priorityWeight;
      int urgency = 0;

      // 逾期惩罚：每逾期一天 +20 分
      if (task.dueAt != null && task.dueAt!.isBefore(now)) {
        overdueDays = now.difference(task.dueAt!).inMinutes ~/ 1440;
      }

      // 优先级权重
      priorityWeight = switch (task.priority) {
        TaskPriority.high => 30,
        TaskPriority.medium => 15,
        TaskPriority.low => 0,
      };

      // 截止时间紧迫度
      if (task.dueAt != null) {
        final hoursUntil = task.dueAt!.difference(now).inMinutes / 60;
        urgency = (hoursUntil <= 0
                ? 100
                : hoursUntil <= 2
                    ? 100 - hoursUntil * 25
                    : hoursUntil <= 8
                        ? 50 - (hoursUntil - 2) * 5
                        : 0)
            .round();
      }

      final score = overdueDays * 20 + priorityWeight + urgency;
      scored.add(ScoredTask(
        task: task,
        score: score,
        overdueDays: overdueDays,
        priorityWeight: priorityWeight,
        urgency: urgency,
      ));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).toList();
  }
}

/// 带打分明细的建议项，供 UI 展示"为什么推荐你做这个"。
class ScoredTask {
  const ScoredTask({
    required this.task,
    required this.score,
    required this.overdueDays,
    required this.priorityWeight,
    required this.urgency,
  });

  final TaskItem task;
  final int score;

  /// 逾期天数（0 表示未逾期）。
  final int overdueDays;

  /// 优先级权重（30/15/0）。
  final int priorityWeight;

  /// 截止时间紧迫度（0~100）。
  final int urgency;
}
