import 'package:flutter/material.dart';

/// 全局工作台首页的模块定义：每个模块是一张可长按拖拽排序的卡片。
///
/// [id] 是持久化键（落库到 settings 的 dashboard_order / dashboard_hidden），
/// [title] / [icon] 仅供 UI 展示。新增模块时在 [DashboardLayout.all] 里登记即可，
/// 老用户的排版会通过「默认顺序 + 未知 id 过滤」自动兼容。
class DashboardSection {
  const DashboardSection({
    required this.id,
    required this.title,
    required this.icon,
  });

  final String id;
  final String title;
  final IconData icon;
}

/// 全部工作台模块与默认排版顺序。
class DashboardLayout {
  DashboardLayout._();

  static const overview = DashboardSection(
    id: 'overview',
    title: '今日概览',
    icon: Icons.donut_large_rounded,
  );

  static const planner = DashboardSection(
    id: 'planner',
    title: '今日建议',
    icon: Icons.tips_and_updates_rounded,
  );

  static const todayTasks = DashboardSection(
    id: 'today_tasks',
    title: '今日任务',
    icon: Icons.event_available_rounded,
  );

  static const habits = DashboardSection(
    id: 'habits',
    title: '习惯打卡',
    icon: Icons.local_fire_department_rounded,
  );

  static const projects = DashboardSection(
    id: 'projects',
    title: '项目进度',
    icon: Icons.folder_copy_rounded,
  );

  static const review = DashboardSection(
    id: 'review',
    title: '周复盘',
    icon: Icons.insights_rounded,
  );

  /// 全部模块，数组顺序即默认排版顺序。
  /// 工作台只承担「功能开关 + 极简总览」：密集数据统一进每周复盘页。
  static const all = <DashboardSection>[
    overview,
    planner,
    todayTasks,
    habits,
    projects,
    review,
  ];

  /// 默认排版顺序的 id 列表（持久化用）。
  static const defaultOrder = <String>[
    'overview',
    'planner',
    'today_tasks',
    'habits',
    'projects',
    'review',
  ];

  /// 按 id 取模块定义；未知 id 回退到第一个模块（状态层会先过滤掉未知 id）。
  static DashboardSection sectionOf(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);
}
