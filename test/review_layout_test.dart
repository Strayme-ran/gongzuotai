import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/state/app_state.dart';

/// 复盘页排版：可见区块拖拽基于"当前渲染的 id 序列"，
/// 条件隐藏的区块（如无项目时）不参与重排、保持末尾相对顺序；
/// 用户可在「编辑」弹层中显隐卡片（reviewHidden 持久化）。
/// 4.4.0：新增「习惯热力图」「周对比」两卡，出厂默认隐藏（heatmap/trend_cmp
/// 自动进 reviewHidden），用户在「编辑」弹层打开后才展示；恢复默认 = 顺序复位
/// + 已有卡全显示 + 新卡回到默认隐藏。
void main() {
  setUpAll(sqfliteFfiInit);

  var dbSeq = 0;

  // 每个用例独立临时库：sqflite_common_ffi 对同 path 复用连接，
  // 内存库会被用例间状态污染，必须用唯一文件路径（含时间戳，防历史遗留文件）。
  Future<AppState> buildState() async {
    final path =
        '${Directory.systemTemp.path}/review_layout_${DateTime.now().microsecondsSinceEpoch}_${dbSeq++}.db';
    final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
    final state = AppState(database: db);
    await state.init();
    return state;
  }

  const defaultOrder = [
    'task_rate',
    'habit_rate',
    'habit_duration',
    'streak',
    'heatmap',
    'project',
    'chart',
    'trend_cmp',
    'summary',
  ];

  test('默认顺序：9 卡完整序列（含新增 heatmap / trend_cmp）', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    expect(state.reviewOrder, defaultOrder);
  });

  test('新增卡出厂默认隐藏，旧卡默认展示；打开后可见且持久', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 出厂默认：heatmap / trend_cmp 隐藏，其余 7 卡展示。
    expect(state.isReviewSectionVisible('heatmap'), isFalse);
    expect(state.isReviewSectionVisible('trend_cmp'), isFalse);
    expect(state.isReviewSectionVisible('task_rate'), isTrue);
    expect(state.isReviewSectionVisible('summary'), isTrue);
    // 隐藏不影响顺序存储（位置保留，打开后原位出现）。
    expect(state.reviewOrder, defaultOrder);

    // 用户在「编辑」弹层打开新卡 → 立即可见并落库。
    await state.setReviewSectionVisible('heatmap', true);
    expect(state.isReviewSectionVisible('heatmap'), isTrue);
    expect(state.reviewOrder, defaultOrder);

    // 再次关闭 → 回到隐藏。
    await state.setReviewSectionVisible('heatmap', false);
    expect(state.isReviewSectionVisible('heatmap'), isFalse);
  });

  test('老版本 dual_ring 顺序自动原位展开为 task_rate + habit_rate', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 模拟 4.2.0 老用户存的顺序：dual_ring 排在前面。
    await state.setReviewOrder(['dual_ring', 'project', 'chart', 'summary']);
    // 其余默认区块（habit_duration / streak / heatmap / trend_cmp）自动补到末尾，
    // dual_ring 原位展开为 task_rate + habit_rate。
    expect(
      state.reviewOrder,
      [
        'task_rate',
        'habit_rate',
        'project',
        'chart',
        'summary',
        'habit_duration',
        'streak',
        'heatmap',
        'trend_cmp',
      ],
    );
  });

  test('无项目时拖拽可见区块，隐藏的项目区块保持末尾', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 无任何项目 → project 区块在屏幕上被条件隐藏。
    // 可见序列 = 默认序去掉 project。
    const visibleDefault = [
      'task_rate',
      'habit_rate',
      'habit_duration',
      'streak',
      'heatmap',
      'chart',
      'trend_cmp',
      'summary',
    ];
    // 把可见最后一项（summary）拖到第 0 位。
    await state.reorderReview(7, 0, visibleDefault);

    // 可见区块按新顺序，隐藏的 project 追加在末尾（不干扰可见排序）。
    expect(
      state.reviewOrder,
      [
        'summary',
        'task_rate',
        'habit_rate',
        'habit_duration',
        'streak',
        'heatmap',
        'chart',
        'trend_cmp',
        'project',
      ],
    );
  });

  test('全可见时拖拽与旧逻辑一致', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 模拟全部区块可见（visibleIds = reviewOrder 全量）。
    final visible = List.of(state.reviewOrder);
    await state.reorderReview(1, 3, visible);

    expect(
      state.reviewOrder,
      [
        'task_rate',
        'habit_duration',
        'streak',
        'habit_rate',
        'heatmap',
        'project',
        'chart',
        'trend_cmp',
        'summary',
      ],
    );
  });

  test('隐藏卡片后 reviewOrder 保留其位置，不参与渲染', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.setReviewSectionVisible('chart', false);
    expect(state.isReviewSectionVisible('chart'), isFalse);
    expect(state.isReviewSectionVisible('task_rate'), isTrue);
    // 隐藏只影响显隐，不影响顺序存储。
    expect(state.reviewOrder, containsAll(defaultOrder));

    await state.setReviewSectionVisible('chart', true);
    expect(state.isReviewSectionVisible('chart'), isTrue);
  });

  test('恢复默认复盘排版：顺序复位、旧卡全显示、新卡回出厂隐藏', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 用户手动打开过新卡，又隐藏了一张旧卡，还重排过。
    await state.setReviewSectionVisible('summary', false);
    await state.setReviewSectionVisible('heatmap', true);
    await state.reorderReview(0, 2, defaultOrder);
    await state.resetReviewLayout();

    expect(state.reviewOrder, defaultOrder);
    // 旧卡全部恢复显示；出厂默认隐藏的新卡恢复隐藏。
    expect(state.isReviewSectionVisible('summary'), isTrue);
    expect(state.isReviewSectionVisible('heatmap'), isFalse);
    expect(state.isReviewSectionVisible('trend_cmp'), isFalse);
  });
}
