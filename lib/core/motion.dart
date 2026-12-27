import 'package:flutter/animation.dart';

/// 全局动效规范：所有动画时长与曲线统一管理，避免有的快有的慢、生硬不一。
class Motion {
  Motion._();

  // ----------- 时长 -----------
  /// 微反馈（密码点、指示器的形变）。
  static const Duration quick = Duration(milliseconds: 120);

  /// 轻淡入淡出（错误文案、色块选中态）。
  static const Duration fade = Duration(milliseconds: 150);

  /// 瞬时反馈（tap、状态翻转）。
  static const Duration tap = Duration(milliseconds: 160);

  /// 通用过渡（淡入淡出、阴影、颜色）。
  static const Duration transition = Duration(milliseconds: 180);

  /// 进入 / 退出（列表增删、sheet 弹出）。
  static const Duration enter = Duration(milliseconds: 200);

  /// Spring 物理时长（对勾、卡片回弹）。
  static const Duration spring = Duration(milliseconds: 200);

  // ----------- 曲线 -----------
  /// 苹果最爱：起步快、收尾柔。用于绝大部分过渡。
  static const Curve ease = Curves.easeOutCubic;

  /// 弹簧参数：iOS 风格柔回弹——mass 稍大让启动慢一点，damping 稍高让收尾不拖沓。
  static const SpringDescription springDesc = SpringDescription(
    mass: 0.9,
    stiffness: 260,
    damping: 24,
  );
}
