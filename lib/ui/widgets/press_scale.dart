import 'package:flutter/material.dart';

import '../../core/motion.dart';

/// 通用小尺寸按压反馈：按下轻微缩小，松开弹性回弹。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.955,
    this.duration = Motion.tap,
    this.enable = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final Duration duration;
  final bool enable;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    _anim = CurvedAnimation(parent: _ctrl, curve: Motion.ease);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _down() {
    if (!widget.enable) return;
    _ctrl.animateTo(1);
  }

  Future<void> _up() async {
    await _ctrl.animateBack(0, duration: Motion.spring);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.enable ? (_) => _down() : null,
      onTapCancel: widget.enable ? _up : null,
      onTapUp: widget.enable ? (_) => _up() : null,
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (_, child) => Transform.scale(
          scale: 1 - (1 - widget.scale) * _anim.value,
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}
