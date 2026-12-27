import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/core/app_theme.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/state/app_state.dart';
import 'package:gongzuotai/ui/search_screen.dart';

/// F4 全局搜索：关键词 LIKE、五维筛选叠加、逾期置顶、清除条件、布局不溢出。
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

  test('关键词匹配标题与备注，大小写不敏感，备注为空不报错', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    await state.createTask(title: 'ZebraPlan 评审');
    await state.createTask(title: '别的事情', notes: '备注里也写了 zebraplan');

    state.setSearchQuery('zebraplan');
    expect(state.searchResults.length, 2);

    // 只有标题命中的那条
    state.setSearchQuery('评审');
    expect(state.searchResults.map((t) => t.title), ['ZebraPlan 评审']);

    // 空白关键词等于不过滤
    state.setSearchQuery('   ');
    expect(state.searchResults.length, state.tasks.length);

    state.setSearchQuery('不存在的东西');
    expect(state.searchResults, isEmpty);
  });

  test('项目 / 状态 / 优先级三个维度按 AND 叠加', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final p1 = await state.createProject('项目甲', 0xFF3155D8);
    final p2 = await state.createProject('项目乙', 0xFF00A86B);
    await state.createTask(
      title: '甲高待办',
      projectId: p1.id,
      priority: TaskPriority.high,
      status: TaskStatus.todo,
    );
    await state.createTask(
      title: '甲高进行',
      projectId: p1.id,
      priority: TaskPriority.high,
      status: TaskStatus.doing,
    );
    await state.createTask(
      title: '乙高待办',
      projectId: p2.id,
      priority: TaskPriority.high,
      status: TaskStatus.todo,
    );
    await state.createTask(
      title: '甲低待办',
      projectId: p1.id,
      priority: TaskPriority.low,
      status: TaskStatus.todo,
    );

    state.selectSearchProject(p1.id);
    expect(state.searchResults.map((t) => t.title).toSet(), {
      '甲高待办',
      '甲高进行',
      '甲低待办',
    });

    state.selectSearchStatus(TaskStatus.todo);
    expect(state.searchResults.map((t) => t.title).toSet(), {'甲高待办', '甲低待办'});

    state.selectSearchPriority(TaskPriority.high);
    expect(state.searchResults.map((t) => t.title), ['甲高待办']);
  });

  test('逾期筛选只留逾期任务，且逾期项排在最前面', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await state.createTask(
      title: '未来的事',
      dueAt: today.add(const Duration(days: 2, hours: 9)),
    );
    await state.createTask(
      title: '拖了很久的事',
      dueAt: today.subtract(const Duration(days: 3)),
    );

    // 未开启逾期筛选时，逾期任务排第一（sorts 在普通排序之前）。
    final ordered = state.searchResults.map((t) => t.title).toList();
    expect(ordered.first, '拖了很久的事');

    state.selectSearchOverdueOnly(true);
    expect(state.searchResults.map((t) => t.title), ['拖了很久的事']);
  });

  test('今日筛选只留今日视图内的任务', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    // 已完成且都是三天前的任务不会落进今日视图；未完成的旧任务会被算作「补做」，
    // 本来就在今日视图里，所以这里用已完成的任务做对照。
    final threeDaysAgo = DateTime.now().subtract(const Duration(days: 3));
    final old = await state.createTask(
      title: '很久以前的任务',
      status: TaskStatus.done,
    );
    await state.updateTask(
      old.copyWith(createdAt: threeDaysAgo, completedAt: threeDaysAgo),
    );
    await state.createTask(title: '今天新建的任务');

    state.selectSearchTodayOnly(true);
    final titles = state.searchResults.map((t) => t.title).toList();
    expect(titles, contains('今天新建的任务'));
    expect(titles, isNot(contains('很久以前的任务')));
  });

  test('清除筛选保留关键词，重置搜索把关键词一起清掉', () async {
    final state = await buildState();
    addTearDown(state.dispose);
    final project = await state.createProject('临时项目', 0xFF3155D8);
    state
      ..setSearchQuery('任务')
      ..selectSearchProject(project.id)
      ..selectSearchStatus(TaskStatus.todo);
    expect(state.hasSearchFilters, isTrue);

    state.clearSearchFilters();
    expect(state.hasSearchFilters, isFalse);
    expect(state.searchQuery, '任务');

    state
      ..selectSearchPriority(TaskPriority.high)
      ..selectSearchOverdueOnly(true);
    state.resetSearch();
    expect(state.hasSearchFilters, isFalse);
    expect(state.searchQuery, isEmpty);
  });

  for (final (name, size) in <(String, Size)>[
    ('手机竖屏', Size(360, 800)),
    ('手机横屏', Size(844, 390)),
    ('平板横屏', Size(1280, 800)),
  ]) {
    testWidgets('搜索页 $name 无布局溢出', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = (await tester.runAsync(buildState))!;
      addTearDown(state.dispose);
      state.setSearchQuery('任务');

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: const SearchScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull, reason: '$name 出现布局溢出');
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('找到 ${state.searchResults.length} 项'), findsOneWidget);
    });
  }
}
