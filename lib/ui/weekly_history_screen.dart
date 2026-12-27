import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/review_snapshot.dart';
import '../state/app_state.dart';
import 'widgets/common.dart';
import 'widgets/week_bar_chart.dart';

/// 历史周列表：只读 review_snapshots（倒序），点开看该周快照详情。
class WeeklyHistoryScreen extends StatelessWidget {
  const WeeklyHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final snapshots = state.snapshots;
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 20, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '历史复盘',
                          style: context.theme.textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          snapshots.isEmpty
                              ? '每周一自动留一份快照'
                              : '${snapshots.length} 份周快照 · 倒序',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: snapshots.isEmpty
                  ? const EmptyState(
                      icon: Icons.history_rounded,
                      title: '还没有历史快照',
                      subtitle: '打开复盘页时会自动为上一周留一份，之后每周都会累积',
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: snapshots.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final snapshot = snapshots[index];
                        return _SnapshotTile(snapshot: snapshot);
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SnapshotTile extends StatelessWidget {
  const _SnapshotTile({required this.snapshot});

  final ReviewSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.cardBg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          Haptics.soft();
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WeeklySnapshotScreen(snapshot: snapshot),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              ProgressRing(
                value: snapshot.taskRate,
                size: 38,
                stroke: 4,
                child: Text(
                  '${(snapshot.taskRate * 100).round()}%',
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      snapshot.rangeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      snapshot.oneLineSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: snapshot.tasksOverdue > 0
                            ? AppColors.danger
                            : context.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: context.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单个历史周：双环 + 柱图 + 一键总结。
///
/// 聚合数字全部来自当周写入的快照（图上标注「历史快照」），
/// 逐日柱图用完成流水按区间还原 —— 流水本身是不可变历史，口径不会漂。
class WeeklySnapshotScreen extends StatelessWidget {
  const WeeklySnapshotScreen({super.key, required this.snapshot});

  final ReviewSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final start = DateTime.tryParse(snapshot.weekStart);
    final rates = start == null
        ? List<double>.filled(7, 0)
        : state
              .weekDailyTaskStatsFor(start)
              .map(
                (d) => d.total == 0 ? 0.0 : (d.done / d.total).clamp(0.0, 1.0),
              )
              .toList();
    final digest = WeekDigest.fromSnapshot(snapshot);
    final summary = state.snapshotSummaryText(snapshot);

    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded, size: 20),
                ),
                Expanded(
                  child: Text(
                    '历史复盘',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.theme.textTheme.headlineMedium,
                  ),
                ),
                const TagPill(
                  text: '历史快照',
                  color: AppColors.warning,
                  dense: true,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              snapshot.rangeLabel,
              style: TextStyle(fontSize: 12, color: context.textSecondary),
            ),
            const SizedBox(height: 2),
            Text(
              '该页数字取自当周保存的快照，不会随后续补打卡或改任务变化',
              style: TextStyle(fontSize: 10.5, color: context.textSecondary),
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SectionCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '任务完成率',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ProgressRing(
                              value: snapshot.taskRate,
                              size: 60,
                              stroke: 6,
                              child: Text(
                                '${(snapshot.taskRate * 100).round()}%',
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${snapshot.tasksDone} / ${snapshot.tasksTotal}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '逾期 ${snapshot.tasksOverdue}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: snapshot.tasksOverdue > 0
                                          ? AppColors.danger
                                          : context.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SectionCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '习惯完成率',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ProgressRing(
                              value: snapshot.habitsCompletionRate.clamp(
                                0.0,
                                1.0,
                              ),
                              size: 60,
                              stroke: 6,
                              color: AppColors.success,
                              child: Text(
                                '${(snapshot.habitsCompletionRate * 100).round()}%',
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '平均连击 ${snapshot.habitsStreakAvg.toStringAsFixed(1)} 天',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '按周结束时的记录计算',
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
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SectionCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '该周任务趋势',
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
                      rates: rates,
                      color: context.accentColor,
                      bg: context.subtleBg,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SectionCard(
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.subtleBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '历史快照',
                          style: TextStyle(
                            fontSize: 10,
                            color: context.textSecondary,
                          ),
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
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                    decoration: BoxDecoration(
                      color: context.subtleBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      summary,
                      style: const TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () async {
                            Haptics.tick();
                            await state.exportSnapshotSummary(snapshot);
                            if (!context.mounted) return;
                            showToast(context, '小结已复制并导出 txt');
                          },
                          icon: const Icon(Icons.copy_rounded, size: 17),
                          label: const Text('复制 / 导出'),
                        ),
                      ),
                    ],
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
