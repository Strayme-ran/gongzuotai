import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/task_item.dart';
import '../services/day_planner.dart';
import '../state/app_state.dart';

/// 排期建议 BottomSheet：展示 DayPlanner 打分 top 3，
/// 每项可直接「开始做」——一键把任务推进到 doing 状态。
void showDayPlannerSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _DayPlannerSheet(),
  );
  // 记下今天已展示过，停止 header 上的脉冲提示。
  context.read<AppState>().markPlannerShownToday();
}

class _DayPlannerSheet extends StatelessWidget {
  const _DayPlannerSheet();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = DayPlanner.suggestDetailed(state);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      decoration: BoxDecoration(
        color: context.appBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: context.lineColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
            child: Row(
              children: [
                Icon(Icons.tips_and_updates_rounded, size: 18, color: context.accentColor),
                const SizedBox(width: 8),
                Text(
                  '今日最该先做',
                  style: context.theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  'Top ${items.length}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 40, 24, 40),
              child: Column(
                children: [
                  Icon(
                    Icons.inbox_rounded,
                    size: 36,
                    color: context.textSecondary.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '暂时没有需要建议的任务',
                    style: TextStyle(color: context.textSecondary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '今日视图里待开始的任务太少了',
                    style: TextStyle(fontSize: 11.5, color: context.textSecondary),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, i) => _SuggestionCard(
                  rank: i + 1,
                  scored: items[i],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.rank, required this.scored});

  final int rank;
  final ScoredTask scored;

  @override
  Widget build(BuildContext context) {
    final task = scored.task;
    final overdue = scored.overdueDays > 0;

    return Container(
      decoration: BoxDecoration(
        color: context.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: overdue
              ? AppColors.danger.withValues(alpha: 0.35)
              : context.lineColor,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 排名徽标
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: rank == 1
                    ? AppColors.high.withValues(alpha: 0.15)
                    : rank == 2
                        ? AppColors.medium.withValues(alpha: 0.15)
                        : context.subtleBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$rank',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: rank == 1
                      ? AppColors.high
                      : rank == 2
                          ? AppColors.medium
                          : context.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            // 标题 + 标签 + 分数
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      // 逾期标签
                      if (overdue)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.danger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            scored.overdueDays == 1
                                ? '昨天逾期'
                                : '逾期 ${scored.overdueDays} 天',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      // 截止时间
                      if (task.dueAt != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.subtleBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            dueLabel(task.dueAt),
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.textSecondary,
                            ),
                          ),
                        ),
                      // 优先级
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: task.priority.color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '${task.priority.label}优先级',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: task.priority.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // 打分明细
                  _ScoreBreakdown(scored: scored),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // [开始做] 按钮
            _StartButton(task: task),
          ],
        ),
      ),
    );
  }
}

class _ScoreBreakdown extends StatelessWidget {
  const _ScoreBreakdown({required this.scored});

  final ScoredTask scored;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[];
    if (scored.overdueDays > 0) parts.add('逾期 ${scored.overdueDays * 20}');
    if (scored.priorityWeight > 0) parts.add('优先级 +${scored.priorityWeight}');
    if (scored.urgency > 0) parts.add('紧迫度 +${scored.urgency}');

    return Row(
      children: [
        Icon(Icons.bar_chart_rounded, size: 11, color: context.textSecondary),
        const SizedBox(width: 3),
        Text(
          '得分 ${scored.score}',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: context.textSecondary,
          ),
        ),
        if (parts.isNotEmpty) ...[
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: context.textSecondary.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StartButton extends StatelessWidget {
  const _StartButton({required this.task});
  final TaskItem task;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        Haptics.grab();
        await context.read<AppState>().moveTask(task, TaskStatus.doing);
        if (!context.mounted) return;
        Haptics.success();
        Navigator.of(context).pop();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: context.accentColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.play_arrow_rounded, size: 15, color: Colors.white),
            SizedBox(width: 3),
            Text(
              '开始',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
