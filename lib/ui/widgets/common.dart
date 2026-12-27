import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/motion.dart';

/// 底部弹层顶部的拖拽把手，所有 modal bottom sheet 共用。
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: context.lineColor,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.onLongPress,
    this.radius = 16,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: context.lineColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    required this.child,
    this.size = 96,
    this.stroke = 8,
    this.color,
    this.trackColor,
  });

  final double value;
  final Widget child;
  final double size;
  final double stroke;
  final Color? color;
  final Color? trackColor;

  @override
  Widget build(BuildContext context) {
    // 圆环的固定边长；父约束更窄或更矮时自动缩小，避免圆环顶破卡片。
    // 宽、高两个方向都要卡：只卡宽度会漏掉横屏/矮卡片里的竖向溢出。
    return LayoutBuilder(
      builder: (context, constraints) {
        final clamped = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
        var actualSize = size;
        if (constraints.hasBoundedWidth) {
          actualSize = math.min(actualSize, constraints.maxWidth);
        }
        if (constraints.hasBoundedHeight) {
          actualSize = math.min(actualSize, constraints.maxHeight);
        }
        actualSize = math.max(0.0, actualSize);
        final effectiveStroke = stroke
            .clamp(2.0, math.max(2.0, actualSize / 4))
            .toDouble();
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: clamped),
          duration: Motion.enter,
          curve: Motion.ease,
          builder: (context, animated, _) {
            return Center(
              child: SizedBox(
                width: actualSize,
                height: actualSize,
                child: CustomPaint(
                  painter: _RingPainter(
                    progress: animated,
                    stroke: effectiveStroke,
                    color: color ?? context.accentColor,
                    track: trackColor ?? context.subtleBg,
                  ),
                  child: Center(child: child),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.stroke,
    required this.color,
    required this.track,
  });

  final double progress;
  final double stroke;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - stroke) / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(rect, -1.570796, 6.283185 * progress, false, paint);
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.stroke != stroke ||
      oldDelegate.track != track;
}

class TagPill extends StatelessWidget {
  const TagPill({
    super.key,
    required this.text,
    required this.color,
    this.icon,
    this.dense = false,
  });

  final String text;
  final Color color;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 7 : 9,
        vertical: dense ? 2.5 : 4,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: context.isDark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: dense ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: context.subtleBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 22, color: context.textSecondary),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: context.textSecondary,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: context.textSecondary),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

class MiniBar extends StatelessWidget {
  const MiniBar({
    super.key,
    required this.value,
    required this.color,
    this.height = 5,
  });

  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final clamped = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Stack(
        children: [
          Container(height: height, color: context.subtleBg),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: clamped),
            duration: Motion.transition,
            curve: Motion.ease,
            builder: (context, animated, _) => FractionallySizedBox(
              widthFactor: animated == 0 ? 0 : animated,
              child: Container(height: height, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

String percentLabel(double value) {
  if (!value.isFinite) return '0%';
  return '${(value * 100).round()}%';
}

void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 撤销提示的序号：连续删除时只让最新一条的兜底定时器生效。
int _undoToastSerial = 0;

/// 删除操作的「撤销」提示，3 秒后自动关闭。
///
/// SnackBar 自带的计时器在无障碍模式（accessibleNavigation）下、
/// 或提示仍挂在即将关闭的路由上时可能不触发，导致提示一直停在那里。
/// 这里额外挂一个兜底定时器，保证提示一定会自动消失。
void showUndoToast(
  BuildContext context, {
  required String message,
  required VoidCallback onUndo,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final serial = ++_undoToastSerial;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            messenger.hideCurrentSnackBar();
            onUndo();
          },
        ),
      ),
    );
  Future<void>.delayed(const Duration(milliseconds: 3200), () {
    if (serial == _undoToastSerial && messenger.mounted) {
      messenger.hideCurrentSnackBar();
    }
  });
}
