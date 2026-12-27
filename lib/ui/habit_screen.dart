import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/device_tier.dart';
import '../core/haptics.dart';
import '../data/models/habit.dart';
import '../data/models/task_item.dart';
import '../core/motion.dart';
import '../state/app_state.dart';
import 'widgets/common.dart';
import 'widgets/press_scale.dart';

/// 习惯页：周视图 + 打卡 + 连击；可切到历史周查看，最近 14 天支持补打卡。
/// 平板自动切换为两列卡片 grid，避免大片留白。
class HabitScreen extends StatefulWidget {
  const HabitScreen({super.key});

  @override
  State<HabitScreen> createState() => _HabitScreenState();
}

class _HabitScreenState extends State<HabitScreen> {
  /// 0 = 当前周，1 = 上一周；最多回看 52 周。
  int _weekOffset = 0;

  @override
  void initState() {
    super.initState();
  }

  void _shiftWeek(int direction) {
    Haptics.tick();
    setState(() {
      _weekOffset = (_weekOffset + direction).clamp(0, 52);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final tier = deviceTierOf(context);
    // 按 sort_order 排序后再过滤非归档（老用户 sort_order 都为 0，fallback 到 id）。
    final habits = state.sortedHabits.where((h) => !h.archived).toList();
    final current = weekRange(DateTime.now());
    final start = current.start.subtract(Duration(days: 7 * _weekOffset));
    final days = List.generate(7, (i) => start.add(Duration(days: i)));
    final isTablet = tier.isTablet;
    final doneToday = habits.where(state.habitCompletedToday).length;
    final weekCounts = state.thisWeekHabitCounts();
    final rangeText =
        '${start.month}/${start.day} - ${days.last.month}/${days.last.day}';
    final backsHidden = _weekOffset > 0 && !days.any(state.canBackfillOn);

    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        top: true,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                isTablet ? 28 : 20,
                14,
                isTablet ? 28 : 20,
                8,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('习惯培养', style: context.theme.textTheme.headlineMedium),
                    Row(
                      children: [
                        IconButton(
                          onPressed: _weekOffset < 52
                              ? () => _shiftWeek(1)
                              : null,
                          tooltip: '上一周',
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                rangeText,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _weekOffset == 0 ? '本周' : '历史周',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: context.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _weekOffset > 0
                              ? () => _shiftWeek(-1)
                              : null,
                          tooltip: '下一周',
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (habits.isNotEmpty) ...[
                          TagPill(
                            text: '今日 $doneToday/${habits.length}',
                            color: context.accentColor,
                            dense: true,
                          ),
                          TagPill(
                            text:
                                '本周 ${weekCounts.done}/${weekCounts.target} 次',
                            color: context.textSecondary,
                            dense: true,
                          ),
                        ],
                        if (backsHidden)
                          TagPill(
                            text: '超出 14 天补打范围',
                            color: context.textSecondary,
                            dense: true,
                          ),
                        if (_weekOffset > 0)
                          TextButton.icon(
                            onPressed: () => setState(() => _weekOffset = 0),
                            icon: const Icon(Icons.today_rounded, size: 16),
                            label: const Text('回到本周'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                isTablet ? 28 : 20,
                4,
                isTablet ? 28 : 20,
                12,
              ),
              sliver: SliverToBoxAdapter(child: WeekRow(days: days)),
            ),
            if (habits.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: EmptyState(
                    icon: Icons.local_fire_department_rounded,
                    title: '还没有习惯',
                    subtitle: '点右上角 + 建一个，明天开始打卡',
                    action: FilledButton.icon(
                      onPressed: () => _showCreateDialog(context),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新建习惯'),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  isTablet ? 28 : 20,
                  0,
                  isTablet ? 28 : 20,
                  24,
                ),
                sliver: isTablet
                    // 平板端保持 SliverGrid 双列（暂不支持拖拽，手机端长按排序）。
                    ? SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 10,
                              crossAxisSpacing: 10,
                              mainAxisExtent: 156,
                            ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) =>
                              _HabitCard(habit: habits[i], days: days),
                          childCount: habits.length,
                        ),
                      )
                    // 手机端：长按拖拽调整优先级。
                    : SliverReorderableList(
                        itemCount: habits.length,
                        itemBuilder: (context, index) {
                          final habit = habits[index];
                          return Padding(
                            key: ValueKey<int>(habit.id),
                            padding: const EdgeInsets.only(bottom: 10),
                            child: ReorderableDelayedDragStartListener(
                              index: index,
                              child: _HabitCard(habit: habit, days: days),
                            ),
                          );
                        },
                        onReorderItem: (oldIndex, newIndex) {
                          Haptics.tick();
                          state.reorderHabits(oldIndex, newIndex);
                        },
                      ),
              ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showCreateDialog(context),
        icon: const Icon(Icons.add_rounded, size: 20),
        label: const Text('新建习惯'),
      ),
    );
  }

  void _showCreateDialog(BuildContext context) {
    showDialog(context: context, builder: (_) => _HabitCreateDialog());
  }
}

class WeekRow extends StatelessWidget {
  const WeekRow({super.key, required this.days});
  final List<DateTime> days;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final d in days)
          Expanded(
            child: Column(
              children: [
                Text(
                  weekdayZh(d).substring(1), // 二 / 三 / 四
                  style: TextStyle(
                    fontSize: 10.5,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: sameDay(d, DateTime.now())
                        ? context.accentColor
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      '${d.day}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: sameDay(d, DateTime.now())
                            ? Colors.white
                            : context.textPrimary,
                      ),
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

class _HabitCard extends StatefulWidget {
  const _HabitCard({required this.habit, required this.days});
  final Habit habit;
  final List<DateTime> days;

  @override
  State<_HabitCard> createState() => _HabitCardState();
}

class _HabitCardState extends State<_HabitCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ensureTicker();
  }

  @override
  void didUpdateWidget(covariant _HabitCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldTick =
        widget.habit.hasTimer && widget.habit.timerRunning;
    final wasTicking =
        oldWidget.habit.hasTimer && oldWidget.habit.timerRunning;
    if (shouldTick && !wasTicking) {
      _ensureTicker();
    } else if (!shouldTick && wasTicking) {
      _stopTicker();
    }
  }

  void _ensureTicker() {
    if (!widget.habit.hasTimer || !widget.habit.timerRunning) return;
    if (_ticker != null) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }

  /// 秒数格式化成 MM:SS 或 HH:MM:SS。
  String _fmt(int sec) {
    final s = sec.clamp(0, 99 * 3600);
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final ss = s % 60;
    final mm = m.toString().padLeft(2, '0');
    final sss = ss.toString().padLeft(2, '0');
    if (h > 0) return '${h.toString().padLeft(2, '0')}:$mm:$sss';
    return '$mm:$sss';
  }

  @override
  Widget build(BuildContext context) {
    final habit = widget.habit;
    final state = context.watch<AppState>();
    final color = Color(habit.colorValue);
    final streak = state.habitStreak(habit);
    final todayDone = state.habitCompletedToday(habit);
    final todayValue = state.habitTodayValue(habit);
    final negative = habit.direction == HabitDirection.negative;
    final goal = habit.targetCount <= 0 ? 1 : habit.targetCount;
    final progress = negative
        ? (todayDone ? 1.0 : 0.0)
        : (todayValue / goal).clamp(0.0, 1.0);
    final countText = negative
        ? (todayValue > 0 ? '${todayValue.round()}' : null)
        : (goal > 1 ? '${todayValue.round()}/$goal' : null);

    // 白色卡片 + 左侧习惯色条，与任务卡片的视觉语言保持一致。
    return SectionCard(
      padding: EdgeInsets.zero,
      radius: 14,
      onTap: () => _toggleToday(context, state),
      onLongPress: () => _showMenu(context, state),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(
              color: color.withValues(alpha: todayDone ? 1 : 0.55),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            habit.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (habit.description != null &&
                              habit.description!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              habit.description!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _MetaChip(
                                icon: Icons.local_fire_department_rounded,
                                text: streak >= 2 ? '连续 $streak 天' : '今天开始',
                                color: streak >= 2 ? AppColors.medium : null,
                              ),
                              _MetaChip(
                                icon: Icons.flag_rounded,
                                text: negative
                                    ? '不超 ${habit.negativeTarget ?? 0}${habit.unit ?? '次'}'
                                    : '目标 ${habit.targetCount}${habit.unit ?? '次'}',
                              ),
                              if (habit.frequency != HabitFrequency.daily)
                                TagPill(
                                  text: habit.frequency.label,
                                  color: context.textSecondary,
                                  dense: true,
                                ),
                              if (negative)
                                const TagPill(
                                  text: '反向',
                                  color: AppColors.high,
                                  dense: true,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    _HabitCheckButton(
                      progress: progress,
                      done: todayDone,
                      color: color,
                      text: countText,
                      onTap: () => _toggleToday(context, state),
                    ),
                    if (habit.hasTimer) ...[
                      const SizedBox(width: 6),
                      _HabitCardTimer(
                        habit: habit,
                        color: color,
                        timeText: habit.timerDirection == TimerDirection.reverse
                            ? _fmt(habit.remainingSec)
                            : _fmt(habit.elapsedSec),
                        onStart: () async {
                          Haptics.tick();
                          await state.startHabitTimer(habit);
                          if (!mounted) return;
                          setState(() {});
                          _ensureTicker();
                        },
                        onPause: () async {
                          Haptics.tick();
                          await state.pauseHabitTimer(habit);
                          _stopTicker();
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final d in widget.days)
                      Expanded(
                        child: _DayCell(
                          habit: habit,
                          date: d,
                          color: color,
                          onTap: () => _tapDay(context, state, d),
                          onLongPressAt: (pos) => _showMenu(
                            context,
                            state,
                            date: d,
                            globalPosition: pos,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleToday(BuildContext context, AppState state) async {
    Haptics.tick();
    if (state.habitCompletedToday(widget.habit)) {
      await state.undoTodayCheckIn(widget.habit);
    } else {
      await state.checkInHabit(widget.habit);
      Haptics.success();
    }
  }

  /// 点某个日期格子：今天 = 正常打卡/撤销，过去 = 补打一次（同日多次则累加）。
  Future<void> _tapDay(
    BuildContext context,
    AppState state,
    DateTime date,
  ) async {
    final today = startOfDay(DateTime.now());
    if (date.isAfter(today)) {
      showToast(context, '不能给未来打卡');
      return;
    }
    if (!state.canBackfillOn(date)) {
      showToast(context, '只能补打最近 ${AppState.backfillWindowDays} 天');
      return;
    }
    if (sameDay(date, today)) {
      await _toggleToday(context, state);
      return;
    }
    Haptics.tick();
    final ok = await state.checkHabitForDate(widget.habit, date);
    if (!context.mounted) return;
    if (ok) {
      Haptics.success();
      showUndoToast(
        context,
        message: '已补打 ${date.month}/${date.day}',
        onUndo: () async {
          Haptics.soft();
          await state.uncheckHabitForDate(widget.habit, date);
        },
      );
    }
  }

  void _showEditDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _HabitEditDialog(habit: widget.habit),
    );
  }

  Future<void> _showMenu(
    BuildContext context,
    AppState state, {
    DateTime? date,
    Offset? globalPosition,
  }) async {
    final target = date ?? DateTime.now();
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    // 有手指坐标就贴着手指弹，否则退回卡片上方居中。
    final anchor = globalPosition != null && overlay != null
        ? overlay.globalToLocal(globalPosition)
        : (box != null && overlay != null
              ? overlay.globalToLocal(
                  box.localToGlobal(Offset(box.size.width / 2, 28)),
                )
              : const Offset(20, 80));
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(anchor.dx, anchor.dy, 1, 1),
      Offset.zero & (overlay?.size ?? const Size(360, 640)),
    );
    Haptics.tick();
    final isToday = sameDay(target, DateTime.now());
    final action = await showMenu<String>(
      context: context,
      position: position,
      items: [
        const PopupMenuItem(value: 'edit', child: Text('编辑习惯')),
        if (state.habitValueOn(widget.habit, target) > 0)
          PopupMenuItem(
            value: 'reset',
            child: Text(
              isToday ? '撤销今日打卡' : '撤销 ${target.month}/${target.day} 打卡',
            ),
          ),
      ],
    );
    if (!context.mounted) return;
    if (action == 'edit') _showEditDialog(context);
    if (action == 'reset') {
      final ok = await state.uncheckHabitForDate(widget.habit, target);
      if (ok && context.mounted && !isToday) {
        showToast(context, '已撤销 ${target.month}/${target.day} 打卡');
      }
    }
  }
}

/// 习惯卡片上的计时区域：28x28 ProgressRing（显示计时进度）+ play/pause + 时间文字。
class _HabitCardTimer extends StatelessWidget {
  const _HabitCardTimer({
    required this.habit,
    required this.color,
    required this.timeText,
    required this.onStart,
    required this.onPause,
  });
  final Habit habit;
  final Color color;
  final String timeText;
  final VoidCallback onStart;
  final VoidCallback onPause;

  @override
  Widget build(BuildContext context) {
    final running = habit.timerRunning;
    return PressScale(
      scale: 0.92,
      onTap: running ? onPause : onStart,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: ProgressRing(
              value: habit.timerProgress,
              size: 28,
              stroke: 3,
              color: color,
              trackColor: color.withValues(alpha: 0.16),
              child: Icon(
                running ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 13,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            timeText,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片上的打卡按钮：外圈是今日进度，内圈显示次数/对勾。
class _HabitCheckButton extends StatelessWidget {
  const _HabitCheckButton({
    required this.progress,
    required this.done,
    required this.color,
    required this.onTap,
    this.text,
  });

  final double progress;
  final bool done;
  final Color color;
  final String? text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      scale: 0.9,
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: ProgressRing(
          value: progress,
          size: 44,
          stroke: 4,
          color: color,
          trackColor: color.withValues(alpha: 0.16),
          child: done
              ? Icon(Icons.check_rounded, size: 20, color: color)
              // 目标位数越多文字越宽（如 10000/99999），用 FittedBox 等比缩小，避免被环裁掉。
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      text ?? '+',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: text == null ? 18 : 11,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 卡片上的小号元信息：图标 + 文字。
class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? context.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: tint),
        const SizedBox(width: 3),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, color: tint),
        ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.habit,
    required this.date,
    required this.color,
    required this.onTap,
    required this.onLongPressAt,
  });
  final Habit habit;
  final DateTime date;
  final Color color;
  final VoidCallback onTap;
  final ValueChanged<Offset> onLongPressAt;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final key = dayKey(date);
    final hasLog = state.habitLogs.any(
      (l) => l.habitId == habit.id && l.logDate == key,
    );
    final today = sameDay(date, DateTime.now());
    final isFuture = date.isAfter(startOfDay(DateTime.now()));
    // 超出补打窗口的历史格仍显示打卡结果，但降透明度提示不可再补。
    final outOfWindow = !isFuture && !state.canBackfillOn(date);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPressStart: (details) => onLongPressAt(details.globalPosition),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Opacity(
          opacity: outOfWindow && !hasLog ? 0.45 : 1,
          child: AnimatedContainer(
            duration: Motion.tap,
            curve: Motion.ease,
            height: 24,
            decoration: BoxDecoration(
              color: hasLog
                  ? color.withValues(alpha: outOfWindow ? 0.65 : 0.9)
                  : (isFuture ? Colors.transparent : context.subtleBg),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: today
                    ? color.withValues(alpha: hasLog ? 0 : 0.55)
                    : (isFuture ? context.lineColor : Colors.transparent),
                width: 1.2,
              ),
            ),
            child: hasLog
                ? Icon(
                    Icons.check_rounded,
                    size: 14,
                    color: Colors.white.withValues(alpha: 0.95),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// 目标次数输入：可直接键入数字，也可用 ± 微调（范围 1~99999）。
class _TargetCountField extends StatefulWidget {
  const _TargetCountField({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_TargetCountField> createState() => _TargetCountFieldState();
}

class _TargetCountFieldState extends State<_TargetCountField> {
  late final TextEditingController _ctrl;
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.value}');
    // 失焦时兜底归一：清空或越界时回到合法值。
    _focus.addListener(() {
      if (!_focus.hasFocus) _normalize();
    });
  }

  @override
  void didUpdateWidget(covariant _TargetCountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // ± 微调后同步输入框；用户正在输入时不打断光标。
    if (widget.value != oldWidget.value && !_focus.hasFocus) {
      _ctrl.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _normalize() {
    // 清空、非数字、越界都回到合法区间；纯数字键 + 长度限制已挡住大部分异常输入。
    final parsed = int.tryParse(_ctrl.text);
    final clamped = (parsed ?? widget.value).clamp(
      Habit.minTargetCount,
      Habit.maxTargetCount,
    );
    _ctrl.text = '$clamped';
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  void _step(int delta) {
    final next = (widget.value + delta).clamp(
      Habit.minTargetCount,
      Habit.maxTargetCount,
    );
    _ctrl.text = '$next';
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          onPressed: () => _step(-1),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.remove, size: 18),
        ),
        SizedBox(
          width: 60,
          child: TextField(
            controller: _ctrl,
            focusNode: _focus,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 9),
            ),
            onChanged: (v) {
              final n = int.tryParse(v);
              if (n != null && n >= Habit.minTargetCount) {
                widget.onChanged(
                  n.clamp(Habit.minTargetCount, Habit.maxTargetCount),
                );
              }
            },
            onSubmitted: (_) => _normalize(),
          ),
        ),
        IconButton.filledTonal(
          onPressed: () => _step(1),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add, size: 18),
        ),
      ],
    );
  }
}

/// 习惯提醒时间多选：到点由原生侧弹状态栏通知，通知栏可直接打卡。
class _ReminderTimesField extends StatelessWidget {
  const _ReminderTimesField({required this.times, required this.onChanged});

  final List<String> times;
  final ValueChanged<List<String>> onChanged;

  Future<void> _add(BuildContext context) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
      helpText: '选择提醒时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null) return;
    final label =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    if (times.contains(label)) return;
    Haptics.soft();
    onChanged([...times, label]..sort());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '提醒时间',
              style: TextStyle(fontSize: 12.5, color: context.textPrimary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '到点弹通知，可直接打卡',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: context.textSecondary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final time in times)
              InputChip(
                label: Text(time, style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                onDeleted: () {
                  Haptics.soft();
                  onChanged(times.where((t) => t != time).toList());
                },
                deleteIcon: const Icon(Icons.close_rounded, size: 14),
              ),
            ActionChip(
              avatar: Icon(
                Icons.add_alarm_rounded,
                size: 15,
                color: context.accentColor,
              ),
              label: Text(
                times.isEmpty ? '添加提醒时间' : '再加一个',
                style: const TextStyle(fontSize: 11.5),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () => _add(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _HabitCreateDialog extends StatefulWidget {
  @override
  State<_HabitCreateDialog> createState() => _HabitCreateDialogState();
}

class _HabitCreateDialogState extends State<_HabitCreateDialog> {
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  HabitDirection _direction = HabitDirection.positive;
  HabitFrequency _frequency = HabitFrequency.daily;
  int _target = 1;
  String? _unit;
  int? _projectId;
  List<String> _reminders = const [];
  bool _timerEnabled = false;
  TimerDirection _timerDirection = TimerDirection.reverse;
  int _timerMinutes = 25;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final projects = state.sortedProjects;
    final color = context.accentColor;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '新建习惯',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: '习惯名称',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                decoration: const InputDecoration(
                  labelText: '备注（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('方向', style: TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  SegmentedButton<HabitDirection>(
                    segments: const [
                      ButtonSegment(
                        value: HabitDirection.positive,
                        label: Text('正向'),
                      ),
                      ButtonSegment(
                        value: HabitDirection.negative,
                        label: Text('反向'),
                      ),
                    ],
                    selected: {_direction},
                    onSelectionChanged: (s) =>
                        setState(() => _direction = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('频次', style: TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  SegmentedButton<HabitFrequency>(
                    segments: const [
                      ButtonSegment(
                        value: HabitFrequency.daily,
                        label: Text('每日'),
                      ),
                      ButtonSegment(
                        value: HabitFrequency.weekly,
                        label: Text('每周'),
                      ),
                    ],
                    selected: {_frequency},
                    onSelectionChanged: (s) =>
                        setState(() => _frequency = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('目标', style: TextStyle(fontSize: 12.5)),
                  const SizedBox(width: 10),
                  _TargetCountField(
                    value: _target,
                    onChanged: (v) => setState(() => _target = v),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: TextField(
                      onChanged: (v) => _unit = v.isEmpty ? null : v,
                      decoration: const InputDecoration(
                        hintText: '单位',
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ReminderTimesField(
                times: _reminders,
                onChanged: (v) => setState(() => _reminders = v),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('计时', style: TextStyle(fontSize: 12.5)),
                  const SizedBox(width: 8),
                  Text(
                    _timerEnabled ? '已开启' : '可选',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Switch(
                    value: _timerEnabled,
                    onChanged: (value) {
                      Haptics.soft();
                      setState(() => _timerEnabled = value);
                    },
                  ),
                ],
              ),
              if (_timerEnabled) ...[
                const SizedBox(height: 4),
                SegmentedButton<TimerDirection>(
                  segments: const [
                    ButtonSegment(
                      value: TimerDirection.reverse,
                      label: Text(
                        '反向倒计时',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    ButtonSegment(
                      value: TimerDirection.forward,
                      label: Text(
                        '正向累计',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  selected: {_timerDirection},
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    selectedBackgroundColor: context.accentSurface,
                    selectedForegroundColor: context.accentColor,
                  ),
                  onSelectionChanged: (value) {
                    Haptics.tick();
                    setState(() => _timerDirection = value.first);
                  },
                ),
                const SizedBox(height: 10),
                if (_timerDirection == TimerDirection.reverse) ...[
                  Row(
                    children: [
                      const Text('目标时长', style: TextStyle(fontSize: 12.5)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            hintText: '输入分钟数',
                            suffixText: '分钟',
                          ),
                          controller: TextEditingController(
                            text: '$_timerMinutes',
                          ),
                          onChanged: (value) {
                            final n = int.tryParse(value);
                            if (n != null && n >= 1 && n <= 1440) {
                              setState(() => _timerMinutes = n);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  _timerDirection == TimerDirection.reverse
                      ? '反向倒计时：从 $_timerMinutes 分钟往下减，到点后自动打卡。'
                      : '正向累计：从 0 往上累加，随时暂停记录投入时长，不设目标。',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: context.textSecondary,
                  ),
                ),
              ],
              if (projects.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('所属项目', style: TextStyle(fontSize: 12.5)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<int?>(
                        initialValue: _projectId,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('（不归属）'),
                          ),
                          for (final p in projects)
                            DropdownMenuItem<int?>(
                              value: p.id,
                              child: Text(p.name),
                            ),
                        ],
                        onChanged: (v) => setState(() => _projectId = v),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () async {
                      final title = _titleCtrl.text.trim();
                      if (title.isEmpty) return;
                      await context.read<AppState>().createHabit(
                        title: title,
                        description: _descCtrl.text.trim().isEmpty
                            ? null
                            : _descCtrl.text.trim(),
                        projectId: _projectId,
                        colorValue: color.toARGB32(),
                        direction: _direction,
                        frequency: _frequency,
                        targetCount: _target,
                        unit: _unit,
                        reminderTimes: _reminders,
                        timerDirection:
                            _timerEnabled ? _timerDirection : null,
                        // 正向累计不设时长目标（durationSec=null），反向倒计时存用户输入的分钟数。
                        timerDurationSec: _timerEnabled &&
                                _timerDirection == TimerDirection.reverse
                            ? _timerMinutes * 60
                            : null,
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('创建'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HabitEditDialog extends StatefulWidget {
  const _HabitEditDialog({required this.habit});
  final Habit habit;

  @override
  State<_HabitEditDialog> createState() => _HabitEditDialogState();
}

class _HabitEditDialogState extends State<_HabitEditDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _unitCtrl;
  late HabitDirection _direction;
  late HabitFrequency _frequency;
  late int _target;
  String? _unit;
  int? _projectId;
  late List<String> _reminders;
  late bool _timerEnabled;
  late TimerDirection _timerDirection;
  late int _timerMinutes;

  @override
  void initState() {
    super.initState();
    final h = widget.habit;
    _titleCtrl = TextEditingController(text: h.title);
    _descCtrl = TextEditingController(text: h.description ?? '');
    _unitCtrl = TextEditingController(text: h.unit ?? '');
    _direction = h.direction;
    _frequency = h.frequency;
    _target = h.targetCount;
    _unit = h.unit;
    _projectId = h.projectId;
    _reminders = List<String>.from(h.reminderTimes);
    _timerEnabled = h.hasTimer;
    _timerDirection = h.timerDirection ?? TimerDirection.reverse;
    final savedMin = (h.timerDurationSec ?? 1500) ~/ 60;
    _timerMinutes = savedMin.clamp(1, 1440);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _unitCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final projects = state.sortedProjects;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    '编辑习惯',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '删除',
                    onPressed: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (_) => AlertDialog(
                          title: const Text('确认删除'),
                          content: Text(
                            '「${widget.habit.title}」的全部打卡记录将被清除，删除后可在底部提示中撤销。',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.high,
                              ),
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('删除'),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        Haptics.success();
                        if (!context.mounted) return;
                        final habitId = widget.habit.id;
                        final habitTitle = widget.habit.title;
                        final state = context.read<AppState>();
                        await state.deleteHabit(habitId);
                        if (!context.mounted) return;
                        // 先弹提示再关弹层：提示挂在仍然存活的路由上，计时器才会正常走完。
                        showUndoToast(
                          context,
                          message: '已删除「$habitTitle」',
                          onUndo: () {
                            Haptics.soft();
                            state.restoreHabit(habitId);
                          },
                        );
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.high,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: '习惯名称',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _descCtrl,
                decoration: const InputDecoration(
                  labelText: '备注',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('方向', style: TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  SegmentedButton<HabitDirection>(
                    segments: const [
                      ButtonSegment(
                        value: HabitDirection.positive,
                        label: Text('正向'),
                      ),
                      ButtonSegment(
                        value: HabitDirection.negative,
                        label: Text('反向'),
                      ),
                    ],
                    selected: {_direction},
                    onSelectionChanged: (s) =>
                        setState(() => _direction = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('频次', style: TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  SegmentedButton<HabitFrequency>(
                    segments: const [
                      ButtonSegment(
                        value: HabitFrequency.daily,
                        label: Text('每日'),
                      ),
                      ButtonSegment(
                        value: HabitFrequency.weekly,
                        label: Text('每周'),
                      ),
                    ],
                    selected: {_frequency},
                    onSelectionChanged: (s) =>
                        setState(() => _frequency = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('目标', style: TextStyle(fontSize: 12.5)),
                  const SizedBox(width: 10),
                  _TargetCountField(
                    value: _target,
                    onChanged: (v) => setState(() => _target = v),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: TextField(
                      controller: _unitCtrl,
                      onChanged: (v) => _unit = v.isEmpty ? null : v,
                      decoration: const InputDecoration(
                        hintText: '单位',
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _ReminderTimesField(
                times: _reminders,
                onChanged: (v) => setState(() => _reminders = v),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('计时', style: TextStyle(fontSize: 12.5)),
                  const SizedBox(width: 8),
                  Text(
                    _timerEnabled ? '已开启' : '可选',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Switch(
                    value: _timerEnabled,
                    onChanged: (value) {
                      Haptics.soft();
                      setState(() => _timerEnabled = value);
                    },
                  ),
                ],
              ),
              if (_timerEnabled) ...[
                const SizedBox(height: 4),
                SegmentedButton<TimerDirection>(
                  segments: const [
                    ButtonSegment(
                      value: TimerDirection.reverse,
                      label: Text(
                        '反向倒计时',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    ButtonSegment(
                      value: TimerDirection.forward,
                      label: Text(
                        '正向累计',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  selected: {_timerDirection},
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    selectedBackgroundColor: context.accentSurface,
                    selectedForegroundColor: context.accentColor,
                  ),
                  onSelectionChanged: (value) {
                    Haptics.tick();
                    setState(() => _timerDirection = value.first);
                  },
                ),
                const SizedBox(height: 10),
                if (_timerDirection == TimerDirection.reverse) ...[
                  Row(
                    children: [
                      const Text('目标时长', style: TextStyle(fontSize: 12.5)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            border: OutlineInputBorder(),
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            hintText: '输入分钟数',
                            suffixText: '分钟',
                          ),
                          controller: TextEditingController(
                            text: '$_timerMinutes',
                          ),
                          onChanged: (value) {
                            final n = int.tryParse(value);
                            if (n != null && n >= 1 && n <= 1440) {
                              setState(() => _timerMinutes = n);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  _timerDirection == TimerDirection.reverse
                      ? '反向倒计时：从 $_timerMinutes 分钟往下减，到点后自动打卡。'
                      : '正向累计：从 0 往上累加，随时暂停记录投入时长，不设目标。',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: context.textSecondary,
                  ),
                ),
              ],
              if (projects.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('所属项目', style: TextStyle(fontSize: 12.5)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<int?>(
                        initialValue: _projectId,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('（不归属）'),
                          ),
                          for (final p in projects)
                            DropdownMenuItem<int?>(
                              value: p.id,
                              child: Text(p.name),
                            ),
                        ],
                        onChanged: (v) => setState(() => _projectId = v),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () async {
                      final title = _titleCtrl.text.trim();
                      if (title.isEmpty) return;
                      // 计时参数变化 → 清空正在跑的计时起点，避免改设置时把旧计时续上。
                      final nextDirection =
                          _timerEnabled ? _timerDirection : null;
                      // 正向累计不设时长目标，反向倒计时存用户输入的分钟数。
                      final nextDuration = _timerEnabled &&
                              _timerDirection == TimerDirection.reverse
                          ? _timerMinutes * 60
                          : null;
                      final timerChanged =
                          widget.habit.timerDirection != nextDirection ||
                          widget.habit.timerDurationSec != nextDuration;
                      await context.read<AppState>().updateHabit(
                        widget.habit.copyWith(
                          title: title,
                          description: _descCtrl.text.trim().isEmpty
                              ? null
                              : _descCtrl.text.trim(),
                          direction: _direction,
                          frequency: _frequency,
                          targetCount: _target,
                          unit: _unit,
                          projectId: _projectId,
                          reminderTimes: _reminders,
                          timerDirection: nextDirection,
                          timerDurationSec: nextDuration,
                          timerStartAt: timerChanged ? null : widget.habit.timerStartAt,
                          updatedAt: DateTime.now(),
                        ),
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
