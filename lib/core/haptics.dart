import 'package:flutter/services.dart';

/// 触觉反馈统一入口。不同交互用不同强度，避免「每个按钮都震一下」的廉价感。
class Haptics {
  Haptics._();

  /// 完成、撤销 —— 中等力度，给足「办成事」的确认感。
  static Future<void> done() => HapticFeedback.mediumImpact();

  /// 状态推进胶囊、Tab 切换 —— 轻点击感，不抢戏。
  static Future<void> tick() => HapticFeedback.selectionClick();

  /// 切换筛选 / Tab —— 最轻，只给存在反馈。
  static Future<void> soft() => HapticFeedback.lightImpact();

  /// 长按拖拽起手 —— 最沉，传达「模式切换」的重量。
  static Future<void> grab() => HapticFeedback.heavyImpact();

  /// 关键动作（保存 / 新建 / 开启应用锁）。
  static Future<void> success() async {
    await HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 35));
    await HapticFeedback.selectionClick();
  }

  /// 失败 / 校验不通过 —— 双震提示。
  static Future<void> fail() async {
    await HapticFeedback.lightImpact();
    await Future<void>.delayed(const Duration(milliseconds: 45));
    await HapticFeedback.lightImpact();
  }
}
