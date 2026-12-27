import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/app_theme.dart';
import 'core/device_tier.dart';
import 'core/haptics.dart';
import 'state/app_state.dart';
import 'ui/dashboard_screen.dart';
import 'ui/home_shell.dart';
import 'ui/habit_screen.dart';
import 'ui/lock_screen.dart';
import 'ui/task_editor_sheet.dart';
import 'ui/weekly_review_screen.dart';

/// 应用入口：全部数据来自本地 SQLite，主题跟随系统深浅色设置。
class GoalDeskApp extends StatelessWidget {
  const GoalDeskApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppState>(
      create: (_) => AppState()..init(),
      child: const _AppRoot(),
    );
  }
}

class _AppRoot extends StatefulWidget {
  const _AppRoot();

  @override
  State<_AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<_AppRoot> with WidgetsBindingObserver {
  static const _autoLockDelay = Duration(seconds: 30);

  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _pausedAt ??= DateTime.now();
      case AppLifecycleState.resumed:
        final pausedAt = _pausedAt;
        _pausedAt = null;
        // 回到前台重新对齐数据：小组件/通知可能在原生侧直接改过库，
        // 同时补算跨零点后需要复位的每日重复任务。
        context.read<AppState>().reloadFromDb();
        if (pausedAt == null) return;
        if (DateTime.now().difference(pausedAt) < _autoLockDelay) return;
        final appState = context.read<AppState>();
        if (appState.settings.lockEnabled && !appState.locked) {
          appState.lockNow();
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '目标工作台',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      scrollBehavior: const _AppScrollBehavior(),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 0.9,
              maxScaleFactor: 1.25,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const _Gate(),
    );
  }
}

/// 全局滚动手感：列表、看板、习惯、复盘统一用 iOS 式回弹，
/// 并去掉安卓的边缘辉光（辉光在深色下反而显脏，且多一层绘制）。
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    if (!state.initialized) return const _SplashScreen();
    if (state.initError != null) {
      return _InitErrorScreen(message: state.initError!);
    }
    if (state.locked) return const LockScreen();
    return const _ResponsiveRoot();
  }
}

/// 响应式根：
/// - phonePortrait / phoneLandscape → 底部导航四 Tab（HomeShell 在手机上自动降为 Tab 模式）
/// - tabletPortrait / tabletLandscape → 全局工作台首页（习惯/任务/项目/看板等模块可长按拖拽排序）
class _ResponsiveRoot extends StatelessWidget {
  const _ResponsiveRoot();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tier = deviceTierOfConstraints(constraints);
        if (tier.isTablet) {
          return const DashboardScreen();
        }
        return const _PhoneRoot();
      },
    );
  }
}

class _PhoneRoot extends StatefulWidget {
  const _PhoneRoot();

  @override
  State<_PhoneRoot> createState() => _PhoneRootState();
}

class _PhoneRootState extends State<_PhoneRoot> {
  int _tab = 0;
  AppState? _state;

  // 默认打开「任务」：执行优先，工作台/复盘是查看与分析。
  static const _pages = [
    HomeShell(), // 任务（默认首屏）
    HabitScreen(), // 习惯
    DashboardScreen(), // 工作台（可长按拖拽排布的全模块首页）
    WeeklyReviewScreen(), // 复盘
  ];

  static const _labels = ['任务', '习惯', '工作台', '复盘'];
  static const _icons = [
    Icons.checklist_rtl_rounded,
    Icons.local_fire_department_rounded,
    Icons.dashboard_customize_rounded,
    Icons.insights_rounded,
  ];

  @override
  void initState() {
    super.initState();
    // 静态快捷方式（长按图标）启动时带过来的动作。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = context.read<AppState>();
      _state = state;
      state.shortcutRequest.addListener(_handleShortcut);
      _handleShortcut();
    });
  }

  @override
  void dispose() {
    _state?.shortcutRequest.removeListener(_handleShortcut);
    super.dispose();
  }

  void _handleShortcut() {
    final state = _state;
    if (state == null || !mounted) return;
    final key = state.shortcutRequest.value;
    if (key == null) return;
    state.shortcutRequest.value = null;
    switch (key) {
      case 'new_task':
        showTaskEditor(context);
      case 'board':
        // 工作台里的「任务看板」入口：切到任务 Tab（第 0 位）。
        setState(() => _tab = 0);
      case 'habits':
        setState(() => _tab = 1);
      case 'review':
        setState(() => _tab = 3);
      case 'today':
        // 早间摘要点进来：回到任务首页并确保停在「今日」视图。
        _state?.selectShowTodayOnly(true);
        setState(() => _tab = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 注意：HomeShell 自己内部也有 LayoutBuilder，
    // 在 < 760 宽度下已经会走 _phoneLayout，所以这里可以直接复用。
    return Scaffold(
      body: IndexedStack(index: _tab, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          if (i != _tab) Haptics.soft();
          setState(() => _tab = i);
        },
        backgroundColor: context.cardBg,
        elevation: 0,
        destinations: [
          for (var i = 0; i < _labels.length; i++)
            NavigationDestination(icon: Icon(_icons[i]), label: _labels[i]),
        ],
      ),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: context.accentColor,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.check_rounded,
                size: 28,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              '目标工作台',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '数据仅保存在本机',
              style: TextStyle(fontSize: 11.5, color: context.textSecondary),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.accentColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InitErrorScreen extends StatelessWidget {
  const _InitErrorScreen({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 38,
                  color: AppColors.danger,
                ),
                const SizedBox(height: 14),
                const Text(
                  '本地数据打开失败',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () => context.read<AppState>().init(),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
