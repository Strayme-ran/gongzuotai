import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/app_theme.dart';
import '../../core/motion.dart';
import 'press_scale.dart';

/// 圆形勾选按钮：按下有弹性回弹，完成时对勾 spring 弹出。
class DoneToggle extends StatefulWidget {
  const DoneToggle({
    super.key,
    required this.done,
    required this.onTap,
    this.color,
  });

  final bool done;
  final VoidCallback onTap;
  final Color? color;

  @override
  State<DoneToggle> createState() => _DoneToggleState();
}

class _DoneToggleState extends State<DoneToggle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(
      vsync: this,
      value: widget.done ? 1 : 0,
      lowerBound: 0.5,
      upperBound: 1.1,
    );
    _anim = CurvedAnimation(parent: _spring, curve: Motion.ease);
  }

  @override
  void didUpdateWidget(covariant DoneToggle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.done == oldWidget.done) return;
    if (widget.done) {
      _spring.animateWith(SpringSimulation(Motion.springDesc, 0.7, 1.1, 0));
    } else {
      _spring.animateTo(0.7, duration: Motion.tap, curve: Motion.ease);
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.color ?? context.accentColor;
    return PressScale(
      onTap: widget.onTap,
      child: SizedBox(
        // 视觉圆点 22dp，但点击热区放到 48dp 以满足可点尺寸规范。
        width: 48,
        height: 48,
        child: Center(
          child: AnimatedBuilder(
            animation: _anim,
            builder: (_, child) =>
                Transform.scale(scale: _anim.value, child: child),
            child: AnimatedContainer(
              duration: Motion.transition,
              curve: Motion.ease,
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.done ? active : Colors.transparent,
                border: Border.all(
                  color: widget.done ? active : context.lineColor,
                  width: 1.6,
                ),
              ),
              child: AnimatedSwitcher(
                duration: Motion.tap,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: animation, child: child),
                ),
                child: widget.done
                    ? const Icon(
                        Icons.check_rounded,
                        key: ValueKey(true),
                        size: 14,
                        color: Colors.white,
                      )
                    : const SizedBox.shrink(key: ValueKey(false)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
