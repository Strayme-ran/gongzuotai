import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/motion.dart';

/// 自绘柱图：7 根柱子代表周一到周日的「当日完成数 / 当日任务总数」。
/// 柱子进场时从底部生长，时长与曲线统一走 [Motion.enter] / [Motion.ease]。
///
/// 抽成公共组件：本周复盘与历史周复盘共用同一个图表，口径与样式不会走偏。
class WeekTaskBarChart extends StatefulWidget {
  const WeekTaskBarChart({
    super.key,
    required this.rates,
    required this.color,
    required this.bg,
  });

  /// 每天 0~1 的完成率，长度 7。
  final List<double> rates;
  final Color color;
  final Color bg;

  @override
  State<WeekTaskBarChart> createState() => _WeekTaskBarChartState();
}

class _WeekTaskBarChartState extends State<WeekTaskBarChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.enter,
  );

  String get _fingerprint =>
      widget.rates.map((r) => r.toStringAsFixed(3)).join(',');

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant WeekTaskBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有数据真的变了才重播，避免页面无关重建时柱子反复闪动。
    if (oldWidget.rates.map((r) => r.toStringAsFixed(3)).join(',') !=
        _fingerprint) {
      _controller
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = ['一', '二', '三', '四', '五', '六', '日'];
    final rates = widget.rates;

    return AnimatedBuilder(
      animation: _controller,
      // 星期标签作为 child 传入：动画每帧只重绘柱子，不重建标签层。
      child: Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Text(
                    labels[i],
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10,
                      color: context.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      builder: (context, child) => CustomPaint(
        painter: _WeekBarPainter(
          rates: rates,
          color: widget.color,
          bg: widget.bg,
          grow: Motion.ease.transform(_controller.value),
        ),
        // 左右不再额外缩进：漆面与下方星期标签共用同一套等宽槽位，保证逐列对齐。
        child: child,
      ),
    );
  }
}

class _WeekBarPainter extends CustomPainter {
  _WeekBarPainter({
    required this.rates,
    required this.color,
    required this.bg,
    required this.grow,
  });

  /// 每天 0~1 的完成率（当天完成数 / 当天任务总数）。
  final List<double> rates;
  final Color color;
  final Color bg;

  /// 0~1 的柱子生长进度。
  final double grow;

  /// 底部星期标签占用的高度。
  static const double _labelHeight = 14;

  /// 底座轨道相对上下边界的内缩量。
  /// 柱子与轨道共用同一个内缩后的矩形，形状才能完全一致。
  static const double _trackInset = 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (rates.isEmpty) return;
    final trackTop = _trackInset;
    final trackBottom = size.height - _labelHeight - _trackInset;
    final trackHeight = trackBottom - trackTop;
    if (trackHeight <= 0) return;

    // 与下方 Expanded 标签完全一致的等宽槽位（标签每列 size.width / 7），
    // 不再额外减 gap，否则越靠右的柱子与标签偏离越多。
    final slot = size.width / rates.length;
    final barWidth = slot * 0.52;
    // 轨道与柱子共用同一个圆角半径，形状严格一致。
    final radius = Radius.circular(barWidth / 2);

    final bgPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = bg;
    final barPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = color;

    for (var i = 0; i < rates.length; i++) {
      final x = i * slot + (slot - barWidth) / 2;

      // 底座：整列淡色轨道，代表该日 100% 的高度
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, trackTop, barWidth, trackHeight),
          radius,
        ),
        bgPaint,
      );

      // 实际柱：高度 = 完成率 × 轨道高度，底边与轨道底边严格对齐，
      // 半径与轨道一致，所以完成率 100% 时两者形状完全重合。
      final ratio = rates[i].clamp(0.0, 1.0);
      if (ratio <= 0) continue;
      final barH = trackHeight * ratio * grow;
      if (barH <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, trackBottom - barH, barWidth, barH),
          radius,
        ),
        barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WeekBarPainter oldDelegate) =>
      oldDelegate.rates.map((r) => r.toStringAsFixed(3)).join(',') !=
          rates.map((r) => r.toStringAsFixed(3)).join(',') ||
      oldDelegate.color != color ||
      oldDelegate.bg != bg ||
      oldDelegate.grow != grow;
}
