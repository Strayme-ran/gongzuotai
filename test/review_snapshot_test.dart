import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/core/app_formats.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/review_snapshot.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/state/app_state.dart';

/// F7 历史周复盘：快照补写幂等、区间口径隔离、习惯区间统计、历史柱图。
void main() {
  // 纯状态测试也需要绑定：原生桥接调用 MethodChannel，未初始化会直接抛错。
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  Future<AppState> buildState() async {
    // 内存库按路径缓存，同一文件内的用例会复用同一个库；
    // 这里显式删掉，保证每个用例都从「全新安装」状态开始。
    await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final state = AppState(database: db);
    await state.init();
    return state;
  }

  // 上周周一 ~ 上周周日；用「上周」而不是「本周」是为了不受今天星期几影响。
  DateTime lastWeekStart() =>
      startOfWeek(DateTime.now()).subtract(const Duration(days: 7));
  DateTime lastWeekEnd() => lastWeekStart().add(const Duration(days: 6));

  test('上周有记录时补写快照，重复调用保持幂等', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 习惯从上周三开始 → 上周目标天数 = 周三~周日共 5 天。
    final habit = await state.createHabit(
      title: '喝水',
      colorValue: 0xFF2F6BFF,
      targetCount: 1,
      startDate: lastWeekStart().add(const Duration(days: 2)),
    );

    await state.ensurePreviousWeekSnapshot();
    expect(state.snapshots.length, 1);

    final snapshot = state.snapshotForWeek(lastWeekStart());
    expect(snapshot, isNotNull);
    expect(snapshot!.weekStart, dayKey(lastWeekStart()));
    expect(snapshot.weekEnd, dayKey(lastWeekEnd()));
    // 老任务都是今天创建的，不该混进上周总数。
    expect(snapshot.tasksTotal, 0);
    expect(snapshot.habitsCompletionRate, 0);

    // 幂等：再次打开复盘页不会补出第二份。
    await state.ensurePreviousWeekSnapshot();
    expect(state.snapshots.length, 1);
    expect(state.snapshotForWeek(lastWeekStart())!.id, snapshot.id);
    expect(habit.startDate, dayKey(lastWeekStart().add(const Duration(days: 2))));
  });

  test('上周完全没有记录时不写空快照', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.ensurePreviousWeekSnapshot();
    expect(state.snapshots, isEmpty);
  });

  test('区间统计按周隔离：今天创建的任务不计入上周', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.createTask(title: '今天的事', dueAt: AppState.endOfToday());

    final lastWeek = state.taskStatsInRange(lastWeekStart(), lastWeekEnd());
    expect(lastWeek.total, 0);
    expect(lastWeek.done, 0);
    expect(lastWeek.overdue, 0);

    final week = weekRange(DateTime.now());
    final thisWeek = state.taskStatsInRange(week.start, week.end);
    expect(thisWeek.total, greaterThanOrEqualTo(1));
  });

  test('本周实时统计与区间统计同口径，完成任务计入完成数', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    final task = await state.createTask(
      title: '写周报',
      dueAt: AppState.endOfToday(),
    );
    final before = state.thisWeekTaskStats();

    await state.updateTask(task.copyWith(status: TaskStatus.done));
    final after = state.thisWeekTaskStats();
    final range = weekRange(DateTime.now());
    final sameRange = state.taskStatsInRange(range.start, range.end);

    expect(after.done, before.done + 1);
    expect(sameRange.done, after.done);
    expect(sameRange.total, after.total);
  });

  test('习惯区间统计只算「已开始且已过去」的日子', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    final start = lastWeekStart().add(const Duration(days: 2)); // 上周三
    final habit = await state.createHabit(
      title: '阅读',
      colorValue: 0xFF2F6BFF,
      targetCount: 3,
      startDate: start,
    );

    final lastWeek = state.habitCountsInRange(habit, lastWeekStart(), lastWeekEnd());
    // 上周三 ~ 上周日共 5 天，每天目标 3 次。
    expect(lastWeek.target, 15);
    expect(lastWeek.done, 0);

    // 在上周四补两次卡，历史区间统计立刻生效。
    final thursday = lastWeekStart().add(const Duration(days: 3));
    await state.checkHabitForDate(habit, thursday);
    await state.checkHabitForDate(habit, thursday);
    final after = state.habitCountsInRange(habit, lastWeekStart(), lastWeekEnd());
    expect(after.done, 2);
    expect(after.target, 15);

    // 本周目标只算周一到今天，未来的日子不计入。
    final today = startOfDay(DateTime.now());
    final elapsed = today.difference(startOfWeek(today)).inDays + 1;
    final thisWeek = state.habitCountsInRange(
      habit,
      startOfWeek(today),
      startOfWeek(today).add(const Duration(days: 6)),
    );
    expect(thisWeek.target, elapsed * 3);
  });

  test('历史周柱图：本周与实时口径一致，上周无数据', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.createTask(title: '今天的事', dueAt: AppState.endOfToday());

    final week = weekRange(DateTime.now());
    expect(state.weekDailyTaskStatsFor(week.start), state.weekDailyTaskStats());

    final lastWeek = state.weekDailyTaskStatsFor(lastWeekStart());
    expect(lastWeek.length, 7);
    expect(lastWeek.every((day) => day.done == 0 && day.total == 0), isTrue);
  });

  test('历史小结优先用落库文案，缺失时按区间回算', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    ReviewSnapshot snapshot({String? summary}) => ReviewSnapshot(
      id: 1,
      weekStart: dayKey(lastWeekStart()),
      weekEnd: dayKey(lastWeekEnd()),
      tasksDone: 2,
      tasksTotal: 4,
      tasksOverdue: 1,
      habitsStreakAvg: 1.5,
      habitsCompletionRate: 0.5,
      autoSummary: summary,
      createdAt: DateTime.now(),
    );

    expect(state.snapshotSummaryText(snapshot(summary: '已有文案')), '已有文案');

    final rebuilt = state.snapshotSummaryText(snapshot());
    expect(rebuilt, contains('本周小结'));
    expect(state.buildSummaryForRange(lastWeekStart(), lastWeekEnd()),
        contains('本周小结'));
  });
}
