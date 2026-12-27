import 'package:flutter/material.dart';

/// 设备分档：把 (width, height) 组合分成语义化的档位，
/// 避免代码里散落硬编码的 width > 760 这类魔法数。
///
/// 为什么分四档？——因为宽度单一判断会误伤横屏手机：
/// Pixel 6 横屏是 844×390（宽够，但高只有 390），
/// 如果只看 width ≥ 760 会走平板侧栏+三列，结果高度不够把卡片挤成一条。
enum DeviceTier {
  /// 手机竖屏：宽度 < 760，走底部导航 + Tab 单列看板。
  phonePortrait,

  /// 手机横屏：宽度 ≥ 760 但高度 < 500（横屏手机高度紧张），
  /// 仍然用 Tab 单列看板但可以更宽松地利用横向空间。
  phoneLandscape,

  /// 平板竖屏：宽 ≥ 760 且高 ≥ 500 且宽 < 1100，侧栏 + 两/三列看板。
  tabletPortrait,

  /// 平板横屏 / 桌面：宽 ≥ 1100，侧栏 + 三列看板 + 右侧概览。
  tabletLandscape,
}

extension DeviceTierX on DeviceTier {
  bool get isPhone =>
      this == DeviceTier.phonePortrait || this == DeviceTier.phoneLandscape;
  bool get isTablet =>
      this == DeviceTier.tabletPortrait || this == DeviceTier.tabletLandscape;
  bool get isPortrait =>
      this == DeviceTier.phonePortrait || this == DeviceTier.tabletPortrait;
  bool get isLandscape =>
      this == DeviceTier.phoneLandscape || this == DeviceTier.tabletLandscape;

  /// 给三列看板的最小列宽（每列卡片的下限）。
  double get minKanbanColumnWidth {
    switch (this) {
      case DeviceTier.phonePortrait:
        return double.infinity; // 单列，直接占满
      case DeviceTier.phoneLandscape:
        return 240;
      case DeviceTier.tabletPortrait:
        return 200;
      case DeviceTier.tabletLandscape:
        return 240;
    }
  }
}

/// 根据 MediaQuery 的 size 或 constraints 计算当前档位。
DeviceTier classifyDevice({required double width, required double height}) {
  // 横屏手机：宽够但高不够，单独档（避免被误归类到平板）
  if (width >= 760 && height < 500) {
    return DeviceTier.phoneLandscape;
  }
  if (width >= 1100) {
    return DeviceTier.tabletLandscape;
  }
  if (width >= 760 && height >= 500) {
    return DeviceTier.tabletPortrait;
  }
  return DeviceTier.phonePortrait;
}

/// 直接从 BuildContext 拿 size 算 tier（自动感知横竖屏变化）。
DeviceTier deviceTierOf(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return classifyDevice(width: size.width, height: size.height);
}

/// 直接从 BoxConstraints 算 tier（用于 LayoutBuilder 内，排除刘海等遮挡）。
DeviceTier deviceTierOfConstraints(BoxConstraints constraints) {
  final w = constraints.maxWidth;
  final h = constraints.maxHeight == double.infinity
      ? w * 1.2
      : constraints.maxHeight;
  return classifyDevice(width: w, height: h);
}
