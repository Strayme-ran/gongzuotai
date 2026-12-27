import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/task_item.dart';
import '../state/app_state.dart';
import 'kanban_board.dart';
import 'task_editor_sheet.dart';
import 'widgets/common.dart';

/// 全局搜索：标题 / 备注关键词 + 项目 / 状态 / 优先级 / 逾期 / 今日 五维筛选。
///
/// 过滤全部在 [AppState.searchResults] 里完成（UI 不碰数据），
/// 搜索结果直接复用看板卡片，点卡片进编辑器、点勾切换完成状态。
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final TextEditingController _keyword;

  @override
  void initState() {
    super.initState();
    _keyword = TextEditingController(
      text: context.read<AppState>().searchQuery,
    );
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final results = state.searchResults;
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 16, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                  ),
                  Expanded(
                    child: _SearchField(
                      controller: _keyword,
                      hasText: state.searchQuery.isNotEmpty,
                      onChanged: state.setSearchQuery,
                      onClear: () {
                        _keyword.clear();
                        state.setSearchQuery('');
                      },
                    ),
                  ),
                ],
              ),
            ),
            _FilterRow(state: state),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
              child: Row(
                children: [
                  Text(
                    state.searchQuery.trim().isEmpty && !state.hasSearchFilters
                        ? '全部 ${results.length} 项'
                        : '找到 ${results.length} 项',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '点卡片编辑 · 点圆环完成',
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
            Expanded(
              child: results.isEmpty
                  ? _emptyState(context, state)
                  : _results(context, state, results),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context, AppState state) {
    if (state.tasks.isEmpty) {
      return const EmptyState(
        icon: Icons.inbox_rounded,
        title: '还没有任务',
        subtitle: '返回首页点右下角 + 新建第一个任务',
      );
    }
    return EmptyState(
      icon: Icons.search_off_rounded,
      title: '没有找到匹配的任务',
      subtitle: '换个关键词，或少选几个筛选条件试试',
      action: TextButton(
        onPressed: () {
          Haptics.soft();
          _keyword.clear();
          state.resetSearch();
        },
        child: const Text('清除全部条件'),
      ),
    );
  }

  Widget _results(
    BuildContext context,
    AppState state,
    List<TaskItem> results,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 平板：结果列限宽居中，避免一张卡片横跨 1200px 读起来费劲。
        final side = constraints.maxWidth > 760
            ? (constraints.maxWidth - 760) / 2
            : 16.0;
        return ListView.builder(
          padding: EdgeInsets.fromLTRB(side, 2, side, 28),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: results.length,
          itemBuilder: (context, index) {
            final task = results[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TaskCard(
                task: task,
                project: state.projectOf(task.projectId),
                onTap: () {
                  Haptics.soft();
                  showTaskEditor(context, task: task);
                },
                onToggle: () async {
                  Haptics.done();
                  await state.toggleDone(task);
                },
                // 搜索结果跨列，用状态标签补上看板列本来提供的上下文。
                trail: TagPill(
                  text: task.status.label,
                  color: _statusColor(context, task.status),
                  dense: true,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

Color _statusColor(BuildContext context, TaskStatus status) {
  switch (status) {
    case TaskStatus.todo:
      return context.textSecondary;
    case TaskStatus.doing:
      return context.accentColor;
    case TaskStatus.done:
      return AppColors.success;
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.hasText,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool hasText;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.lineColor),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18, color: context.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索任务标题或备注',
                hintStyle: TextStyle(
                  fontSize: 13.5,
                  color: context.textSecondary,
                ),
              ),
            ),
          ),
          if (hasText)
            IconButton(
              tooltip: '清空关键词',
              onPressed: onClear,
              visualDensity: VisualDensity.compact,
              iconSize: 17,
              icon: Icon(Icons.close_rounded, color: context.textSecondary),
            ),
        ],
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _SearchChip(
            label: '今日',
            selected: state.searchTodayOnly,
            onTap: () => state.selectSearchTodayOnly(!state.searchTodayOnly),
          ),
          _SearchChip(
            label: '逾期',
            selected: state.searchOverdueOnly,
            color: AppColors.danger,
            onTap: () =>
                state.selectSearchOverdueOnly(!state.searchOverdueOnly),
          ),
          for (final project in state.sortedProjects)
            _SearchChip(
              label: project.name,
              color: project.color,
              selected: state.searchProjectId == project.id,
              onTap: () => state.selectSearchProject(
                state.searchProjectId == project.id ? null : project.id,
              ),
            ),
          for (final status in TaskStatus.values)
            _SearchChip(
              label: status.label,
              selected: state.searchStatus == status,
              onTap: () => state.selectSearchStatus(
                state.searchStatus == status ? null : status,
              ),
            ),
          for (final priority in TaskPriority.values.reversed)
            _SearchChip(
              label: '${priority.label}优先',
              color: priority.color,
              selected: state.searchPriority == priority,
              onTap: () => state.selectSearchPriority(
                state.searchPriority == priority ? null : priority,
              ),
            ),
          if (state.hasSearchFilters)
            _SearchChip(
              label: '清除筛选',
              icon: Icons.filter_alt_off_rounded,
              muted: true,
              selected: false,
              onTap: state.clearSearchFilters,
            ),
        ],
      ),
    );
  }
}

class _SearchChip extends StatelessWidget {
  const _SearchChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.color,
    this.icon,
    this.muted = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? color;
  final IconData? icon;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? context.accentColor
        : muted
        ? context.textSecondary
        : context.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: SizedBox(
        height: 48,
        child: Center(
          child: Material(
            color: selected ? context.accentSurface : context.cardBg,
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () {
                Haptics.soft();
                onTap();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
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
                    if (icon != null) ...[
                      Icon(icon, size: 14, color: fg),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
