import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/device_tier.dart';
import '../core/haptics.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'day_planner_sheet.dart';
import 'kanban_board.dart';
import 'overview_panel.dart';
import 'projects_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'task_editor_sheet.dart';
import 'widgets/common.dart';

/// 概览面板底部弹层（手机/平板共用）。
/// [withHandle] 决定是否显示顶部拖拽把手，[showHeader] 决定是否保留面板自身标题。
void showOverviewSheet(
  BuildContext context, {
  required double heightFactor,
  required EdgeInsets padding,
  bool withHandle = false,
  bool showHeader = true,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => Container(
      height: MediaQuery.sizeOf(context).height * heightFactor,
      decoration: BoxDecoration(
        color: context.appBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          if (withHandle) ...[const SizedBox(height: 8), const SheetHandle()],
          Expanded(
            child: SingleChildScrollView(
              padding: padding,
              child: OverviewPanel(
                padding: EdgeInsets.zero,
                showHeader: showHeader,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 全局搜索入口：手机顶栏与平板顶栏共用，统一触觉反馈。
void openGlobalSearch(BuildContext context) {
  Haptics.soft();
  Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SearchScreen()));
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    _state.taskToOpen.addListener(_handleTaskOpen);
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleTaskOpen());
  }

  @override
  void dispose() {
    _state.taskToOpen.removeListener(_handleTaskOpen);
    super.dispose();
  }

  void _handleTaskOpen() {
    final id = _state.taskToOpen.value;
    if (id == null || !mounted) return;
    _state.taskToOpen.value = null;
    for (final task in _state.tasks) {
      if (task.id == id) {
        showTaskEditor(context, task: task);
        return;
      }
    }
  }

  void _newTask() {
    Haptics.soft();
    showTaskEditor(context, initialProjectId: _state.selectedProjectId);
  }

  @override
  Widget build(BuildContext context) {
    final tier = deviceTierOf(context);
    return Scaffold(
      backgroundColor: context.appBg,
      floatingActionButton: tier.isPhone
          ? FloatingActionButton.extended(
              onPressed: _newTask,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('新建任务'),
            )
          : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final t = deviceTierOfConstraints(constraints);
            if (t == DeviceTier.tabletLandscape) {
              return _wideLayout(context);
            }
            if (t == DeviceTier.tabletPortrait) {
              return _mediumLayout(context);
            }
            return _phoneLayout(context, tier: t);
          },
        ),
      ),
    );
  }

  Widget _phoneLayout(BuildContext context, {required DeviceTier tier}) {
    // 横屏手机：顶部 FilterBar 换成更紧凑的单行，利用横向空间把侧栏提示简化掉。
    final compact = tier == DeviceTier.phoneLandscape;
    return Column(
      children: [
        _PhoneHeader(onNewTask: _newTask),
        const _ProjectFilterBar(),
        if (!compact)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
            child: Row(
              children: [
                Text(
                  '${context.watch<AppState>().visibleTaskCount} 项任务',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '点卡片右下角推进状态',
                    textAlign: TextAlign.end,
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
        Expanded(child: const KanbanBoard(threeColumn: false)),
      ],
    );
  }

  Widget _mediumLayout(BuildContext context) {
    // 窄平板（宽 < 900）侧栏收窄到 180px，给看板多挤出空间。
    final w = MediaQuery.sizeOf(context).width;
    final railWidth = w < 900 ? 180.0 : 214.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: railWidth, child: _SideRail()),
        Container(width: 1, color: context.lineColor),
        Expanded(
          child: Column(
            children: [
              _TabletHeader(onNewTask: _newTask, showOverviewAction: true),
              const Expanded(
                child: KanbanBoard(
                  threeColumn: true,
                  padding: EdgeInsets.fromLTRB(16, 2, 16, 16),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _wideLayout(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(width: 244, child: _SideRail()),
        Container(width: 1, color: context.lineColor),
        Expanded(
          child: Column(
            children: [
              _TabletHeader(onNewTask: _newTask, showOverviewAction: false),
              const Expanded(
                child: KanbanBoard(
                  threeColumn: true,
                  padding: EdgeInsets.fromLTRB(24, 2, 24, 16),
                ),
              ),
            ],
          ),
        ),
        Container(width: 1, color: context.lineColor),
        const SizedBox(width: 320, child: OverviewPanel()),
      ],
    );
  }
}

class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.onNewTask});

  final VoidCallback onNewTask;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    // 标题由状态层统一推导（viewTitle），手机/平板两边保持一致。
    final title = state.viewTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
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
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.textTheme.titleLarge,
                ),
              ],
            ),
          ),
          _HeaderIcon(
            icon: Icons.search_rounded,
            tooltip: '搜索任务',
            onTap: () => openGlobalSearch(context),
          ),
          const SizedBox(width: 4),
          if (state.settings.dayPlanner) ...[
            _PlannerHeaderIcon(),
            const SizedBox(width: 4),
          ],
          _HeaderIcon(
            icon: Icons.donut_large_rounded,
            tooltip: '今日概览',
            onTap: () => showOverviewSheet(
              context,
              heightFactor: 0.8,
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              withHandle: true,
              showHeader: false,
            ),
          ),
          const SizedBox(width: 4),
          _HeaderIcon(
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '新建任务',
            onPressed: onNewTask,
            style: IconButton.styleFrom(
              backgroundColor: context.accentColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(38, 38),
            ),
            icon: const Icon(Icons.add_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      style: IconButton.styleFrom(
        backgroundColor: context.cardBg,
        foregroundColor: context.textPrimary,
        side: BorderSide(color: context.lineColor),
        minimumSize: const Size(38, 38),
      ),
      icon: Icon(icon, size: 19),
    );
  }
}

/// 排期建议入口按钮：手机 38x38，平板 42x42。
/// 每天第一次打开时右上角闪一个小红点（Badge），点一下弹 BottomSheet + 自动消红点。
class _PlannerHeaderIcon extends StatelessWidget {
  const _PlannerHeaderIcon({this.isTablet = false});
  final bool isTablet;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final showPulse = state.showPlannerPulse;
    final size = isTablet ? 42.0 : 38.0;

    return Badge(
      label: showPulse ? const Text('新') : null,
      isLabelVisible: showPulse,
      backgroundColor: AppColors.high,
      offset: const Offset(6, -4),
      child: IconButton(
        tooltip: '今日建议',
        onPressed: () {
          Haptics.soft();
          showDayPlannerSheet(context);
        },
        style: IconButton.styleFrom(
          backgroundColor: context.cardBg,
          foregroundColor: context.textPrimary,
          side: BorderSide(color: context.lineColor),
          minimumSize: Size(size, size),
        ),
        icon: const Icon(Icons.tips_and_updates_rounded, size: 19),
      ),
    );
  }
}

class _ProjectFilterBar extends StatelessWidget {
  const _ProjectFilterBar();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final projects = state.sortedProjects;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          // 「今日」「全部」固定前置，不参与项目拖拽。
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 「今日」独立 toggle；与项目叠加时同时亮。
                _FilterChip(
                  label: '今日',
                  count: state.todayViewCount,
                  selected: state.showTodayOnly,
                  onTap: () {
                    Haptics.soft();
                    state.selectShowTodayOnly(!state.showTodayOnly);
                  },
                ),
                // 「全部」只在 showTodayOnly=false 且无项目过滤时亮——和「今日」互斥。
                _FilterChip(
                  label: '全部',
                  count: state.tasks.length,
                  selected: state.allTasksSelected,
                  onTap: () {
                    Haptics.soft();
                    state.selectProject(
                      null,
                    ); // selectProject(null) 同时清 showTodayOnly
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // 固定筛选项与可拖拽项目 chips 之间的视觉分隔线。
          Container(width: 1, height: 16, color: context.lineColor),
          const SizedBox(width: 10),
          // 项目筛选 chips：长按左右拖动重排优先级，顺序即时落库。
          Expanded(
            child: projects.isEmpty
                ? const SizedBox.shrink()
                : ReorderableListView(
                    scrollDirection: Axis.horizontal,
                    buildDefaultDragHandles: false,
                    padding: EdgeInsets.zero,
                    onReorderItem: (oldIndex, newIndex) {
                      Haptics.tick();
                      state.reorderProjects(oldIndex, newIndex);
                    },
                    proxyDecorator: (child, index, animation) =>
                        AnimatedBuilder(
                      animation: animation,
                      builder: (_, child) => Transform.scale(
                        scale: 1.04,
                        child: Opacity(
                          opacity: animation.value.clamp(0.4, 1.0),
                          child: child,
                        ),
                      ),
                      child: child,
                    ),
                    children: [
                      for (var i = 0; i < projects.length; i++)
                        Padding(
                          key: ValueKey('project-chip-${projects[i].id}'),
                          padding: const EdgeInsets.only(right: 8),
                          child: ReorderableDelayedDragStartListener(
                            index: i,
                            child: _FilterChip(
                              label: projects[i].name,
                              count: state.taskCountOfProject(projects[i].id),
                              color: projects[i].color,
                              // 项目和今日可叠加，selected 只看项目维度。
                              selected:
                                  state.selectedProjectId == projects[i].id,
                              onTap: () {
                                Haptics.soft();
                                state.toggleProject(projects[i].id);
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          // 「管理项目」固定在右侧，不随项目数量变化而滚出屏幕。
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: IconButton.filledTonal(
              tooltip: '管理项目',
              onPressed: () {
                Haptics.soft();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ProjectsScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.tune_rounded, size: 18),
              style: IconButton.styleFrom(
                minimumSize: const Size(38, 38),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    this.count,
    this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int? count;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? context.accentSurface : context.cardBg,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? Colors.transparent : context.lineColor,
              ),
            ),
            child: Row(
              children: [
                if (color != null) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? context.accentColor : context.textPrimary,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabletHeader extends StatelessWidget {
  const _TabletHeader({
    required this.onNewTask,
    required this.showOverviewAction,
  });

  final VoidCallback onNewTask;
  final bool showOverviewAction;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final title = state.viewTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${greeting(now)} · ${fullDate(now)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.textTheme.titleLarge,
                ),
              ],
            ),
          ),
          if (showOverviewAction)
            IconButton(
              tooltip: '今日概览',
              onPressed: () => showOverviewSheet(
                context,
                heightFactor: 0.78,
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              ),
              style: IconButton.styleFrom(
                backgroundColor: context.cardBg,
                side: BorderSide(color: context.lineColor),
                minimumSize: const Size(42, 42),
              ),
              icon: const Icon(Icons.donut_large_rounded, size: 19),
            ),
          if (showOverviewAction) const SizedBox(width: 8),
          IconButton(
            tooltip: '搜索任务',
            onPressed: () => openGlobalSearch(context),
            style: IconButton.styleFrom(
              backgroundColor: context.cardBg,
              side: BorderSide(color: context.lineColor),
              minimumSize: const Size(42, 42),
            ),
            icon: const Icon(Icons.search_rounded, size: 19),
          ),
          if (state.settings.dayPlanner) ...[
            _PlannerHeaderIcon(isTablet: true),
            const SizedBox(width: 8),
          ],
          FilledButton.icon(
            onPressed: onNewTask,
            icon: const Icon(Icons.add_rounded, size: 19),
            label: const Text('新建任务'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
          ),
        ],
      ),
    );
  }
}

class _SideRail extends StatelessWidget {
  const _SideRail();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 14, 10),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: context.accentColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 19,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '目标工作台',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '本地 · 隐私',
                      style: TextStyle(
                        fontSize: 10,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              _RailItem(
                icon: Icons.event_available_rounded,
                label: '今日任务',
                count: state.todayViewCount,
                selected: state.showTodayOnly,
                onTap: () {
                  Haptics.soft();
                  state.selectShowTodayOnly(!state.showTodayOnly);
                },
              ),
              _RailItem(
                icon: Icons.all_inbox_rounded,
                label: '全部任务',
                count: state.tasks.length,
                // 和 FilterBar 保持一致：「全部」只在非今日视图且无项目过滤时亮。
                selected: state.allTasksSelected,
                onTap: () {
                  Haptics.soft();
                  state.selectProject(null);
                },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 8, 4),
          child: Row(
            children: [
              Text(
                '项目',
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w600,
                  color: context.textSecondary,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '新建项目',
                onPressed: () => showProjectEditor(context),
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: Icon(Icons.add_rounded, color: context.textSecondary),
              ),
            ],
          ),
        ),
        Expanded(
          child: state.sortedProjects.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                  child: Text(
                    '还没有项目\n点右侧 + 创建一个',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.6,
                      color: context.textSecondary,
                    ),
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: state.sortedProjects.length,
                  itemBuilder: (context, index) {
                    final project = state.sortedProjects[index];
                    return _RailItem(
                      key: ValueKey(project.id),
                      icon: null,
                      dotColor: project.color,
                      label: project.name,
                      count: state.taskCountOfProject(project.id),
                      selected: state.selectedProjectId == project.id,
                      onTap: () {
                        Haptics.soft();
                        state.toggleProject(project.id);
                      },
                      onLongPress: () =>
                          showProjectEditor(context, project: project),
                    );
                  },
                  onReorderItem: (oldIndex, newIndex) {
                    Haptics.tick();
                    state.reorderProjects(oldIndex, newIndex);
                  },
                  proxyDecorator: (child, index, animation) => Material(
                    color: Colors.transparent,
                    child: AnimatedBuilder(
                      animation: animation,
                      builder: (_, child) {
                        return Transform.scale(
                          scale: 1.04,
                          child: Opacity(
                            opacity: animation.value,
                            child: child,
                          ),
                        );
                      },
                      child: child,
                    ),
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: context.cardBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: context.lineColor),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 13,
                      color: context.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '数据仅保存在本机',
                        style: TextStyle(
                          fontSize: 10,
                          color: context.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              _RailItem(
                icon: Icons.settings_outlined,
                label: '设置',
                selected: false,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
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

class _RailItem extends StatelessWidget {
  const _RailItem({
    super.key,
    this.icon,
    this.dotColor,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.onLongPress,
  });

  final IconData? icon;
  final Color? dotColor;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? context.accentSurface : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                if (icon != null)
                  Icon(
                    icon,
                    size: 17,
                    color: selected
                        ? context.accentColor
                        : context.textSecondary,
                  ),
                if (dotColor != null)
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected
                          ? context.accentColor
                          : context.textPrimary,
                    ),
                  ),
                ),
                if (count != null)
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
