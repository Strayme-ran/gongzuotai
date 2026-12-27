import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/core/app_formats.dart';
import 'package:gongzuotai/core/app_theme.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/state/app_state.dart';
import 'package:gongzuotai/ui/habit_screen.dart';

/// F1 习惯补打卡：写库路径、封顶、未来拒绝、撤销、连击重算、同日幂等。
void main() {
  setUpAll(sqfliteFfiInit);

  Future<AppState> buildState() async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final state = AppState(database: db);
    await state.init();
    return state;
  }

  DateTime dayAgo(int days) {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: days));
  }

  test('补打卡写入目标日期，同日再打累加且只有一条记录', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '喝水',
      colorValue: 0xFF2F6BFF,
      targetCount: 8,
    );

    final yesterday = dayAgo(1);
    expect(await state.checkHabitForDate(habit, yesterday), isTrue);
    expect(state.habitValueOn(habit, yesterday), 1);
    // 不能写进今天
    expect(state.habitTodayValue(habit), 0);

    await state.checkHabitForDate(habit, yesterday);
    expect(state.habitValueOn(habit, yesterday), 2);
    final logs = state.habitLogs.where(
      (l) => l.habitId == habit.id && l.logDate == dayKey(yesterday),
    );
    // UNIQUE(habit_id, log_date) 语义：同日只留一条，重复打卡是 value 累加
    expect(logs.length, 1);
  });

  test('未来日期拒绝补打卡且不产生记录', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '晨跑',
      colorValue: 0xFF2F6BFF,
      targetCount: 1,
    );

    final tomorrow = dayAgo(-1);
    expect(await state.checkHabitForDate(habit, tomorrow), isFalse);
    expect(state.habitValueOn(habit, tomorrow), 0);
  });

  test('正向习惯单日封顶 targetCount', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '喝水',
      colorValue: 0xFF2F6BFF,
      targetCount: 2,
    );

    final yesterday = dayAgo(1);
    for (var i = 0; i < 5; i++) {
      await state.checkHabitForDate(habit, yesterday);
    }
    expect(state.habitValueOn(habit, yesterday), 2);
    expect(state.habitCompletedOn(habit, yesterday), isTrue);
  });

  test('撤销补打卡删掉该日记录，重复撤销返回 false', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '阅读',
      colorValue: 0xFF2F6BFF,
      targetCount: 1,
      unit: '页',
    );

    final yesterday = dayAgo(1);
    await state.checkHabitForDate(habit, yesterday);
    expect(await state.uncheckHabitForDate(habit, yesterday), isTrue);
    expect(state.habitValueOn(habit, yesterday), 0);
    expect(await state.uncheckHabitForDate(habit, yesterday), isFalse);
  });

  test('补昨日卡后连击自动恢复', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '喝水',
      colorValue: 0xFF2F6BFF,
      targetCount: 1,
    );

    // 今天 + 前天有卡，昨天断了 → 连击 = 1
    await state.checkHabitForDate(habit, DateTime.now());
    await state.checkHabitForDate(habit, dayAgo(2));
    expect(state.habitStreak(habit), 1);

    await state.checkHabitForDate(habit, dayAgo(1));
    expect(state.habitStreak(habit), 3);
  });

  test('补本周内的日期会计入本周统计', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final habit = await state.createHabit(
      title: '喝水',
      colorValue: 0xFF2F6BFF,
      targetCount: 1,
    );
    final before = state.habitWeekCounts(habit);
    await state.checkHabitForDate(habit, DateTime.now());
    final after = state.habitWeekCounts(habit);
    expect(after.done, before.done + 1);
  });

  test('补打卡窗口最多回溯 14 天', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    expect(state.canBackfillOn(DateTime.now()), isTrue);
    expect(state.canBackfillOn(dayAgo(13)), isTrue);
    expect(state.canBackfillOn(dayAgo(14)), isFalse);
    expect(state.canBackfillOn(dayAgo(-1)), isFalse);
  });

  testWidgets('习惯页可切到历史周并回到本周', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = (await tester.runAsync(buildState))!;
    addTearDown(state.dispose);
    await tester.runAsync(
      () => state.createHabit(
        title: '喝水',
        colorValue: 0xFF2F6BFF,
        targetCount: 8,
      ),
    );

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

    expect(find.text('本周'), findsOneWidget);
    await tester.tap(find.byTooltip('上一周'));
    await tester.pump();
    expect(find.text('历史周'), findsOneWidget);

    await tester.tap(find.text('回到本周'));
    await tester.pump();
    expect(find.text('本周'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
