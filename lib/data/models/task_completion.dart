/// 一次任务完成事件。
///
/// 与任务上的 `completedAt` 不同：这里记录的是**流水**，每日重复任务
/// 次日复位也不会抹掉历史，复盘趋势图据此统计每天完成了几次。
class TaskCompletion {
  const TaskCompletion({
    required this.id,
    required this.taskId,
    this.taskTitle,
    this.projectId,
    required this.completedAt,
  });

  final int id;
  final int taskId;
  final String? taskTitle;
  final int? projectId;
  final DateTime completedAt;

  factory TaskCompletion.fromMap(Map<String, Object?> map) {
    final raw = map['completed_at'];
    return TaskCompletion(
      id: (map['id'] as num?)?.toInt() ?? 0,
      taskId: (map['task_id'] as num?)?.toInt() ?? 0,
      taskTitle: map['task_title'] as String?,
      projectId: (map['project_id'] as num?)?.toInt(),
      completedAt: raw is num
          ? DateTime.fromMillisecondsSinceEpoch(raw.toInt())
          : DateTime.now(),
    );
  }
}
