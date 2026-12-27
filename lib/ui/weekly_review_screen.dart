import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/device_tier.dart';
import '../core/haptics.dart';
import '../data/models/habit.dart';
import '../state/app_state.dart';
import 'weekly_history_screen.dart';
import 'widgets/common.dart';
import 'widgets/week_bar_chart.dart';

/// 每周复盘看板：图表 + 一键总结（自绘 CustomPaint，零依赖）。
/// 平板自动切为左右布局：左侧图表 + 进度，右侧一键总结。
class WeeklyReviewScreen extends StatefulWidget {
  const WeeklyReviewScreen({super.key});

  @override
  State<WeeklyReviewScreen> createState() => _WeeklyReviewScreenState();
}

class _WeeklyReviewScreenState extends State<WeeklyReviewScreen> {
  @override
  void initState() {
    super.initState();
    // 打开复盘页时补写上一周快照：已有则直接返回，天然幂等。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<AppState>().ensurePreviousWeekSnapshot();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final taskStats = state.thisWeekTaskStats();
    final habitRate = state.thisWeekHabitRate();
    final projects = state.projectProgresses;
    final range = weekRange(DateTime.now());
    final tier = deviceTierOf(context);
    final isTablet = tier.isTablet;

    if (isTablet) {
      return _buildTablet(
        context,
        taskStats: taskStats,
        habitRate: habitRate,
        projects: projects,
        range: range,
      );
    }
    return _buildPhone(
      context,
      taskStats: taskStats,
      habitRate: habitRate,
      projects: projects,
      range: range,
    );
  }

  Widget _buildPhone(
    BuildContext context, {
    required ({int done, int total, int overdue, double rate}) taskStats,
    required double habitRate,
    required List projects,
    required ({DateTime start, DateTime end}) range,
  }) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _headerRow(context, range),
            _dragHintRow(context),
            Expanded(
              child: Builder(builder: (context) {
                final ordered = _orderedBlocks(
                  context,
                  taskStats: taskStats,
                  habitRate: habitRate,
                  projects: projects,
                  includeSummary: true,
                );
                return _reviewReorderList(
                  context,
                  ids: ordered.ids,
                  blocks: ordered.blocks,
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTablet(
    BuildContext context, {
    required ({int done, int total, int overdue, double rate}) taskStats,
    required double habitRate,
    required List projects,
    required ({DateTime start, DateTime end}) range,
  }) {
    // 平板 side-by-side：左列四区块可拖拽排序，右侧一键总结固定（分栏设计）。
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _headerRow(context, range),
                  Expanded(
                    child: Builder(builder: (context) {
                      final ordered = _orderedBlocks(
                        context,
                        taskStats: taskStats,
                        habitRate: habitRate,
                        projects: projects,
                        includeSummary: false,
                      );
                      return _reviewReorderList(
                        context,
                        ids: ordered.ids,
                        blocks: ordered.blocks,
                      );
                    }),
                  ),
                ],
              ),
            ),
            Container(width: 1, color: context.lineColor),
            SizedBox(
              width: 360,
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        '每周复盘',
                        style: context.theme.textTheme.headlineMedium,
                      ),
                    ),
                  ),
                  const SliverPadding(
                    padding: EdgeInsets.fromLTRB(20, 4, 20, 20),
                    sliver: SliverToBoxAdapter(child: _SummaryCard()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 复盘页可拖区块列表：按用户保存的顺序排列，隐藏的空区块（如无项目时）
  /// 不占位，拖拽只作用于可见区块。返回可见区块 id 序列与卡片列表，
  /// 让拖拽排序始终基于"屏幕上真实渲染的区块"（避免隐藏区块造成索引错位）。
  ({List<String> ids, List<Widget> blocks}) _orderedBlocks(
    BuildContext context, {
    required ({int done, int total, int overdue, double rate}) taskStats,
    required double habitRate,
    required List projects,
    required bool includeSummary,
  }) {
    final state = context.watch<AppState>();
    final habitCounts = state.thisWeekHabitCounts();
    final activeHabitCount = state.habits.where((h) => !h.archived).length;
    final cards = <String, Widget>{
      'task_rate': _rateCard(
        context,
        title: '任务完成率',
        color: context.accentColor,
        ringValue: taskStats.rate,
        stats: [
          ('${taskStats.done} / ${taskStats.total}', 16.0, FontWeight.w700),
          ('逾期 ${taskStats.overdue}', 11.0, FontWeight.w400),
        ],
        subtitleColor: taskStats.overdue > 0
            ? AppColors.danger
            : context.textSecondary,
      ),
      'habit_rate': _rateCard(
        context,
        title: '习惯完成率',
        color: AppColors.success,
        ringValue: habitRate,
        stats: [
          ('${habitCounts.done} / ${habitCounts.target} 次', 16.0, FontWeight.w700),
          ('$activeHabitCount 个习惯', 11.0, FontWeight.w400),
        ],
        subtitleColor: context.textSecondary,
      ),
      // 习惯时长：只有启用了计时器的习惯才显示（数据异步加载在卡内完成）。
      if (state.habits.any((h) => !h.archived && h.hasTimer))
        'habit_duration': const _HabitDurationCard(),
      // 连击统计：只有每日频次的习惯才显示（连击是日频概念）。
      if (state.habits
          .any((h) => !h.archived && h.frequency == HabitFrequency.daily))
        'streak': const _StreakCard(),
      // 习惯热力图：有未归档习惯即显示；出厂默认隐藏，用户在「编辑」弹层打开。
      if (state.habits.any((h) => !h.archived))
        'heatmap': const _HeatmapCard(),
      if (projects.isNotEmpty) 'project': _projectCard(context, projects),
      'chart': _chartCard(context),
      'trend_cmp': const _TrendCompareCard(),
      if (includeSummary) 'summary': const _SummaryCard(),
    };
    final ids = <String>[];
    final blocks = <Widget>[];
    for (final id in state.reviewOrder) {
      // 用户可在「编辑」弹层中隐藏某张卡；条件缺失的卡（无项目/无计时等）不占位。
      if (cards.containsKey(id) && state.isReviewSectionVisible(id)) {
        ids.add(id);
        blocks.add(_ReviewBlock(key: ValueKey(id), child: cards[id]!));
      }
    }
    return (ids: ids, blocks: blocks);
  }

  Widget _reviewReorderList(
    BuildContext context, {
    required List<String> ids,
    required List<Widget> blocks,
  }) {
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
      buildDefaultDragHandles: false,
      itemCount: blocks.length,
      onReorderItem: (oldIndex, newIndex) {
        Haptics.tick();
        context.read<AppState>().reorderReview(oldIndex, newIndex, ids);
      },
      proxyDecorator: (child, index, animation) => AnimatedBuilder(
        animation: animation,
        builder: (_, child) => Transform.scale(
          scale: 1.02,
          child: Opacity(opacity: animation.value, child: child),
        ),
        child: child,
      ),
      itemBuilder: (context, index) {
        return Padding(
          key: blocks[index].key,
          padding: const EdgeInsets.only(bottom: 12),
          child: ReorderableDelayedDragStartListener(
            index: index,
            child: blocks[index],
          ),
        );
      },
    );
  }

  Widget _dragHintRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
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
              '长按卡片可拖动排序 · 右上角「编辑」可显隐卡片',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: context.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _headerRow(
    BuildContext context,
    ({DateTime start, DateTime end}) range,
  ) {
    return Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('每周复盘', style: context.theme.textTheme.headlineMedium),
                  const SizedBox(height: 4),
                  Text(
                    '${weekdayZh(range.start)} ${monthDay(range.start)} - ${weekdayZh(range.end)} ${monthDay(range.end)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: () {
                Haptics.tick();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WeeklyHistoryScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.history_rounded, size: 16),
              label: const Text('历史'),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () {
                Haptics.tick();
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const _ReviewLayoutEditorSheet(),
                );
              },
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: const Text('编辑'),
            ),
          ],
        ),
    );
  }

  /// 独立完成率卡：任务完成率 / 习惯完成率各一张，可单独拖拽与显隐。
  /// 拆自 4.2.0 的 dual_ring 双环合一卡。
  Widget _rateCard(
    BuildContext context, {
    required String title,
    required Color color,
    required double ringValue,
    required List<(String, double, FontWeight)> stats,
    required Color subtitleColor,
  }) {
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ProgressRing(
                value: ringValue,
                size: 64,
                stroke: 6,
                color: color,
                child: Text(
                  '${(ringValue * 100).round()}%',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 文字区占剩余宽度、纵向居中；过长时自行收缩省略。
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (text, size, weight) in stats)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: size,
                            fontWeight: weight,
                            color: size >= 14 ? null : subtitleColor,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _projectCard(BuildContext context, List projects) {
    return SectionCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '项目推进',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              for (final p in projects) ...[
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
                      '${(p.ratio * 100).round()}%',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                MiniBar(value: p.ratio, color: p.project.color),
                const SizedBox(height: 10),
              ],
            ],
          ),
        );
  }

  Widget _chartCard(BuildContext context) {
    final state = context.watch<AppState>();
    return SectionCard(
          // 与「项目推进」卡片统一使用 16 的四周内边距，标题才能严格对齐。
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '本周任务趋势',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '每日完成率',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 120,
                child: WeekTaskBarChart(
                  rates: state
                      .weekDailyTaskStats()
                      .map(
                        (d) => d.total == 0
                            ? 0.0
                            : (d.done / d.total).clamp(0.0, 1.0),
                      )
                      .toList(),
                  color: context.accentColor,
                  bg: context.subtleBg,
                ),
              ),
            ],
          ),
        );
  }
}

// ------------------------------------------------------------------ 复盘排版编辑弹层

/// 复盘页可编排区块的元数据（编辑弹层用）。
class _ReviewSectionMeta {
  const _ReviewSectionMeta(this.id, this.label, this.icon);
  final String id;
  final String label;
  final IconData icon;
}

/// 编辑弹层展示的区块清单（与 reviewDefaultOrder 一一对应）。
/// 条件缺失的卡（无项目/无计时习惯等）即使开关打开也不占位。
const List<_ReviewSectionMeta> _reviewSections = [
  _ReviewSectionMeta('task_rate', '任务完成率', Icons.task_alt_rounded),
  _ReviewSectionMeta('habit_rate', '习惯完成率', Icons.check_circle_rounded),
  _ReviewSectionMeta('habit_duration', '习惯时长', Icons.timer_rounded),
  _ReviewSectionMeta('streak', '连击打卡', Icons.local_fire_department_rounded),
  _ReviewSectionMeta('heatmap', '习惯热力图', Icons.grid_view_rounded),
  _ReviewSectionMeta('project', '项目推进', Icons.folder_rounded),
  _ReviewSectionMeta('chart', '本周任务趋势', Icons.bar_chart_rounded),
  _ReviewSectionMeta('trend_cmp', '周对比', Icons.compare_arrows_rounded),
  _ReviewSectionMeta('summary', '一键总结', Icons.auto_awesome_rounded),
];

class _ReviewLayoutEditorSheet extends StatelessWidget {
  const _ReviewLayoutEditorSheet();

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
                    '复盘排版',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      await state.resetReviewLayout();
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
                    '长按卡片可拖动排序 · 新增卡默认隐藏，打开开关即显示',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final section in _reviewSections)
                    SwitchListTile(
                      value: state.isReviewSectionVisible(section.id),
                      onChanged: (v) =>
                          state.setReviewSectionVisible(section.id, v),
                      secondary: Icon(
                        section.icon,
                        size: 20,
                        color: context.accentColor,
                      ),
                      title: Text(
                        section.label,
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

class _ReviewBlock extends StatelessWidget {
  const _ReviewBlock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 秒数 → 人类可读时长（125 → 2m 05s，3661 → 1h 01m）。
String _fmtDuration(int sec) {
  if (sec < 60) return '${sec}s';
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  return '${m}m ${(sec % 60).toString().padLeft(2, '0')}s';
}

/// 习惯时长复盘卡（从习惯页迁移）：本周计时总时长 + 累计总时长 + 各习惯排行。
/// 数据来自 habit_session_logs，异步加载后渲染。
class _HabitDurationCard extends StatefulWidget {
  const _HabitDurationCard();

  @override
  State<_HabitDurationCard> createState() => _HabitDurationCardState();
}

class _HabitDurationCardState extends State<_HabitDurationCard> {
  Map<int, int>? _weekMap;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final range = weekRange(DateTime.now());
    final map = await state.habitDurationMapInRange(range.start, range.end);
    if (!mounted) return;
    setState(() => _weekMap = map);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final habits = [
      for (final h in state.habits)
        if (!h.archived && h.hasTimer) h,
    ];
    final weekMap = _weekMap ?? const <int, int>{};
    // 按本周时长降序，没时长的排后面。
    final sorted = [...habits]
      ..sort((a, b) => (weekMap[b.id] ?? 0).compareTo(weekMap[a.id] ?? 0));
    final weekTotal = weekMap.values.fold<int>(0, (a, b) => a + b);
    final grandTotal =
        habits.fold<int>(0, (sum, h) => sum + h.totalDurationSec);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.timer_rounded,
                size: 16,
                color: context.accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                '习惯时长',
                style: context.theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '本周 ${_fmtDuration(weekTotal)} · 累计 ${_fmtDuration(grandTotal)}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final h in sorted) ...[
            _durationRow(context, h, weekMap[h.id] ?? 0, weekTotal),
            if (h != sorted.last) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _durationRow(BuildContext context, Habit h, int weekSec, int weekTotal) {
    final totalSec = h.totalDurationSec;
    final ratio = weekTotal > 0 ? weekSec / weekTotal : 0.0;
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: Color(h.colorValue),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      h.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _fmtDuration(weekSec),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: context.accentColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '/ 累计 ${_fmtDuration(totalSec)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: ratio.clamp(0.0, 1.0),
                  minHeight: 4,
                  backgroundColor: context.subtleBg,
                  valueColor: AlwaysStoppedAnimation(Color(h.colorValue)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 连击打卡卡（对标 Streaks/Habitify）：当前连续 + 历史最长连续天数。
/// 只统计每日频次习惯；数据从 habit_logs 实时推导，异步加载。
class _StreakCard extends StatefulWidget {
  const _StreakCard();

  @override
  State<_StreakCard> createState() => _StreakCardState();
}

class _StreakCardState extends State<_StreakCard> {
  Map<int, ({int current, int longest})>? _streaks;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final streaks = await state.habitStreaks();
    if (!mounted) return;
    setState(() => _streaks = streaks);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final habits = [
      for (final h in state.habits)
        if (!h.archived && h.frequency == HabitFrequency.daily) h,
    ];
    final streaks = _streaks ?? const <int, ({int current, int longest})>{};
    final sorted = [...habits]
      ..sort((a, b) {
        final la = streaks[a.id]?.longest ?? 0;
        final lb = streaks[b.id]?.longest ?? 0;
        if (la != lb) return lb.compareTo(la);
        return (streaks[b.id]?.current ?? 0)
            .compareTo(streaks[a.id]?.current ?? 0);
      });
    final maxLongest =
        habits.fold<int>(0, (m, h) => (streaks[h.id]?.longest ?? 0) > m ? streaks[h.id]!.longest : m);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.local_fire_department_rounded,
                size: 16,
                color: context.accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                '连击打卡',
                style: context.theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '最高连击 $maxLongest 天',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final h in sorted) ...[
            _streakRow(context, h, streaks[h.id] ?? (current: 0, longest: 0)),
            if (h != sorted.last) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _streakRow(
    BuildContext context,
    Habit h,
    ({int current, int longest}) s,
  ) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: Color(h.colorValue),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            h.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          Icons.local_fire_department_rounded,
          size: 14,
          color: s.current > 0 ? AppColors.danger : context.textSecondary,
        ),
        const SizedBox(width: 3),
        Text(
          '${s.current} 天',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: s.current > 0 ? AppColors.danger : context.textSecondary,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '最长 ${s.longest} 天',
          style: TextStyle(fontSize: 11, color: context.textSecondary),
        ),
      ],
    );
  }
}

/// 习惯热力图：本周 7 天 × 各习惯是否打卡的覆盖点阵。
/// 行 = 习惯，列 = 周一~周日；打卡格显示习惯色，未打卡为浅底，今天描边高亮。
/// 出厂默认隐藏，用户到「编辑」弹层打开后才展示。
class _HeatmapCard extends StatelessWidget {
  const _HeatmapCard();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final habits = [
      for (final h in state.habits)
        if (!h.archived) h,
    ];
    final heatmap = state.habitHeatmapWeek();
    final weekDays = const ['一', '二', '三', '四', '五', '六', '日'];
    final todayIdx = DateTime.now().weekday - 1; // Mon=0
    var covered = 0;
    var cells = 0;
    for (final h in habits) {
      for (final done in heatmap[h.id] ?? const <bool>[]) {
        cells++;
        if (done) covered++;
      }
    }

    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.grid_view_rounded,
                size: 16,
                color: context.accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                '习惯热力图',
                style: context.theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                cells == 0 ? '暂无习惯' : '打卡 $covered / $cells',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 表头：习惯名占位 + 7 天。
          Row(
            children: [
              const SizedBox(width: 86),
              for (final d in weekDays)
                Expanded(
                  child: Center(
                    child: Text(
                      d,
                      style: TextStyle(
                        fontSize: 10,
                        color: context.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (final h in habits) ...[
            Row(
              children: [
                SizedBox(
                  width: 86,
                  child: Text(
                    h.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Container(
                        height: 16,
                        decoration: BoxDecoration(
                          color: (heatmap[h.id] ?? const <bool>[])[i]
                              ? Color(h.colorValue)
                              : context.subtleBg,
                          borderRadius: BorderRadius.circular(4),
                          border: i == todayIdx
                              ? Border.all(
                                  color: context.accentColor, width: 1.2)
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (h != habits.last) const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}

/// 周对比：本周 vs 上周的任务/习惯完成率与计时时长环比。
/// 行 = 维度，右侧显示本周值与上周值及箭头方向（↑ 提升 / ↓ 回落 / — 持平）。
/// 出厂默认隐藏，用户到「编辑」弹层打开后才展示。
class _TrendCompareCard extends StatefulWidget {
  const _TrendCompareCard();

  @override
  State<_TrendCompareCard> createState() => _TrendCompareCardState();
}

class _TrendCompareCardState extends State<_TrendCompareCard> {
  ({
    double taskRate,
    double taskRateLast,
    double habitRate,
    double habitRateLast,
    int habitSec,
    int habitSecLast,
  })? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final data = await state.weeklyTrendCompare();
    if (!mounted) return;
    setState(() => _data = data);
  }

  Widget _row(
    BuildContext context, {
    required String label,
    required String thisText,
    required String lastText,
    required double diff, // 本周 - 上周
  }) {
    final up = diff > 0.001;
    final down = diff < -0.001;
    final Color arrowColor =
        up ? AppColors.success : (down ? AppColors.danger : context.textSecondary);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Text(
            '本周 $thisText',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 8),
          Text(
            '上周 $lastText',
            style: TextStyle(fontSize: 11, color: context.textSecondary),
          ),
          const SizedBox(width: 6),
          Icon(
            up
                ? Icons.arrow_upward_rounded
                : (down ? Icons.arrow_downward_rounded : Icons.remove_rounded),
            size: 15,
            color: arrowColor,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = _data;
    final hasTimer = state.habits.any((h) => !h.archived && h.hasTimer);
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.compare_arrows_rounded,
                size: 16,
                color: context.accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                '周对比',
                style: context.theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '本周 vs 上周',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (data == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '统计中…',
                style:
                    TextStyle(fontSize: 11.5, color: context.textSecondary),
              ),
            )
          else ...[
            _row(
              context,
              label: '任务完成率',
              thisText: '${(data.taskRate * 100).round()}%',
              lastText: '${(data.taskRateLast * 100).round()}%',
              diff: data.taskRate - data.taskRateLast,
            ),
            _row(
              context,
              label: '习惯完成率',
              thisText: '${(data.habitRate * 100).round()}%',
              lastText: '${(data.habitRateLast * 100).round()}%',
              diff: data.habitRate - data.habitRateLast,
            ),
            if (hasTimer) ...[
              _row(
                context,
                label: '习惯计时',
                thisText: _fmtDuration(data.habitSec),
                lastText: _fmtDuration(data.habitSecLast),
                diff: data.habitSec > data.habitSecLast
                    ? 1
                    : (data.habitSec < data.habitSecLast ? -1 : 0),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final digest = state.weekDigest;

    // 亮点 / 留意：只在数据支撑时出现，避免堆砌无意义的行。
    final insights = <Widget>[
      if (digest.bestHabit != null && digest.bestRate >= 0.6)
        _Insight(
          icon: Icons.trending_up_rounded,
          color: AppColors.success,
          label: '亮点',
          text: '「${digest.bestHabit}」完成 ${(digest.bestRate * 100).round()}%',
        ),
      if (digest.overdue > 0)
        _Insight(
          icon: Icons.schedule_rounded,
          color: AppColors.danger,
          label: '待清理',
          text: '${digest.overdue} 项逾期任务，今天先清 1 项',
        )
      else if (digest.weakestHabit != null && digest.weakestRate < 0.5)
        _Insight(
          icon: Icons.flag_outlined,
          color: AppColors.medium,
          label: '留意',
          text:
              '「${digest.weakestHabit}」本周 ${digest.weakestDone}/${digest.weakestTarget} 次',
        ),
    ];

    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '一键总结',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.textSecondary,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: context.subtleBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '本周',
                  style: TextStyle(fontSize: 10, color: context.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            digest.headline,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
          if (digest.hasTasks) ...[
            const SizedBox(height: 4),
            Text(
              '${digest.trendText} · 状态最好 ${digest.bestDay ?? '—'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: context.textSecondary),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: '任务完成',
                  value: '${digest.taskDone}/${digest.taskTotal}',
                  note: '${(digest.taskRate * 100).round()}%',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  label: '习惯打卡',
                  value: digest.hasHabits
                      ? '${digest.habitDone}/${digest.habitTarget}'
                      : '—',
                  note: digest.hasHabits
                      ? '${(digest.habitRate * 100).round()}%'
                      : '暂无习惯',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: '最长连续',
                  value: digest.streakDays > 0 ? '${digest.streakDays} 天' : '—',
                  note: digest.streakHabit ?? '还没开始',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  label: '待处理',
                  value: '${digest.overdue} 项',
                  note: digest.overdue > 0 ? '逾期未完成' : '没有逾期',
                  danger: digest.overdue > 0,
                ),
              ),
            ],
          ),
          if (insights.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (var i = 0; i < insights.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              insights[i],
            ],
          ],
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
            decoration: BoxDecoration(
              color: context.subtleBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lightbulb_outline_rounded,
                  size: 16,
                  color: context.accentColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '下周建议：${digest.suggestion}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () async {
                Haptics.tick();
                await context.read<AppState>().copyWeeklySummary();
                if (!context.mounted) return;
                showToast(context, '本周小结已复制');
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('复制小结'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Haptics.tick();
                    await context.read<AppState>().saveWeeklySnapshot();
                    if (!context.mounted) return;
                    showToast(context, '已保存到本地快照');
                  },
                  icon: const Icon(Icons.bookmark_border_rounded, size: 16),
                  label: const Text('保存快照'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Haptics.tick();
                    await context.read<AppState>().exportWeeklySummary();
                    if (!context.mounted) return;
                    showToast(context, '已复制并导出 txt');
                  },
                  icon: const Icon(Icons.share_rounded, size: 16),
                  label: const Text('导出'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 小结里的单个指标格：标签 + 主数值 + 辅助说明。
class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    this.note,
    this.danger = false,
  });

  final String label;
  final String value;
  final String? note;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      decoration: BoxDecoration(
        color: context.subtleBg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: context.textSecondary),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: danger ? AppColors.danger : null,
                  ),
                ),
              ),
              if (note != null) ...[
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: context.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// 亮点 / 待清理 / 留意 一行。
class _Insight extends StatelessWidget {
  const _Insight({
    required this.icon,
    required this.color,
    required this.label,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5),
          ),
        ),
      ],
    );
  }
}
