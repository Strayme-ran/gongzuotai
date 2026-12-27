import 'package:flutter/material.dart';

/// 全局配色：浅色为温暖纸感，深色为中性墨色，强调色统一为靛蓝。
class AppColors {
  AppColors._();

  /// 常用颜色的 ARGB 整型值。凡是需要落库的场景（项目色、习惯色、表默认值）
  /// 一律引用这里，避免色值散落在各处硬编码。
  static const accentValue = 0xFF3155D8;
  static const successValue = 0xFF2E9468;
  static const highValue = 0xFFD93F3F;

  static const accent = Color(accentValue);
  static const accentDark = Color(0xFF93A8FF);
  static const danger = Color(0xFFDF4A4A);
  static const warning = Color(0xFFE39A2E);
  static const success = Color(successValue);

  static const high = Color(highValue);
  static const medium = Color(0xFFE39A2E);
  static const low = Color(0xFF7C889B);

  /// 项目色板（10 色，低饱和，适配浅色/深色背景）。
  static const projectPalette = <int>[
    0xFF3155D8,
    0xFF2E9468,
    0xFFE39A2E,
    0xFFD95C7A,
    0xFF7A6BD8,
    0xFF1F8FA3,
    0xFFB87333,
    0xFF6C7A89,
    0xFF3C9E9A,
    0xFFB44BC4,
  ];
}

extension AppThemeX on BuildContext {
  ThemeData get theme => Theme.of(this);
  bool get isDark => theme.brightness == Brightness.dark;

  Color get appBg => isDark ? const Color(0xFF101113) : const Color(0xFFF4F4F1);
  Color get cardBg => isDark ? const Color(0xFF191B1E) : Colors.white;
  Color get subtleBg =>
      isDark ? const Color(0xFF23262B) : const Color(0xFFEFEFEA);
  Color get lineColor =>
      isDark ? const Color(0xFF2B2E34) : const Color(0xFFE5E4DE);
  Color get textPrimary =>
      isDark ? const Color(0xFFECEDEF) : const Color(0xFF17181A);
  Color get textSecondary =>
      isDark ? const Color(0xFF9198A4) : const Color(0xFF71767F);
  Color get accentColor => isDark ? AppColors.accentDark : AppColors.accent;
  Color get accentSurface =>
      isDark ? const Color(0xFF1E2740) : const Color(0xFFE9EDFB);
  Color get columnBg =>
      isDark ? const Color(0xFF15171A) : const Color(0xFFEDEDE8);
}

ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: dark ? AppColors.accentDark : AppColors.accent,
    onPrimary: dark ? const Color(0xFF11162C) : Colors.white,
    primaryContainer: dark ? const Color(0xFF22305C) : const Color(0xFFE9EDFB),
    onPrimaryContainer: dark
        ? const Color(0xFFD8E1FF)
        : const Color(0xFF16224D),
    secondary: dark ? AppColors.accentDark : AppColors.accent,
    onSecondary: dark ? const Color(0xFF11162C) : Colors.white,
    error: AppColors.danger,
    onError: Colors.white,
    surface: dark ? const Color(0xFF191B1E) : Colors.white,
    onSurface: dark ? const Color(0xFFECEDEF) : const Color(0xFF17181A),
    surfaceContainerHighest: dark
        ? const Color(0xFF23262B)
        : const Color(0xFFEFEFEA),
    outline: dark ? const Color(0xFF2B2E34) : const Color(0xFFE5E4DE),
    outlineVariant: dark ? const Color(0xFF23262B) : const Color(0xFFEDEDE8),
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );
  final text = base.textTheme;

  return base.copyWith(
    scaffoldBackgroundColor: dark
        ? const Color(0xFF101113)
        : const Color(0xFFF4F4F1),
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: text.titleSmall?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, height: 1.45),
      bodySmall: text.bodySmall?.copyWith(fontSize: 12.5, height: 1.35),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      labelMedium: text.labelMedium?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    ),
    dividerColor: dark ? const Color(0xFF2B2E34) : const Color(0xFFE5E4DE),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF101113) : const Color(0xFFF4F4F1),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: dark ? const Color(0xFFECEDEF) : const Color(0xFF17181A),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF2B2E34) : const Color(0xFF202226),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF23262B) : const Color(0xFFF3F3EF),
      hintStyle: TextStyle(
        color: dark ? const Color(0xFF7D838E) : const Color(0xFF9A9DA3),
        fontSize: 14,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: dark ? AppColors.accentDark : AppColors.accent,
          width: 1.2,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        side: BorderSide(
          color: dark ? const Color(0xFF3A3E46) : const Color(0xFFDCDBD4),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Colors.black.withValues(alpha: 0.42),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF1D2024) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? (dark ? const Color(0xFF0E1220) : Colors.white)
            : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? (dark ? AppColors.accentDark : AppColors.accent)
            : null,
      ),
    ),
  );
}
