import '../core/app_formats.dart';
import '../data/app_database.dart';
import '../data/models/task_item.dart';
import 'native_bridge.dart';

/// 提醒调度：数据库记录 + WorkManager 原生定时。
class ReminderService {
  ReminderService(this.db, this.native);

  final AppDatabase db;
  final NativeBridge native;

  Future<void> syncTask(TaskItem task) async {
    final existing = await db.remindersForTask(task.id);
    for (final reminder in existing) {
      await native.cancelReminder(reminder.id);
    }
    await db.deleteRemindersForTask(task.id);

    if (task.isDone || task.dueAt == null || task.reminderOffsets.isEmpty) {
      return;
    }

    final offsets = task.reminderOffsets.where((v) => v > 0).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final now = DateTime.now();
    for (final offset in offsets) {
      final at = task.dueAt!.subtract(Duration(minutes: offset));
      if (!at.isAfter(now.add(const Duration(seconds: 5)))) continue;
      final id = await db.insertReminder(task.id, offset, at);
      await native.scheduleReminder(
        id: id,
        delay: at.difference(now),
        taskId: task.id,
        title: task.title,
        body: '${dueLabel(task.dueAt)} 截止 · ${reminderOffsetLabel(offset)}',
      );
    }
  }

  Future<void> cancelTask(int taskId) async {
    final existing = await db.remindersForTask(taskId);
    for (final reminder in existing) {
      await native.cancelReminder(reminder.id);
    }
    await db.deleteRemindersForTask(taskId);
  }

  Future<void> cancelAll() async {
    await native.cancelAllReminders();
    await db.clearReminders();
  }

  /// 习惯到点提醒：按 `habit.reminder_times` 全量重排。
  ///
  /// 习惯数量很少，全量重排比逐个 diff 更不容易漏：编辑时删掉的时间点、
  /// 删除/恢复习惯带来的变化都会在这一步自然收敛。
  Future<void> syncHabitReminders() async {
    final habits = await db.loadHabits();
    await native.syncHabitReminders([
      for (final habit in habits)
        if (!habit.archived && habit.reminderTimes.isNotEmpty)
          {'id': habit.id, 'title': habit.title, 'times': habit.reminderTimes},
    ]);
  }

  /// 恢复备份/启动后重新登记尚未触发的提醒。
  Future<void> resyncAll() async {
    await native.cancelAllReminders();
    final tasks = await db.loadTasks();
    final byId = {for (final task in tasks) task.id: task};
    final rows = await db.allReminders();
    final now = DateTime.now();
    for (final row in rows) {
      if (!row.scheduledAt.isAfter(now)) continue;
      final task = byId[row.taskId];
      if (task == null || task.isDone) continue;
      await native.scheduleReminder(
        id: row.id,
        delay: row.scheduledAt.difference(now),
        taskId: task.id,
        title: task.title,
        body:
            '${dueLabel(task.dueAt)} 截止 · ${reminderOffsetLabel(row.offsetMinutes)}',
      );
    }
    await syncHabitReminders();
  }
}
