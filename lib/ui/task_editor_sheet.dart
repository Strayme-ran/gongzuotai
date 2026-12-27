import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/task_item.dart';
import '../services/quick_add_parser.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'widgets/common.dart';

Future<void> showTaskEditor(
  BuildContext context, {
  TaskItem? task,
  TaskStatus initialStatus = TaskStatus.todo,
  int? initialProjectId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => TaskEditorSheet(
      task: task,
      initialStatus: initialStatus,
      initialProjectId: initialProjectId,
    ),
  );
}

class TaskEditorSheet extends StatefulWidget {
  const TaskEditorSheet({
    super.key,
    this.task,
    this.initialStatus = TaskStatus.todo,
    this.initialProjectId,
  });

  final TaskItem? task;
  final TaskStatus initialStatus;
  final int? initialProjectId;

  @override
  State<TaskEditorSheet> createState() => _TaskEditorSheetState();
}

class _TaskEditorSheetState extends State<TaskEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late final TextEditingController _quick;
  late TaskStatus _status;
  late TaskPriority _priority;
  late int? _projectId;
  DateTime? _dueAt;
  late Set<int> _reminders;
  // ---- 限时任务 ----
  late bool _timerEnabled;
  late TimerDirection _timerDirection;
  late int _timerMinutes;
  late bool _repeatDaily;
  bool _saving = false;
  String? _error;
  String? _quickHint;

  bool get _editing => widget.task != null;

  static const List<int> _reminderOptions = [5, 30, 60, 1440];
  static const List<int> _durationOptions = [10, 15, 25, 45, 60];

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _title = TextEditingController(text: task?.title ?? '');
    _notes = TextEditingController(text: task?.notes ?? '');
    _quick = TextEditingController();
    _status = task?.status ?? widget.initialStatus;
    _priority = task?.priority ?? TaskPriority.medium;
    _dueAt = task?.dueAt;
    _reminders = {...?task?.reminderOffsets};
    _timerEnabled = task?.hasTimer ?? false;
    _timerDirection = task?.timerDirection ?? TimerDirection.reverse;
    final savedMin = (task?.timerDurationSec ?? 1500) ~/ 60;
    _timerMinutes = _durationOptions.contains(savedMin) ? savedMin : 25;
    _repeatDaily = task?.repeatDaily ?? false;
    final initial = task?.projectId ?? widget.initialProjectId;
    final exists = context.read<AppState>().projects.any(
      (p) => p.id == initial,
    );
    _projectId = exists ? initial : null;
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _quick.dispose();
    super.dispose();
  }

  /// 解析一句话输入，把识别到的部分回填到下方字段；
  /// 解析失败时按普通标题处理，绝不直接落库。
  void _applyQuickAdd() {
    final raw = _quick.text.trim();
    if (raw.isEmpty) return;
    final state = context.read<AppState>();
    final projects = state.sortedProjects;
    final result = QuickAddParser(
      projectNames: [for (final p in projects) p.name],
    ).parse(raw);

    Haptics.soft();
    final hints = <String>[];
    setState(() {
      _title.text = result.title;
      if (result.dueAt != null) {
        _dueAt = result.dueAt;
        hints.add('截止 ${dueLabel(result.dueAt)}');
      }
      if (result.priority != null) {
        _priority = result.priority!;
        if (result.priority != TaskPriority.medium) {
          hints.add('${result.priority!.label}优先级');
        }
      }
      if (result.repeatDaily) {
        _repeatDaily = true;
        hints.add('每天重复');
      }
      if (result.durationMinutes != null) {
        _timerEnabled = true;
        _timerDirection = TimerDirection.forward;
        _timerMinutes = result.durationMinutes!;
        hints.add('${result.durationMinutes} 分钟');
      }
      if (result.projectMatched && result.projectName != null) {
        final project = projects.firstWhere(
          (p) => p.name.toLowerCase() == result.projectName!.toLowerCase(),
        );
        _projectId = project.id;
        hints.add('#${project.name}');
      } else if (result.projectName != null) {
        hints.add('未找到项目「${result.projectName}」');
      }
      _quickHint = hints.isEmpty
          ? '没有识别到时间 / 项目等信息，已作为标题填入'
          : '已识别：${hints.join(' · ')}';
      _error = null;
    });
    _quick.clear();
  }

  Future<void> _pickDueAt() async {
    final now = DateTime.now();
    final base = _dueAt ?? DateTime(now.year, now.month, now.day, 18, 0);
    final date = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 6),
      helpText: '选择截止日期',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
      helpText: '选择截止时间',
    );
    final chosen = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? base.hour,
      time?.minute ?? base.minute,
    );
    setState(() => _dueAt = chosen);
  }

  Future<void> _newProject() async {
    final project = await showProjectEditor(context);
    if (project != null && mounted) {
      setState(() => _projectId = project.id);
    }
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '请输入任务名称');
      await Haptics.fail();
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    final state = context.read<AppState>();
    final offsets = _reminders.toList()..sort();
    final notes = _notes.text.trim();
    final timerDuration = _timerEnabled ? _timerMinutes * 60 : null;
    final nextDirection = _timerEnabled ? _timerDirection : null;
    // 只有方向/时长真的变了才清空计时起点，避免改标题时把正在跑的计时清零。
    final timerChanged =
        widget.task == null ||
        widget.task!.timerDirection != nextDirection ||
        widget.task!.timerDurationSec != timerDuration;
    try {
      if (_editing) {
        await state.updateTask(
          widget.task!.copyWith(
            title: title,
            notes: notes.isEmpty ? null : notes,
            projectId: _projectId,
            priority: _priority,
            dueAt: _dueAt,
            status: _status,
            reminderOffsets: offsets,
            timerDirection: nextDirection,
            timerDurationSec: timerDuration,
            timerStartAt: timerChanged ? null : widget.task!.timerStartAt,
            repeatDaily: _repeatDaily,
          ),
        );
      } else {
        await state.createTask(
          title: title,
          notes: notes.isEmpty ? null : notes,
          projectId: _projectId,
          priority: _priority,
          dueAt: _dueAt,
          status: _status,
          reminderOffsets: offsets,
          timerDirection: nextDirection,
          timerDurationSec: timerDuration,
          repeatDaily: _repeatDaily,
        );
      }
      if (!mounted) return;
      if (offsets.isNotEmpty && _dueAt != null) {
        await maybeRequestNotificationPermission(context);
      }
      await Haptics.success();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，请重试';
        });
        await Haptics.fail();
      }
    }
  }

  Future<void> _delete() async {
    final task = widget.task!;
    final confirmed = await showConfirmDialog(
      context,
      title: '删除任务',
      message: '删除后可在底部提示中撤销，确定要删除「${task.title}」吗？',
      confirmText: '删除',
      danger: true,
    );
    if (!confirmed || !mounted) return;
    final state = context.read<AppState>();
    await state.deleteTask(task);
    if (!mounted) return;
    // 先弹提示再关弹层：提示挂在仍然存活的路由上，计时器才会正常走完。
    showUndoToast(
      context,
      message: '任务已删除',
      onUndo: () {
        Haptics.soft();
        state.restoreTask(task);
      },
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final projects = state.sortedProjects;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
          child: Container(
            decoration: BoxDecoration(
              color: context.appBg,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(22),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
                  child: Row(
                    children: [
                      Text(
                        _editing ? '编辑任务' : '新建任务',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      if (_editing)
                        IconButton(
                          tooltip: '删除任务',
                          onPressed: _saving ? null : _delete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 21,
                          ),
                          color: AppColors.danger,
                        ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded, size: 21),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!_editing) ...[
                          TextField(
                            controller: _quick,
                            autofocus: true,
                            maxLength: 120,
                            textInputAction: TextInputAction.done,
                            style: const TextStyle(fontSize: 14),
                            onSubmitted: (_) => _applyQuickAdd(),
                            decoration: InputDecoration(
                              hintText: '一句话添加：明天下午3点 写周报 45分钟 #工作 !!',
                              counterText: '',
                              prefixIcon: Icon(
                                Icons.auto_awesome_rounded,
                                size: 18,
                                color: context.accentColor,
                              ),
                              suffixIcon: TextButton(
                                onPressed: _applyQuickAdd,
                                child: const Text('解析'),
                              ),
                            ),
                          ),
                          if (_quickHint != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2, left: 4),
                              child: Text(
                                _quickHint!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.4,
                                  color: context.textSecondary,
                                ),
                              ),
                            ),
                          const SizedBox(height: 6),
                        ],
                        TextField(
                          controller: _title,
                          maxLength: 120,
                          autofocus: false,
                          textInputAction: TextInputAction.next,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                          decoration: const InputDecoration(
                            hintText: '任务名称',
                            counterText: '',
                          ),
                        ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, left: 4),
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.danger,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _notes,
                          maxLines: 3,
                          minLines: 1,
                          maxLength: 500,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(fontSize: 13.5),
                          decoration: const InputDecoration(
                            hintText: '备注（可选）',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 18),
                        _label('归属项目'),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                height: 48,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: context.subtleBg,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int?>(
                                    value: _projectId,
                                    isExpanded: true,
                                    hint: Text(
                                      '未归类',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: context.textSecondary,
                                      ),
                                    ),
                                    icon: Icon(
                                      Icons.expand_more_rounded,
                                      size: 20,
                                      color: context.textSecondary,
                                    ),
                                    items: [
                                      DropdownMenuItem<int?>(
                                        value: null,
                                        child: Text(
                                          '未归类',
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: context.textSecondary,
                                          ),
                                        ),
                                      ),
                                      for (final project in projects)
                                        DropdownMenuItem<int?>(
                                          value: project.id,
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 8,
                                                height: 8,
                                                decoration: BoxDecoration(
                                                  color: project.color,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  project.name,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                    onChanged: (value) =>
                                        setState(() => _projectId = value),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: '新建项目',
                              onPressed: _newProject,
                              style: IconButton.styleFrom(
                                backgroundColor: context.subtleBg,
                              ),
                              icon: const Icon(Icons.add_rounded, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        _label('优先级'),
                        Row(
                          children: [
                            for (final priority in TaskPriority.values)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    right: priority == TaskPriority.high
                                        ? 0
                                        : 8,
                                  ),
                                  child: _SelectTile(
                                    selected: _priority == priority,
                                    onTap: () =>
                                        setState(() => _priority = priority),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 7,
                                          height: 7,
                                          decoration: BoxDecoration(
                                            color: priority.color,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          priority.label,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        _label('状态'),
                        SegmentedButton<TaskStatus>(
                          segments: [
                            for (final status in TaskStatus.values)
                              ButtonSegment(
                                value: status,
                                label: Text(
                                  status.label,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                          ],
                          selected: {_status},
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            selectedBackgroundColor: context.accentSurface,
                            selectedForegroundColor: context.accentColor,
                          ),
                          onSelectionChanged: (value) =>
                              setState(() => _status = value.first),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            _label('每天重复', withPadding: false),
                            const SizedBox(width: 8),
                            Text(
                              _repeatDaily ? '已开启' : '可选',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.textSecondary,
                              ),
                            ),
                            const Spacer(),
                            Switch(
                              value: _repeatDaily,
                              onChanged: (value) {
                                Haptics.soft();
                                setState(() => _repeatDaily = value);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            _label('限时任务', withPadding: false),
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
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              for (final minutes in _durationOptions)
                                FilterChip(
                                  label: Text(
                                    '$minutes 分钟',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: _timerMinutes == minutes,
                                  onSelected: (_) {
                                    Haptics.tick();
                                    setState(() => _timerMinutes = minutes);
                                  },
                                  visualDensity: VisualDensity.compact,
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _timerDirection == TimerDirection.reverse
                                ? '反向倒计时：从 $_timerMinutes 分钟往下减，归零时提醒。适合番茄钟、限时专注。'
                                : '正向累计：从 0 往上累加，满 $_timerMinutes 分钟后显示为达成。适合记录投入时长。',
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.5,
                              color: context.textSecondary,
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        _label('截止时间'),
                        Row(
                          children: [
                            Expanded(
                              child: _SelectTile(
                                selected: _dueAt != null,
                                onTap: _pickDueAt,
                                height: 48,
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.schedule_rounded,
                                      size: 17,
                                      color: context.textSecondary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _dueAt == null
                                            ? '未设置'
                                            : dueLabel(_dueAt),
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          color: _dueAt == null
                                              ? context.textSecondary
                                              : context.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_dueAt != null)
                              TextButton(
                                onPressed: () => setState(() {
                                  _dueAt = null;
                                  _reminders = {};
                                }),
                                child: const Text('清除'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            _label('提醒', withPadding: false),
                            const SizedBox(width: 8),
                            if (_dueAt == null)
                              Text(
                                '设置截止时间后可用',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: context.textSecondary,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final offset in _reminderOptions)
                              FilterChip(
                                label: Text(
                                  reminderOffsetLabel(offset),
                                  style: const TextStyle(fontSize: 12),
                                ),
                                selected: _reminders.contains(offset),
                                onSelected: _dueAt == null
                                    ? null
                                    : (selected) => setState(() {
                                        if (selected) {
                                          _reminders.add(offset);
                                        } else {
                                          _reminders.remove(offset);
                                        }
                                      }),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '提醒由系统 WorkManager 在后台调度，完全离线；选择“提前1天”会在到期前 24 小时提醒。',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.5,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(
                          _saving ? '保存中…' : (_editing ? '保存修改' : '创建任务'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text, {bool withPadding = true}) {
    return Padding(
      padding: EdgeInsets.only(bottom: withPadding ? 8 : 0),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: context.textSecondary,
        ),
      ),
    );
  }
}

class _SelectTile extends StatelessWidget {
  const _SelectTile({
    required this.child,
    required this.selected,
    required this.onTap,
    this.height = 42,
  });

  final Widget child;
  final bool selected;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? context.accentSurface : context.subtleBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? context.accentColor.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
