import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/project.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'widgets/common.dart';

class ProjectsScreen extends StatelessWidget {
  const ProjectsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final projects = state.sortedProjects;
    final unassigned = state.tasks
        .where((task) => task.projectId == null)
        .length;

    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(
        title: const Text('项目管理'),
        actions: [
          IconButton(
            tooltip: '新建项目',
            onPressed: () => showProjectEditor(context),
            icon: const Icon(Icons.add_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: SectionCard(
                      child: Row(
                        children: [
                          _StatBlock(label: '项目', value: '${projects.length}'),
                          Container(width: 1, height: 34, color: context.lineColor),
                          _StatBlock(label: '任务', value: '${state.tasks.length}'),
                          Container(width: 1, height: 34, color: context.lineColor),
                          _StatBlock(label: '未归类', value: '$unassigned'),
                        ],
                      ),
                    ),
                  ),
                ),
                if (projects.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                    sliver: SliverToBoxAdapter(
                      child: SectionCard(
                        child: EmptyState(
                          icon: Icons.folder_open_rounded,
                          title: '还没有项目',
                          subtitle: '用项目归类不同方向的任务，例如「产品迭代」「个人成长」。',
                          action: FilledButton.icon(
                            onPressed: () => showProjectEditor(context),
                            icon: const Icon(Icons.add_rounded, size: 19),
                            label: const Text('新建项目'),
                          ),
                        ),
                      ),
                    ),
                  )
                else ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        '长按拖动可调整优先级 · 点按切换看板 · 右侧图标编辑',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    sliver: SliverReorderableList(
                      itemCount: projects.length,
                      itemBuilder: (context, index) {
                        final p = projects[index];
                        return Padding(
                          key: ValueKey<int>(p.id),
                          padding: const EdgeInsets.only(bottom: 10),
                          child: ReorderableDelayedDragStartListener(
                            index: index,
                            child: _ProjectRow(project: p),
                          ),
                        );
                      },
                      onReorderItem: (oldIndex, newIndex) {
                        Haptics.tick();
                        state.reorderProjects(oldIndex, newIndex);
                      },
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    sliver: SliverToBoxAdapter(
                      child: OutlinedButton.icon(
                        onPressed: () => showProjectEditor(context),
                        icon: const Icon(Icons.add_rounded, size: 19),
                        label: const Text('新建项目'),
                      ),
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

class _StatBlock extends StatelessWidget {
  const _StatBlock({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: context.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({required this.project});

  final Project project;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final tasks = state.tasks
        .where((task) => task.projectId == project.id)
        .toList();
    final done = tasks.where((task) => task.isDone).length;
    final ratio = tasks.isEmpty ? 0.0 : done / tasks.length;
    final selected = state.selectedProjectId == project.id;

    return SectionCard(
      padding: EdgeInsets.zero,
      onTap: () {
        Haptics.soft();
        state.selectProject(project.id);
        Navigator.of(context).pop();
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: project.color.withValues(
                  alpha: context.isDark ? 0.2 : 0.12,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.folder_rounded, size: 18, color: project.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 6),
                        TagPill(
                          text: '当前',
                          color: context.accentColor,
                          dense: true,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Expanded(
                        child: MiniBar(
                          value: ratio,
                          color: project.color,
                          height: 4,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          '${tasks.length} 项 · 已完成 $done',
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
                ],
              ),
            ),
            IconButton(
              tooltip: '编辑项目',
              onPressed: () => showProjectEditor(context, project: project),
              icon: Icon(
                Icons.edit_outlined,
                size: 18,
                color: context.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
