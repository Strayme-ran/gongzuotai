import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/app_settings.dart';
import 'package:gongzuotai/data/models/dashboard_layout.dart';
import 'package:gongzuotai/state/app_state.dart';

/// 全局工作台排版：默认顺序、长按拖拽排序、模块显隐、恢复默认，全部落库到设置。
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

  test('未自定义时可见模块为默认顺序', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    expect(
      state.dashboardVisibleSections.map((s) => s.id),
      DashboardLayout.defaultOrder,
    );
  });

  test('拖拽排序持久化：重排后顺序落库，重载设置后保持一致', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    // 把「习惯打卡」从第 4 位拖到第 2 位（overview 之后）。
    await state.reorderDashboard(3, 1);

    expect(
      state.dashboardVisibleSections.map((s) => s.id),
      ['overview', 'habits', 'planner', 'today_tasks', 'projects', 'review'],
    );

    // 重载设置验证持久化。
    final settings = await state.db.loadAppSettings();
    expect(settings.dashboardOrder, isNotEmpty);
    expect(
      settings.dashboardOrder.take(2),
      ['overview', 'habits'],
    );
  });

  test('模块显隐：隐藏后从可见列表移除并持久化，重新显示恢复', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.setDashboardSectionVisible('projects', false);
    expect(state.isDashboardSectionVisible('projects'), isFalse);
    expect(
      state.dashboardVisibleSections.map((s) => s.id),
      isNot(contains('projects')),
    );

    final settings = await state.db.loadAppSettings();
    expect(settings.dashboardHidden, contains('projects'));

    await state.setDashboardSectionVisible('projects', true);
    expect(state.isDashboardSectionVisible('projects'), isTrue);
    expect(
      state.dashboardVisibleSections.map((s) => s.id),
      contains('projects'),
    );
  });

  test('恢复默认排版：清空自定义顺序与隐藏列表', () async {
    final state = await buildState();
    addTearDown(state.dispose);

    await state.reorderDashboard(0, 4);
    await state.setDashboardSectionVisible('review', false);
    await state.resetDashboardLayout();

    expect(state.settings.dashboardOrder, DashboardLayout.defaultOrder);
    expect(state.settings.dashboardHidden, isEmpty);
    expect(
      state.dashboardVisibleSections.map((s) => s.id),
      DashboardLayout.defaultOrder,
    );
  });

  test('设置 JSON 往返：损坏的数组字段按空处理，不影响其余设置', () {
    const json =
        '{"seeded":true,"dashboard_order":"[\\"overview\\",\\"projects\\"]",'
        '"dashboard_hidden":"not-a-json"}';
    final settings = AppSettings.decode(json);
    expect(settings.seeded, isTrue);
    expect(settings.dashboardOrder, ['overview', 'projects']);
    expect(settings.dashboardHidden, isEmpty);

    final roundTrip = AppSettings.decode(settings.encode());
    expect(roundTrip.dashboardOrder, ['overview', 'projects']);
    expect(roundTrip.dashboardHidden, isEmpty);
  });
}
