import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/core/app_theme.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/habit.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/state/app_state.dart';
import 'package:gongzuotai/ui/home_shell.dart';
import 'package:gongzuotai/ui/habit_screen.dart';
import 'package:gongzuotai/ui/weekly_review_screen.dart';

/// 响应式布局溢出回归：在不同设备尺寸下渲染 HomeShell，
/// 只要出现 RenderFlex overflow / 布局溢出，测试即失败。
void main() {
  setUpAll(sqfliteFfiInit);

  // 每个用例独立临时库：sqflite_common_ffi 对同 path 复用连接，
  // 共享 inMemoryDatabasePath 会被其他用例的状态污染，且复盘页异步查询
  // （如 habitStreaks 的 loadHabitLogs）会留下 sqflite 锁等待 Timer 导致
  // "Timer is still pending"。用唯一文件路径彻底隔离。
  var dbSeq = 0;

  Future<AppState> buildState() async {
    final path =
        '${Directory.systemTemp.path}/resp_overflow_${DateTime.now().microsecondsSinceEpoch}_${dbSeq++}.db';
    final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
    final state = AppState(database: db);
    await state.init();

    final project = await state.createProject('产品迭代', 0xFF3155D8);
    await state.createTask(
      title: '梳理需求文档并与团队对齐关键细节',
      projectId: project.id,
      status: TaskStatus.todo,
      priority: TaskPriority.high,
      dueAt: DateTime.now().add(const Duration(hours: 3)),
      reminderOffsets: [30, 60],
      repeatDaily: true,
    );
    await state.createTask(
      title: '开发看板拖拽与状态流转',
      projectId: project.id,
      status: TaskStatus.doing,
      priority: TaskPriority.medium,
      timerDirection: TimerDirection.reverse,
      timerDurationSec: 25 * 60,
    );
    await state.createTask(
      title: '联调通知与小组件',
      status: TaskStatus.doing,
      priority: TaskPriority.low,
    );
    await state.createTask(
      title: '完成登录流程',
      status: TaskStatus.done,
      priority: TaskPriority.high,
    );
    return state;
  }

  for (final (name, size) in <(String, Size)>[
    ('手机竖屏', Size(360, 800)),
    ('手机横屏', Size(844, 390)),
    ('平板竖屏', Size(900, 1200)),
    ('平板横屏', Size(1280, 800)),
    ('小折叠横屏', Size(1024, 768)),
    ('窄平板竖屏', Size(768, 1024)),
  ]) {
    testWidgets('$name 无布局溢出', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // FFI 数据库走真实异步，需在 runAsync 里初始化，否则会在 FakeAsync 下卡死。
      final state = (await tester.runAsync(buildState))!;
      addTearDown(state.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: const HomeShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull, reason: '$name 出现布局溢出');
    });
  }

  // 复盘页单独回归：重点盯 ProgressRing 在窄屏/横屏下是否会撑破卡片。
  for (final (name, size) in <(String, Size)>[
    ('复盘 手机竖屏', Size(360, 800)),
    ('复盘 手机横屏', Size(844, 390)),
    ('复盘 手机横屏-极矮', Size(800, 340)),
    ('复盘 手机横屏-更矮', Size(740, 300)),
    ('复盘 平板竖屏', Size(900, 1200)),
    ('复盘 平板横屏', Size(1280, 800)),
    ('复盘 平板横屏-小折叠', Size(1024, 600)),
    ('复盘 平板横屏-矮', Size(960, 400)),
  ]) {
    testWidgets('$name 无布局溢出', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = (await tester.runAsync(buildState))!;
      addTearDown(state.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: const WeeklyReviewScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull, reason: '$name 出现布局溢出');
    });
  }

  // 习惯页单独回归：卡片改为色条 + 进度环 + 周条后，窄屏/平板都不能溢出。
  for (final (name, size) in <(String, Size)>[
    ('习惯 手机竖屏', Size(360, 800)),
    ('习惯 手机横屏', Size(844, 390)),
    ('习惯 平板竖屏', Size(900, 1200)),
    ('习惯 窄平板竖屏', Size(768, 1024)),
  ]) {
    testWidgets('$name 无布局溢出', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = (await tester.runAsync(buildState))!;
      addTearDown(state.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: const HabitScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull, reason: '$name 出现布局溢出');
    });
  }

  // 目标次数放宽到 5 位后，打卡环里的「12/99999」必须等比缩小而不是被裁掉。
  testWidgets('习惯大目标次数不溢出打卡环', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);

    final habit = (await tester.runAsync(
      () => state.createHabit(
        title: '每日步行',
        colorValue: 0xFF2F6BFF,
        targetCount: 99999,
        unit: '步',
      ),
    ))!;
    await tester.runAsync(() async {
      for (var i = 0; i < 12; i++) {
        await state.checkInHabit(habit);
      }
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Brightness.light),
          home: const HabitScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.takeException(), isNull, reason: '大目标次数撑破打卡环');
    expect(find.text('12/99999'), findsOneWidget);
  });

  // 备份导入或旧库里可能存在越界的目标值，读取时必须收敛，不能原样进内存。
  test('习惯目标次数越界读取时收敛到合法区间', () {
    final tooBig = Habit.fromMap({'title': 'x', 'target_count': 1234567});
    expect(tooBig.targetCount, Habit.maxTargetCount);
    final tooSmall = Habit.fromMap({'title': 'x', 'target_count': 0});
    expect(tooSmall.targetCount, Habit.minTargetCount);
    final legacy = Habit.fromMap({'title': 'x', 'target_count': 8});
    expect(legacy.targetCount, 8);
  });

  // 新建弹窗里「目标 ± 输入框 + 单位」一行，320dp 小屏也要能放下。
  testWidgets('习惯新建弹窗在窄屏不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Brightness.light),
          home: const HabitScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull, reason: '窄屏新建习惯弹窗溢出');
  });

  // 柱图口径：每根柱子的高度 = 当天完成数 / 当天任务总数。
  testWidgets('复盘柱图按每日完成率统计', (tester) async {
    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);

    final today = DateTime.now().weekday - 1; // Mon=0
    final before = state.weekDailyTaskStats();
    expect(before.length, 7);
    // 任何一天完成数都不会超过当天任务总数，完成率因此不会溢出。
    for (final day in before) {
      expect(day.done, lessThanOrEqualTo(day.total));
    }

    // 今天新建 2 个任务 → 今天的分母 +2。
    await tester.runAsync(() async {
      await state.createTask(title: '柱图统计用例 A');
      await state.createTask(title: '柱图统计用例 B');
    });
    final afterCreate = state.weekDailyTaskStats();
    expect(afterCreate[today].total, before[today].total + 2);

    // 完成其中 1 个 → 今天的分子 +1。
    await tester.runAsync(() async {
      final task = state.tasks.firstWhere((t) => t.title == '柱图统计用例 A');
      await state.updateTask(task.copyWith(status: TaskStatus.done));
    });
    final afterDone = state.weekDailyTaskStats();
    expect(afterDone[today].done, before[today].done + 1);
    expect(afterDone[today].total, before[today].total + 2);
  });

  // 往日遗留：未完成且早于今天的任务要留在今日视图，并标记为补做。
  testWidgets('往日未完成任务进入今日视图并被标记补做', (tester) async {
    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);

    final target = state.tasks.firstWhere(
      (t) => t.status != TaskStatus.done && !t.repeatDaily,
    );
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    await tester.runAsync(() async {
      await state.updateTask(target.copyWith(createdAt: yesterday));
    });

    final moved = state.tasks.firstWhere((t) => t.id == target.id);
    expect(state.isInTodayView(moved), isTrue);
    expect(state.isCarryOverTask(moved), isTrue);
    expect(state.carryOverDaysInView(moved), 1);

    // 补做完成后不再算遗留，但仍因「今天完成」留在今日视图。
    await tester.runAsync(() async {
      await state.updateTask(moved.copyWith(status: TaskStatus.done));
    });
    final done = state.tasks.firstWhere((t) => t.id == target.id);
    expect(state.isCarryOverTask(done), isFalse);
    expect(state.isInTodayView(done), isTrue);
  });

  // 长按任务卡片：菜单要带「删除任务」，删除后能撤销恢复。
  testWidgets('长按任务弹出菜单并包含删除项', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Brightness.light),
          home: const HomeShell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await tester.longPress(find.text('梳理需求文档并与团队对齐关键细节').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('删除任务'), findsOneWidget);
    expect(find.text('编辑任务'), findsOneWidget);
    expect(find.textContaining('今日安排'), findsOneWidget);
  });
}
