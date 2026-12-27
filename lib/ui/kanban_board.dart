import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/device_tier.dart';
import '../core/haptics.dart';
import '../core/motion.dart';
import '../data/models/project.dart';
import '../data/models/task_item.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'task_editor_sheet.dart';
import 'widgets/common.dart';
import 'widgets/done_toggle.dart';
import 'widgets/press_scale.dart';

class KanbanBoard extends StatelessWidget {
  const KanbanBoard({
    super.key,
    required this.threeColumn,
    this.padding = const EdgeInsets.fromLTRB(16, 2, 16, 12),
  });

  final bool threeColumn;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final tier = deviceTierOf(context);
    final state = context.watch<AppState>();
    final board = threeColumn
        ? Padding(
            padding: padding,
            child: _ThreeColumnView(tier: tier),
          )
        : _PhoneTabsView(padding: padding, tier: tier);

    final banners = <Widget>[
      // 逾期条：有逾期就常驻，点一下过滤只看逾期。
      if (state.overdueInViewCount > 0)
        _OverdueBar(
          count: state.overdueInViewCount,
          active: state.showOverdueOnly,
          padding: padding,
        ),
    ];
    if (banners.isEmpty) return board;
    return Column(
      children: [
        ...banners,
        Expanded(child: board),
      ],
    );
  }
}

/// 逾期计数条：强视觉提示 + 一键只看逾期。
class _OverdueBar extends StatelessWidget {
  const _OverdueBar({
    required this.count,
    required this.active,
    required this.padding,
  });
  final int count;
  final bool active;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(padding.left, 8, padding.right, 0),
      child: Material(
        color: AppColors.danger.withValues(alpha: active ? 0.14 : 0.09),
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: () {
            Haptics.tick();
            context.read<AppState>().selectShowOverdueOnly(!active);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 8, 8, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: AppColors.danger,
                ),
                const SizedBox(width: 6),
                Text(
                  '逾期 $count 条',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    active ? '只看逾期中 · 点此取消' : '点开只看逾期',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.textSecondary,
                    ),
                  ),
                ),
                Icon(
                  active
                      ? Icons.filter_alt_off_rounded
                      : Icons.chevron_right_rounded,
                  size: 16,
                  color: AppColors.danger,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 平板三栏
// ---------------------------------------------------------------------------
class _ThreeColumnView extends StatelessWidget {
  const _ThreeColumnView({required this.tier});
  final DeviceTier tier;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // 平板竖屏且总宽度 < 850px 时退化为两列（todo + doing 合并，done 单独占一列）
    // 避免每列被挤成 200px 宽以下、卡片内容折成 3 行。
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compact2Col = tier == DeviceTier.tabletPortrait && width < 850;
        final gap = tier == DeviceTier.tabletPortrait ? 8.0 : 14.0;
        final columns = compact2Col
            ? [TaskStatus.todo, TaskStatus.doing]
            : TaskStatus.values;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < columns.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(
                child: _BoardColumn(
                  status: columns[i],
                  tasks: state.tasksFor(columns[i]),
                  compact: tier == DeviceTier.tabletPortrait,
                ),
              ),
            ],
            if (compact2Col) ...[
              SizedBox(width: gap),
              Expanded(
                child: _BoardColumn(
                  status: TaskStatus.done,
                  tasks: state.tasksFor(TaskStatus.done),
                  compact: true,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 手机 Tab + 单列
// ---------------------------------------------------------------------------
class _PhoneTabsView extends StatefulWidget {
  const _PhoneTabsView({required this.padding, required this.tier});
  final EdgeInsets padding;
  final DeviceTier tier;

  @override
  State<_PhoneTabsView> createState() => _PhoneTabsViewState();
}

class _PhoneTabsViewState extends State<_PhoneTabsView>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: TaskStatus.values.length, vsync: this);
    _controller.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTabChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (!_controller.indexIsChanging) Haptics.soft();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final counts = [
      state.tasksFor(TaskStatus.todo).length,
      state.tasksFor(TaskStatus.doing).length,
      state.tasksFor(TaskStatus.done).length,
    ];
    final compact = widget.tier == DeviceTier.phoneLandscape;

    return Column(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: context.cardBg,
            border: Border(
              bottom: BorderSide(color: context.lineColor, width: 0.6),
            ),
          ),
          child: TabBar(
            controller: _controller,
            // 三 Tab 均分填满整行（不滚动、不左对齐聚堆），横竖屏通用。
            isScrollable: false,
            labelPadding: EdgeInsets.symmetric(vertical: compact ? 6 : 9),
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 10),
            // 下划线对齐整个 Tab（icon + label + 徽章），两端只留少量缩进。
            indicatorPadding: EdgeInsets.symmetric(
              horizontal: compact ? 14 : 20,
            ),
            indicatorSize: TabBarIndicatorSize.tab,
            labelStyle: TextStyle(
              fontSize: compact ? 12.5 : 13.5,
              fontWeight: FontWeight.w700,
            ),
            unselectedLabelStyle: TextStyle(
              fontSize: compact ? 12.5 : 13.5,
              fontWeight: FontWeight.w500,
            ),
            labelColor: context.textPrimary,
            unselectedLabelColor: context.textSecondary,
            tabs: [
              for (var i = 0; i < TaskStatus.values.length; i++)
                _StatusTab(
                  label: TaskStatus.values[i].label,
                  icon: TaskStatus.values[i].icon,
                  count: counts[i],
                ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            children: [
              for (var i = 0; i < TaskStatus.values.length; i++)
                Padding(
                  padding: widget.padding,
                  child: _PhoneStatusList(
                    status: TaskStatus.values[i],
                    tasks: state.tasksFor(TaskStatus.values[i]),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusTab extends StatelessWidget {
  const _StatusTab({
    required this.label,
    required this.icon,
    required this.count,
  });
  final String label;
  final IconData icon;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Tab(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 14),
          const SizedBox(width: 5),
          Text(label),
          const SizedBox(width: 6),
          AnimatedSwitcher(
            duration: Motion.tap,
            child: Container(
              key: ValueKey('badge-$count'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.2),
              decoration: BoxDecoration(
                color: context.subtleBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$count',
                style: TextStyle(fontSize: 10.5, color: context.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PhoneStatusList extends StatelessWidget {
  const _PhoneStatusList({required this.status, required this.tasks});
  final TaskStatus status;
  final List<TaskItem> tasks;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final hasTasks = tasks.isNotEmpty;
    return hasTasks
        ? ListView.builder(
            key: ValueKey('phone-list-${status.name}'),
            padding: const EdgeInsets.only(top: 4, bottom: 88),
            itemCount: tasks.length,
            itemBuilder: (context, index) {
              final task = tasks[index];
              return _AnimatedCard(
                key: ValueKey(task.id),
                group: status.name,
                taskId: task.id,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TaskCard(
                    task: task,
                    project: state.projectOf(task.projectId),
                    carryOverDays: state.carryOverDaysInView(task),
                    onTap: () => showTaskEditor(context, task: task),
                    onToggle: () async {
                      Haptics.done();
                      await state.toggleDone(task);
                    },
                    trail: _AdvanceChip(
                      task: task,
                      onTap: () {
                        Haptics.tick();
                        _advance(state, task);
                      },
                    ),
                  ),
                ),
              );
            },
          )
        : Center(
            key: const ValueKey('phone-empty'),
            child: EmptyState(
              icon: status.icon,
              title: status.emptyText,
              subtitle: switch (status) {
                TaskStatus.todo => '点右下角 + 新建任务，或把其他列的任务移过来',
                TaskStatus.doing => '把待开始的任务移到这里开始做',
                TaskStatus.done => '今天还没有完成任何事，加油 💪',
              },
            ),
          );
  }

  static void _advance(AppState state, TaskItem task) {
    final to = switch (task.status) {
      TaskStatus.todo => TaskStatus.doing,
      TaskStatus.doing => TaskStatus.done,
      TaskStatus.done => TaskStatus.doing,
    };
    state.moveTask(task, to);
  }
}

/// 卡片进入列表时的淡入 + 微位移，避免硬切闪跳。
class _AnimatedCard extends StatefulWidget {
  const _AnimatedCard({
    super.key,
    required this.group,
    required this.taskId,
    required this.child,
  });

  /// 所在的列（todo / doing / done），用于区分"滚动回收"与"跨列移动"。
  final String group;
  final int taskId;
  final Widget child;

  @override
  State<_AnimatedCard> createState() => _AnimatedCardState();
}

class _AnimatedCardState extends State<_AnimatedCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<double> _slide;

  /// 各列已出现过的任务 id。
  /// 列表滚动回收视野外的卡片后会重新创建 State，这里用来避免"滚回来又淡入一次"；
  /// 但跨列移动 / 新建任务属于该列的新面孔，仍然播放入场动画。
  static final Map<String, Set<int>> _seen = <String, Set<int>>{};

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: Motion.enter);
    _opacity = CurvedAnimation(parent: _ctrl, curve: Motion.ease);
    _slide = Tween<double>(
      begin: 10,
      end: 0,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Motion.ease));
    final firstSight = _seen
        .putIfAbsent(widget.group, () => <int>{})
        .add(widget.taskId);
    if (firstSight) {
      _ctrl.forward();
    } else {
      // 已经见过：直接呈现终态，不做任何动画。
      _ctrl.value = 1;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => Opacity(
        opacity: _opacity.value,
        child: Transform.translate(
          offset: Offset(0, _slide.value),
          child: widget.child,
        ),
      ),
    );
  }
}

class _AdvanceChip extends StatelessWidget {
  const _AdvanceChip({required this.task, required this.onTap});
  final TaskItem task;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (task.status) {
      TaskStatus.todo => (Icons.arrow_forward_rounded, '开始'),
      TaskStatus.doing => (Icons.check_rounded, '完成'),
      TaskStatus.done => (Icons.arrow_back_rounded, '撤销'),
    };
    final color = task.isDone ? context.textSecondary : context.accentColor;
    return PressScale(
      onTap: onTap,
      scale: 0.9,
      child: Container(
        margin: const EdgeInsets.only(left: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: task.isDone ? 0.08 : 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 2),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 列（平板）
// ---------------------------------------------------------------------------
class _BoardColumn extends StatelessWidget {
  const _BoardColumn({
    required this.status,
    required this.tasks,
    this.compact = false,
  });
  final TaskStatus status;
  final List<TaskItem> tasks;
  final bool compact;

  Color _color(BuildContext context) {
    switch (status) {
      case TaskStatus.todo:
        return context.textSecondary;
      case TaskStatus.doing:
        return context.accentColor;
      case TaskStatus.done:
        return AppColors.success;
    }
  }

  Future<void> _drop(BuildContext context, TaskItem task, int? beforeId) async {
    if (task.status == status && beforeId == null) return;
    Haptics.tick();
    await context.read<AppState>().moveTask(
      task,
      status,
      beforeTaskId: beforeId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final headPad = compact
        ? const EdgeInsets.fromLTRB(10, 8, 4, 6)
        : const EdgeInsets.fromLTRB(14, 11, 6, 7);
    final listPad = compact
        ? const EdgeInsets.fromLTRB(6, 2, 6, 6)
        : const EdgeInsets.fromLTRB(10, 2, 10, 8);
    return DragTarget<TaskItem>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => _drop(context, details.data, null),
      builder: (context, candidate, rejected) {
        final active = candidate.isNotEmpty;
        return AnimatedContainer(
          duration: Motion.transition,
          curve: Motion.ease,
          decoration: BoxDecoration(
            color: context.columnBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? context.accentColor.withValues(alpha: 0.4)
                  : Colors.transparent,
              width: 1.4,
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: headPad,
                child: Row(
                  children: [
                    Icon(
                      status.icon,
                      size: compact ? 13 : 15,
                      color: _color(context),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      status.label,
                      style: TextStyle(
                        fontSize: compact ? 12 : 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: context.subtleBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${tasks.length}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: context.textSecondary,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '添加任务',
                      onPressed: () => showTaskEditor(
                        context,
                        initialStatus: status,
                        initialProjectId: state.selectedProjectId,
                      ),
                      visualDensity: VisualDensity.compact,
                      iconSize: 19,
                      icon: Icon(
                        Icons.add_rounded,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: tasks.isEmpty
                    ? Center(
                        child: EmptyState(
                          icon: status.icon,
                          title: status.emptyText,
                          subtitle: '拖拽卡片到这里',
                        ),
                      )
                    : ListView.builder(
                        padding: listPad,
                        itemCount: tasks.length,
                        itemBuilder: (context, index) {
                          final task = tasks[index];
                          return LayoutBuilder(
                            builder: (context, constraints) => _TaskDropSlot(
                              status: status,
                              task: task,
                              width: constraints.maxWidth,
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 卡片落点：拖到某张卡片上方时显示插入指示线，松手插到它前面。
// 同时承载该卡片的拖拽本体与点击/完成回调（原先三处重复的 TaskCard 构造）。
// ---------------------------------------------------------------------------
class _TaskDropSlot extends StatelessWidget {
  const _TaskDropSlot({
    required this.status,
    required this.task,
    required this.width,
  });

  final TaskStatus status;

  /// 锚点卡片：松手后插到它之前；拖拽它本身时不出插入线。
  final TaskItem task;

  /// 卡片可用宽度，拖拽预览按同宽渲染。
  final double width;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final project = state.projectOf(task.projectId);
    void openEditor() => showTaskEditor(context, task: task);
    Future<void> toggleDone() async {
      Haptics.done();
      await state.toggleDone(task);
    }

    return DragTarget<TaskItem>(
      onWillAcceptWithDetails: (details) => details.data.id != task.id,
      onAcceptWithDetails: (details) async {
        Haptics.tick();
        await state.moveTask(details.data, status, beforeTaskId: task.id);
      },
      builder: (context, candidate, _) {
        final active = candidate.isNotEmpty;
        return Column(
          children: [
            AnimatedContainer(
              duration: Motion.tap,
              curve: Motion.ease,
              height: active ? 2 : 0,
              margin: EdgeInsets.only(bottom: active ? 6 : 0),
              decoration: BoxDecoration(
                color: context.accentColor.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            LongPressDraggable<TaskItem>(
              data: task,
              onDragStarted: () {
                Haptics.grab();
              },
              feedback: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: width,
                  child: Opacity(
                    opacity: 0.96,
                    child: TaskCard(
                      task: task,
                      project: project,
                      dragging: true,
                    ),
                  ),
                ),
              ),
              childWhenDragging: Opacity(
                opacity: 0.25,
                child: TaskCard(
                  task: task,
                  project: project,
                  carryOverDays: state.carryOverDaysInView(task),
                  onTap: openEditor,
                  onToggle: toggleDone,
                ),
              ),
              child: TaskCard(
                task: task,
                project: project,
                carryOverDays: state.carryOverDaysInView(task),
                onTap: openEditor,
                onToggle: toggleDone,
              ),
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 通用 TaskCard（含计时 UI）
// ---------------------------------------------------------------------------
class TaskCard extends StatefulWidget {
  const TaskCard({
    super.key,
    required this.task,
    this.project,
    this.dragging = false,
    this.carryOverDays = 0,
    this.onTap,
    this.onToggle,
    this.trail,
  });

  final TaskItem task;
  final Project? project;
  final bool dragging;

  /// 大于 0 表示这是往日遗留的「补做」任务，卡片灰显并带遗留天数。
  final int carryOverDays;
  final VoidCallback? onTap;
  final VoidCallback? onToggle;
  final Widget? trail;

  @override
  State<TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<TaskCard> {
  // 只用它每秒触发 setState 刷新计时显示。
  int _tick = 0;

  /// 上一帧是否已 finished（反向倒计时到 0），用来只触发一次完成反馈。
  bool _wasFinished = false;

  /// 最近一次按下的全局坐标，供长按菜单定位。
  Offset? _pressPosition;

  @override
  void initState() {
    super.initState();
    _wasFinished =
        widget.task.hasTimer &&
        widget.task.timerDirection == TimerDirection.reverse &&
        widget.task.remainingSec == 0;
    if (widget.task.hasTimer && widget.task.timerRunning) {
      _startTicker();
    }
  }

  @override
  void didUpdateWidget(covariant TaskCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldTick = widget.task.hasTimer && widget.task.timerRunning;
    final wasTicking = oldWidget.task.hasTimer && oldWidget.task.timerRunning;
    if (shouldTick && !wasTicking) {
      _startTicker();
      _wasFinished = false;
    } else if (!shouldTick && wasTicking) {
      _stopTicker();
    }
  }

  Timer? _timer;
  void _startTicker() {
    _stopTicker();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final nowFinished =
          widget.task.hasTimer &&
          widget.task.timerDirection == TimerDirection.reverse &&
          widget.task.timerRunning &&
          widget.task.remainingSec == 0;
      setState(() => _tick++);
      if (nowFinished && !_wasFinished) {
        _wasFinished = true;
        _onTimerReachZero();
      }
    });
  }

  Future<void> _onTimerReachZero() async {
    Haptics.done();
    // 暂停计时，防止 remainingSec 卡在 0 上无限重复触发。
    await context.read<AppState>().pauseTaskTimer(widget.task);
    if (!mounted) return;
    showToast(context, '⏰ 时间到！');
  }

  void _stopTicker() {
    _timer?.cancel();
    _timer = null;
  }

  /// 一键推到明天 23:59；给 4 秒撤销。
  Future<void> _postponeToTomorrow() async {
    if (!mounted) return;
    final task = widget.task;
    final previousDueAt = task.dueAt;
    final state = context.read<AppState>();
    Haptics.soft();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 23, 59);
    await state.updateTask(
      task.copyWith(dueAt: tomorrow, updatedAt: DateTime.now()),
    );
    if (!mounted) return;
    showUndoToast(
      context,
      message: '已推迟到明天',
      onUndo: () {
        Haptics.soft();
        state.updateTask(
          task.copyWith(dueAt: previousDueAt, updatedAt: DateTime.now()),
        );
      },
    );
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }

  void _showTaskMenu(BuildContext context, Offset globalPosition) {
    Haptics.tick();
    final task = widget.task;
    final state = context.read<AppState>();
    final alreadyToday = task.dueAt != null && isToday(task.dueAt!);
    // 菜单跟随长按位置弹出：把手指的全局坐标换算成相对 Overlay 的位置。
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final RelativeRect position;
    if (overlay == null) {
      position = const RelativeRect.fromLTRB(40, 200, 40, 200);
    } else {
      final local = overlay.globalToLocal(globalPosition);
      position = RelativeRect.fromRect(
        Rect.fromLTWH(local.dx, local.dy, 1, 1),
        Offset.zero & overlay.size,
      );
    }
    showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<String>(
          value: 'today',
          child: Row(
            children: [
              Icon(
                alreadyToday
                    ? Icons.close_rounded
                    : Icons.event_available_rounded,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(alreadyToday ? '取消今日安排' : '安排到今天'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'tomorrow',
          child: Row(
            children: [
              Icon(Icons.fast_forward_rounded, size: 18),
              SizedBox(width: 10),
              Text('推到明天'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 18),
              SizedBox(width: 10),
              Text('编辑任务'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: [
              const Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: AppColors.danger,
              ),
              const SizedBox(width: 10),
              const Text('删除任务', style: TextStyle(color: AppColors.danger)),
            ],
          ),
        ),
      ],
    ).then((value) async {
      if (value == null || !context.mounted) return;
      switch (value) {
        case 'today':
          Haptics.soft();
          if (alreadyToday) {
            // 取消今日安排：清掉 dueAt
            final updated = task.copyWith(
              dueAt: null,
              updatedAt: DateTime.now(),
            );
            await state.updateTask(updated);
          } else {
            await state.scheduleForToday(task);
          }
        case 'tomorrow':
          await _postponeToTomorrow();
        case 'edit':
          showTaskEditor(context, task: task);
        case 'delete':
          Haptics.soft();
          final confirmed = await showConfirmDialog(
            context,
            title: '删除任务',
            message: '删除后可在底部提示中撤销，确定要删除「${task.title}」吗？',
            confirmText: '删除',
            danger: true,
          );
          if (!confirmed || !context.mounted) return;
          await state.deleteTask(task);
          if (!context.mounted) return;
          showUndoToast(
            context,
            message: '任务已删除',
            onUndo: () {
              Haptics.soft();
              state.restoreTask(task);
            },
          );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final done = task.isDone;
    final overdue = task.isOverdue;
    final carryOver = widget.carryOverDays > 0;
    final metaColor = overdue ? AppColors.danger : context.textSecondary;
    // 用 _now 来算实时 elapsed/remaining，ticker 每秒刷新。
    final timerActive = task.hasTimer && task.timerRunning;
    final timerFinished =
        task.hasTimer &&
        task.timerDirection == TimerDirection.reverse &&
        task.remainingSec == 0;

    return Container(
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: overdue
              ? AppColors.danger.withValues(alpha: 0.35)
              : timerFinished
              ? AppColors.success.withValues(alpha: 0.45)
              : context.lineColor,
        ),
        boxShadow: widget.dragging
            ? [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: context.isDark ? 0.22 : 0.10,
                  ),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: context.isDark ? 0.05 : 0.04,
                  ),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onTap,
          // 记录按下位置，长按菜单据此定位（InkWell 没有 onLongPressStart）。
          onTapDown: (details) => _pressPosition = details.globalPosition,
          onLongPress: () {
            final box = context.findRenderObject() as RenderBox?;
            final fallback = box == null
                ? Offset.zero
                : box.localToGlobal(box.size.center(Offset.zero));
            _showTaskMenu(context, _pressPosition ?? fallback);
          },
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: AnimatedContainer(
                  duration: Motion.transition,
                  curve: Motion.ease,
                  width: 3,
                  color: timerActive
                      ? context.accentColor
                      : (carryOver
                            ? context.textSecondary.withValues(alpha: 0.30)
                            : task.priority.color),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 9, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      // 文字块与右侧按钮整体纵向居中对齐；
                      // 标题两行时按钮不会贴顶，短标题时也不会上下错位。
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedDefaultTextStyle(
                                duration: Motion.tap,
                                curve: Motion.ease,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1.35,
                                  color: done || carryOver
                                      ? context.textSecondary
                                      : context.textPrimary,
                                  decoration: done
                                      ? TextDecoration.lineThrough
                                      : null,
                                  decorationColor: context.textSecondary,
                                  decorationThickness: 1.2,
                                ),
                                child: Text(
                                  task.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(height: 7),
                              Wrap(
                                spacing: 9,
                                runSpacing: 3,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (carryOver)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.medium.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.history_rounded,
                                            size: 11,
                                            color: AppColors.medium,
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            widget.carryOverDays == 1
                                                ? '补做 · 昨天'
                                                : '补做 · ${widget.carryOverDays}天前',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.medium,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (overdue && !carryOver)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.danger.withValues(
                                          alpha: 0.12,
                                        ),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.warning_amber_rounded,
                                            size: 11,
                                            color: AppColors.danger,
                                          ),
                                          SizedBox(width: 3),
                                          Text(
                                            '逾期',
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.danger,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (!done)
                                    PressScale(
                                      scale: 0.94,
                                      onTap: _postponeToTomorrow,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: context.accentSurface,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.fast_forward_rounded,
                                              size: 11,
                                              color: context.accentColor,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              '推迟',
                                              maxLines: 1,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                                color: context.accentColor,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  if (task.dueAt != null)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.schedule_rounded,
                                          size: 12,
                                          color: metaColor,
                                        ),
                                        const SizedBox(width: 3),
                                        Flexible(
                                          child: Text(
                                            dueLabelShort(task.dueAt),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: metaColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  if (widget.project != null)
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 118,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: widget.project!.color,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              widget.project!.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: context.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  if (task.reminderOffsets.isNotEmpty)
                                    Icon(
                                      Icons.notifications_none_rounded,
                                      size: 13,
                                      color: context.textSecondary,
                                    ),
                                  if (task.isRecurring)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.repeat_rounded,
                                          size: 13,
                                          color: context.textSecondary,
                                        ),
                                        const SizedBox(width: 2),
                                        Flexible(
                                          child: Text(
                                            task.repeatDaily ? '每天' : '',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: context.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (widget.onToggle != null)
                          DoneToggle(
                            done: done,
                            onTap: widget.onToggle!,
                            color: done ? AppColors.success : null,
                          ),
                        ...?widget.trail != null ? [widget.trail!] : null,
                      ],
                    ),
                    // ---- 计时区域 ----
                    if (task.hasTimer) ...[
                      const SizedBox(height: 8),
                      _TimerRow(task: task, active: timerActive),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _fmtSec(int sec) {
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  if (h > 0) {
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

class _TimerRow extends StatelessWidget {
  const _TimerRow({required this.task, required this.active});
  final TaskItem task;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final isReverse = task.timerDirection == TimerDirection.reverse;
    final progress = task.timerProgress;
    final displaySec = isReverse ? task.remainingSec : task.elapsedSec;
    final finished = isReverse && displaySec == 0;

    return PressScale(
      scale: 0.98,
      enable: !active,
      onTap: active ? null : () => _showTimerSheet(context, task),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: context.subtleBg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              isReverse ? Icons.timer_outlined : Icons.timer,
              size: 14,
              color: finished
                  ? AppColors.success
                  : active
                  ? context.accentColor
                  : context.textSecondary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: progress == 0 ? null : progress,
                        minHeight: 3,
                        backgroundColor: Colors.transparent,
                        valueColor: AlwaysStoppedAnimation(
                          finished ? AppColors.success : context.accentColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    active
                        ? '${isReverse ? '反向倒计时' : '正向累计'} ${_fmtSec(displaySec)}'
                        : (task.timerDirection == TimerDirection.reverse
                              ? '点击启动 ${_fmtSec(task.timerDurationSec ?? 0)} 倒计时'
                              : '点击启动正向累计'),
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
            if (active) ...[
              IconButton(
                tooltip: '暂停',
                onPressed: () async {
                  Haptics.tick();
                  await state.pauseTaskTimer(task);
                },
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                icon: Icon(Icons.pause_rounded, color: context.textSecondary),
              ),
            ] else if (task.timerStartAt != null ||
                task.timerDirection != null) ...[
              IconButton(
                tooltip: '重置',
                onPressed: () async {
                  Haptics.tick();
                  await state.resetTaskTimer(task);
                },
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                icon: Icon(Icons.refresh_rounded, color: context.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showTimerSheet(BuildContext context, TaskItem task) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TimerSetupSheet(task: task),
    );
  }
}

class _TimerSetupSheet extends StatefulWidget {
  const _TimerSetupSheet({required this.task});
  final TaskItem task;

  @override
  State<_TimerSetupSheet> createState() => _TimerSetupSheetState();
}

class _TimerSetupSheetState extends State<_TimerSetupSheet> {
  late TimerDirection _direction;
  late int _minutes;

  @override
  void initState() {
    super.initState();
    _direction = widget.task.timerDirection ?? TimerDirection.reverse;
    _minutes = (widget.task.timerDurationSec ?? 25 * 60) ~/ 60;
    if (_minutes <= 0) _minutes = 25;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SheetHandle(),
          const SizedBox(height: 14),
          const Text(
            '限时任务',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Text('方向', style: TextStyle(fontSize: 12.5)),
              const Spacer(),
              SegmentedButton<TimerDirection>(
                segments: const [
                  ButtonSegment(
                    value: TimerDirection.reverse,
                    label: Text('反向倒计时'),
                  ),
                  ButtonSegment(
                    value: TimerDirection.forward,
                    label: Text('正向累计'),
                  ),
                ],
                selected: {_direction},
                onSelectionChanged: (s) => setState(() => _direction = s.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('时长（分钟）', style: TextStyle(fontSize: 12.5)),
              const SizedBox(width: 12),
              IconButton.filledTonal(
                onPressed: () =>
                    setState(() => _minutes = (_minutes - 5).clamp(1, 180)),
                icon: const Icon(Icons.remove, size: 18),
              ),
              const SizedBox(width: 6),
              Text(
                '$_minutes',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                onPressed: () =>
                    setState(() => _minutes = (_minutes + 5).clamp(1, 180)),
                icon: const Icon(Icons.add, size: 18),
              ),
              const Spacer(),
              // 快捷预设
              for (final m in [15, 25, 45])
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: TextButton(
                    onPressed: () => setState(() => _minutes = m),
                    child: Text(
                      '${m}m',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () async {
                Haptics.success();
                await context.read<AppState>().startTaskTimer(
                  widget.task,
                  _direction,
                  durationSec: _minutes * 60,
                );
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(
                _direction == TimerDirection.reverse ? '开始倒计时' : '开始累计',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
