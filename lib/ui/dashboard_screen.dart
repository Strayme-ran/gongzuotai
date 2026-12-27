import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/device_tier.dart';
import '../core/haptics.dart';
import '../data/models/dashboard_layout.dart';
import '../data/models/task_item.dart';
import '../services/day_planner.dart';
import '../state/app_state.dart';
import 'habit_screen.dart';
import 'home_shell.dart';
import 'projects_screen.dart';
import 'task_editor_sheet.dart';
import 'weekly_review_screen.dart';
import 'widgets/common.dart';

/// 全局工作台首页：习惯、任务、项目、看板、复盘等模块全部做成卡片，
/// 长按卡片标题即可拖动排序，顺序与显隐持久化到本地设置。
///
/// - 手机：作为底部导航第一个 Tab（工作台）
/// - 平板：作为根首页，卡片居中限宽；完整看板/习惯/复盘页从卡片点入
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  void _newTask(BuildContext context) {
    Haptics.soft();
    showTaskEditor(context);
  }

  /// 打开完整任务看板：手机切到「任务」Tab；平板推带返回键的看板页。
  void _openBoard(BuildContext context) {
    Haptics.soft();
    final state = context.read<AppState>();
    if (deviceTierOf(context).isTablet) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const _BoardPage()),
      );
    } else {
      state.shortcutRequest.value = 'board';
    }
  }

  void _openHabits(BuildContext context) {
    Haptics.soft();
    final state = context.read<AppState>();
    if (deviceTierOf(context).isTablet) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const _SimplePage(title: '习惯', child: HabitScreen()),
        ),
      );
    } else {
      state.shortcutRequest.value = 'habits';
    }
  }

  void _openReview(BuildContext context) {
    Haptics.soft();
    final state = context.read<AppState>();
    if (deviceTierOf(context).isTablet) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const _SimplePage(
            title: '周复盘',
            child: WeeklyReviewScreen(),
          ),
        ),
      );
    } else {
      state.shortcutRequest.value = 'review';
    }
  }

  void _openProjects(BuildContext context) {
    Haptics.soft();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ProjectsScreen()),
    );
  }

  Widget? _headerActionFor(BuildContext context, DashboardSection section) {
    Widget button(String label, VoidCallback onTap) => TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 30),
            textStyle: const TextStyle(fontSize: 11.5),
          ),
          child: Text(label),
        );
    switch (section.id) {
      case 'today_tasks':
        return button('看板', () => _openBoard(context));
      case 'habits':
        return button('全部', () => _openHabits(context));
      case 'projects':
        return button('管理', () => _openProjects(context));
      case 'review':
        return button('详情', () => _openReview(context));
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final sections = state.dashboardVisibleSections;

    return Scaffold(
      backgroundColor: context.appBg,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _newTask(context),
        icon: const Icon(Icons.add_rounded, size: 20),
        label: const Text('新建任务'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DashboardHeader(
                  onEditLayout: () => _openLayoutEditor(context),
                ),
                if (sections.isEmpty)
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.dashboard_customize_rounded,
                            size: 40,
                            color: context.textSecondary.withValues(alpha: 0.5),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '所有模块都已隐藏',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: context.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '点右上角排版按钮重新显示',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: ReorderableListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                      buildDefaultDragHandles: false,
                      itemCount: sections.length,
                      onReorderItem: (oldIndex, newIndex) {
                        Haptics.tick();
                        state.reorderDashboard(oldIndex, newIndex);
                      },
                      proxyDecorator: _proxyDecorator,
                      itemBuilder: (context, index) {
                        final section = sections[index];
                        // 整卡（含内容区）都可长按拖拽：与复盘页交互一致，
                        // 避免"只能拖标题栏、长按内容区没反应"。
                        return Padding(
                          key: ValueKey(section.id),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ReorderableDelayedDragStartListener(
                            index: index,
                            child: _CardHost(
                              section: section,
                              trailing: _headerActionFor(context, section),
                              child: _bodyFor(context, section),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _proxyDecorator(Widget child, int index, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      builder: (_, child) => Transform.scale(
        scale: 1.03,
        child: Opacity(opacity: animation.value, child: child),
      ),
      child: child,
    );
  }

  Widget _bodyFor(BuildContext context, DashboardSection section) {
    switch (section.id) {
      case 'overview':
        return _OverviewBody();
      case 'planner':
        return _PlannerBody();
      case 'today_tasks':
        return _TodayTasksBody(onMore: () => _openBoard(context));
      case 'habits':
        return _HabitsBody(onMore: () => _openHabits(context));
      case 'projects':
        return _ProjectsBody(onManage: () => _openProjects(context));
      case 'review':
        return _ReviewBody(onOpen: () => _openReview(context));
    }
    return const SizedBox.shrink();
  }

  void _openLayoutEditor(BuildContext context) {
    Haptics.soft();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _LayoutEditorSheet(),
    );
  }
}

// ------------------------------------------------------------------ 卡片外壳

class _CardHost extends StatelessWidget {
  const _CardHost({
    required this.section,
    this.trailing,
    required this.child,
  });

  final DashboardSection section;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.lineColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题栏（整卡拖拽由外层 ReorderableDelayedDragStartListener 提供）。
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 6),
            child: Row(
              children: [
                Icon(section.icon, size: 16, color: context.accentColor),
                const SizedBox(width: 7),
                Text(
                  section.title,
                  style: context.theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                ?trailing,
                const SizedBox(width: 2),
                Icon(
                  Icons.drag_indicator_rounded,
                  size: 18,
                  color: context.textSecondary.withValues(alpha: 0.55),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
            child: child,
          ),
        ],
      ),
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({required this.onEditLayout});

  final VoidCallback onEditLayout;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${greeting(now)} · ${monthDay(now)} ${weekdayZh(now)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '工作台',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.theme.textTheme.headlineMedium,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '排版设置',
                onPressed: onEditLayout,
                style: IconButton.styleFrom(
                  backgroundColor: context.cardBg,
                  foregroundColor: context.textPrimary,
                  side: BorderSide(color: context.lineColor),
                  minimumSize: const Size(38, 38),
                ),
                icon: const Icon(Icons.dashboard_customize_rounded, size: 19),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
          child: Row(
            children: [
              Icon(
                Icons.drag_indicator_rounded,
                size: 13,
                color: context.textSecondary,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '长按卡片标题拖动排序 · 右上角排版可显隐模块',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: context.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ 卡片内容

class _OverviewBody extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final rate = state.todayRate;
    final noDueToday = state.todayDueTotal == 0;
    return Row(
      children: [
        ProgressRing(
          value: rate,
          size: 84,
          stroke: 8,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                percentLabel(rate),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              Text(
                '完成率',
                style: TextStyle(fontSize: 9.5, color: context.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                noDueToday ? '整体完成' : '今日到期完成',
                style: TextStyle(fontSize: 11.5, color: context.textSecondary),
              ),
              const SizedBox(height: 2),
              Text(
                noDueToday
                    ? '${state.doneCount} / ${state.tasks.length}'
                    : '${state.todayDueDone} / ${state.todayDueTotal}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '今日已完成 ${state.todayCompletedCount} 项',
                style: TextStyle(fontSize: 11.5, color: context.accentColor),
              ),
              if (state.overdueCount > 0) ...[
                const SizedBox(height: 3),
                Text(
                  '${state.overdueCount} 项已逾期',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PlannerBody extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = DayPlanner.suggestDetailed(state, limit: 3);
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          '暂时没有需要建议的任务，先建一个带截止日期的任务吧',
          style: TextStyle(fontSize: 12, color: context.textSecondary),
        ),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < items.length; i++)
          _PlannerRow(rank: i + 1, scored: items[i]),
      ],
    );
  }
}

class _PlannerRow extends StatelessWidget {
  const _PlannerRow({required this.rank, required this.scored});

  final int rank;
  final ScoredTask scored;

  @override
  Widget build(BuildContext context) {
    final task = scored.task;
    final overdue = scored.overdueDays > 0;
    final parts = <String>[
      if (overdue) '逾期 ${scored.overdueDays} 天',
      if (task.dueAt != null) dueLabel(task.dueAt),
      '${task.priority.label}优先级',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: rank == 1
                  ? AppColors.high.withValues(alpha: 0.13)
                  : context.subtleBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$rank',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: rank == 1 ? AppColors.high : context.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  parts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: context.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              Haptics.grab();
              await context.read<AppState>().moveTask(task, TaskStatus.doing);
              if (context.mounted) Haptics.success();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: context.accentColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.play_arrow_rounded, size: 14, color: Colors.white),
                  SizedBox(width: 2),
                  Text(
                    '开始',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayTasksBody extends StatelessWidget {
  const _TodayTasksBody({required this.onMore});

  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final due = [
      for (final t in state.tasks)
        if (t.dueAt != null && sameDay(t.dueAt!, now)) t,
    ];
    // 工作台只做极简总览：一行数字，点击整卡进任务看板。
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.event_available_rounded,
              size: 16,
              color: context.accentColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                due.isEmpty
                    ? '今天没有到期任务'
                    : '今日到期 ${due.length} 项 · 已完成 ${state.todayCompletedCount} 项',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(onPressed: onMore, child: const Text('看板')),
          ],
        ),
      ),
    );
  }
}

class _HabitsBody extends StatelessWidget {
  const _HabitsBody({required this.onMore});

  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final habits = [
      for (final h in state.sortedHabits)
        if (!h.archived) h,
    ];
    if (habits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '还没有习惯，去习惯页建一个吧',
                style: TextStyle(fontSize: 12, color: context.textSecondary),
              ),
            ),
            TextButton(onPressed: onMore, child: const Text('去创建')),
          ],
        ),
      );
    }
    final doneToday =
        habits.where((h) => state.habitCompletedToday(h)).length;
    final rate = state.thisWeekHabitRate();
    // 工作台只做极简总览：一行数字，点击整卡进习惯页。
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Icon(
              Icons.local_fire_department_rounded,
              size: 16,
              color: context.accentColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${habits.length} 个习惯 · 今日完成 $doneToday 个 · 本周 ${(rate * 100).round()}%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(onPressed: onMore, child: const Text('全部')),
          ],
        ),
      ),
    );
  }
}

class _ProjectsBody extends StatelessWidget {
  const _ProjectsBody({required this.onManage});

  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final progresses = state.projectProgresses;
    if (progresses.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '还没有项目，去项目管理里建一个',
                style: TextStyle(fontSize: 12, color: context.textSecondary),
              ),
            ),
            TextButton(onPressed: onManage, child: const Text('管理')),
          ],
        ),
      );
    }
    return Column(
      children: [
        for (final p in progresses.take(5))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: p.project.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        p.project.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      '${p.done}/${p.total}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                MiniBar(value: p.ratio, color: p.project.color),
              ],
            ),
          ),
      ],
    );
  }
}

class _ReviewBody extends StatelessWidget {
  const _ReviewBody({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final digest = state.weekDigest;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              digest.headline,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Text(
              '${digest.trendText} · ${digest.suggestion}',
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: context.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 排版设置弹层

class _LayoutEditorSheet extends StatelessWidget {
  const _LayoutEditorSheet();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Material(
      color: context.appBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
            child: Row(
              children: [
                const Text(
                  '工作台排版',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    await state.resetDashboardLayout();
                    if (context.mounted) {
                      Haptics.soft();
                      showToast(context, '已恢复默认排版');
                    }
                  },
                  child: const Text('恢复默认'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
              children: [
                Text(
                  '长按首页卡片标题可拖动排序；这里控制每个模块是否显示。',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                for (final section in DashboardLayout.all)
                  SwitchListTile(
                    value: state.isDashboardSectionVisible(section.id),
                    onChanged: (v) =>
                        state.setDashboardSectionVisible(section.id, v),
                    secondary: Icon(
                      section.icon,
                      size: 20,
                      color: context.accentColor,
                    ),
                    title: Text(
                      section.title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                  ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 平板跳转包装页

/// 平板端从工作台进入完整任务看板时，包一层带返回键的 Scaffold。
class _BoardPage extends StatelessWidget {
  const _BoardPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(title: const Text('任务看板')),
      body: const HomeShell(),
    );
  }
}

/// 平板端从工作台进入习惯 / 复盘页时的通用包装。
class _SimplePage extends StatelessWidget {
  const _SimplePage({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(title: Text(title)),
      body: child,
    );
  }
}
