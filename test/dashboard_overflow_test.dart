import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/core/app_theme.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/state/app_state.dart';
import 'package:gongzuotai/ui/dashboard_screen.dart';

/// 全局工作台首页溢出回归：在不同设备尺寸下渲染 DashboardScreen，
/// 覆盖概览/建议/今日任务/习惯/项目/复盘全部卡片，
/// 只要出现 RenderFlex overflow / 布局溢出，测试即失败。
void main() {
  setUpAll(sqfliteFfiInit);

  Future<AppState> buildState() async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final state = AppState(database: db);
    await state.init();

    final project = await state.createProject('产品迭代', 0xFF3155D8);
    await state.createProject('个人成长', 0xFF2E9468);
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
      dueAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    await state.createHabit(
      title: '晨间阅读 30 分钟',
      colorValue: 0xFFE39A2E,
      projectId: project.id,
      targetCount: 1,
    );
    await state.createHabit(
      title: '力量训练',
      colorValue: 0xFFD95C7A,
      projectId: project.id,
      targetCount: 3,
    );
    return state;
  }

  for (final (name, size) in <(String, Size)>[
    ('手机竖屏', Size(360, 800)),
    ('手机横屏', Size(844, 390)),
    ('平板横屏', Size(1280, 800)),
    ('窄平板竖屏', Size(768, 1024)),
  ]) {
    testWidgets('工作台 $name 无布局溢出', (tester) async {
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
            home: const DashboardScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull, reason: '工作台 $name 出现布局溢出');
    });
  }

  testWidgets('工作台排版弹层 手机竖屏 无布局溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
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
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byTooltip('排版设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('工作台排版'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '排版弹层出现布局溢出');
  });
}
