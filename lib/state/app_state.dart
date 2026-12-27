import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/app_formats.dart';
import '../core/app_theme.dart';
import '../data/app_database.dart';
import '../data/models/app_settings.dart';
import '../data/models/dashboard_layout.dart';
import '../data/models/habit.dart';
import '../data/models/habit_log.dart';
import '../data/models/project.dart';
import '../data/models/review_snapshot.dart';
import '../data/models/task_item.dart';
import '../data/models/task_completion.dart';
import '../services/backup_service.dart';
import '../services/crypto_service.dart';
import '../services/native_bridge.dart';
import '../services/reminder_service.dart';
import '../services/sync/sync_service.dart';

class ProjectProgress {
  const ProjectProgress({
    required this.project,
    required this.total,
    required this.done,
    required this.doing,
  });

  final Project project;
  final int total;
  final int done;
  final int doing;

  /// 项目推进率：已完成 + 进行中 都算"推进了"，避免 doing 看起来像没动。
  double get ratio => total == 0 ? 0 : (done + doing) / total;
}

/// 应用唯一状态源：数据全部来自本地 SQLite，不发起任何网络请求。
class AppState extends ChangeNotifier {
  AppState({AppDatabase? database, NativeBridge? nativeBridge})
    : _injectedDb = database,
      native = nativeBridge ?? NativeBridge.instance;

  final AppDatabase? _injectedDb;
  final NativeBridge native;

  late AppDatabase db;
  late ReminderService reminders;
  late BackupService backup;
  late SyncService sync;

  bool initialized = false;
  String? initError;
  bool locked = false;
  bool biometricAvailable = false;
  int? selectedProjectId;

  /// 今日视图：默认进首页就看"今日新建 + 之前未完成"的集合，
  /// 切换到「全部」或「某项目」时置为 false，再点「今日」chip 置回 true。
  bool showTodayOnly = true;

  /// 只看逾期：首页「逾期 N 条」计数条点开进入，和今日/项目过滤叠加。
  bool showOverdueOnly = false;

  /// 通知点击/冷启动需要打开的任务。
  final ValueNotifier<int?> taskToOpen = ValueNotifier<int?>(null);

  /// 静态快捷方式（长按桌面图标）请求：new_task / habits / review。
  final ValueNotifier<String?> shortcutRequest = ValueNotifier<String?>(null);

  List<Project> _projects = const [];
  List<TaskItem> _tasks = const [];
  List<TaskCompletion> _taskCompletions = const [];
  List<ReviewSnapshot> _snapshots = const [];
  List<Habit> _habits = const [];
  List<HabitLog> _habitLogs = const [];
  AppSettings _settings = AppSettings();

  /// 每日重复任务在零点自动重置用的定时器；App 不在前台时靠启动/回前台补算。
  Timer? _midnightTimer;

  /// 当前正在前台计时的实体 id（task.id 或 habit.id），供 Phase 2 桥接原生前台服务用。
  int? _activeTimerId;

  /// 当前计时类型：'task' 或 'habit'，null 表示无。
  String? _activeTimerType;

  List<Project> get projects => _projects;
  List<TaskItem> get tasks => _tasks;
  List<TaskCompletion> get taskCompletions => _taskCompletions;
  List<Habit> get habits => _habits;
  List<HabitLog> get habitLogs => _habitLogs;
  AppSettings get settings => _settings;

  Future<void> init() async {
    initError = null;
    try {
      db = _injectedDb ?? await AppDatabase.open();
      reminders = ReminderService(db, native);
      backup = BackupService(db, reminders);

      _settings = await db.loadAppSettings();
      // 升级/首次安装：出厂默认隐藏的新卡（heatmap/trend_cmp）一次性补进隐藏列表，
      // 保证"新增卡默认不展示，用户自行在「编辑」弹层打开"。
      await _seedReviewHiddenDefaults();
      final hadDeviceInfo =
          _settings.deviceId != null && _settings.deviceName != null;
      _settings.deviceId ??= AppDatabase.newUid();
      _settings.deviceName ??=
          'Android 设备-${_settings.deviceId!.substring(0, 4).toUpperCase()}';
      sync = SyncService(db, deviceName: _settings.deviceName!);
      _projects = await db.loadProjects();
      _tasks = await db.loadTasks();
      _habits = await db.loadHabits();
      _habitLogs = await db.loadHabitLogs();
      _taskCompletions = await db.loadTaskCompletions();
      _snapshots = await db.loadSnapshots();

      // 启动补算：昨天及更早完成的每日任务要回到待开始。
      await rolloverRecurringTasks(notify: false);

      final freshInstall =
          _projects.isEmpty && _tasks.isEmpty && !_settings.seeded;
      if (freshInstall) {
        await _seedDemoData();
        _projects = await db.loadProjects();
        _tasks = await db.loadTasks();
      }
      if (!_settings.seeded) {
        _settings.seeded = true;
        await db.saveAppSettings(_settings);
      } else if (!hadDeviceInfo) {
        await db.saveAppSettings(_settings);
      }

      locked = _settings.lockEnabled;
      if (_settings.lockEnabled && _settings.biometricEnabled) {
        biometricAvailable = await native.biometricAvailable();
      }
      native.bindTaskOpenHandler((taskId) => taskToOpen.value = taskId);
      native.onShortcut = (key) => shortcutRequest.value = key;
      final launchTaskId = await native.takeLaunchTaskId();
      if (launchTaskId > 0) taskToOpen.value = launchTaskId;
      final launchShortcut = await native.takeLaunchShortcut();
      if (launchShortcut != null && launchShortcut.isNotEmpty) {
        shortcutRequest.value = launchShortcut;
      }
      scheduleMidnightRollover();
      // 启动时按最新习惯配置重排提醒（覆盖升级后首次启动、系统清理 Work 的情况）。
      unawaited(reminders.syncHabitReminders());
      // 摘要开关随设置走：关掉时取消明早的 Work，开启时补排。
      unawaited(native.setMorningDigest(_settings.morningDigest));
    } catch (error) {
      initError = '本地数据初始化失败：$error';
    }
    initialized = true;
    notifyListeners();
  }

  /// 小组件/通知在原生侧直接写库后，回到前台把内存状态重新对齐。
  Future<void> reloadFromDb() async {
    if (!initialized) return;
    try {
      _projects = await db.loadProjects();
      _tasks = await db.loadTasks();
      _taskCompletions = await db.loadTaskCompletions();
      _habits = await db.loadHabits();
      _habitLogs = await db.loadHabitLogs();
      _snapshots = await db.loadSnapshots();
      await rolloverRecurringTasks(notify: false);
      notifyListeners();
      _refreshWidgets();
    } catch (_) {
      // 重新加载失败时保持当前内存状态，不影响使用。
    }
  }

  /// 数据变化后通知原生刷新桌面小组件（纯本地，失败不影响主流程）。
  void _refreshWidgets() {
    if (!initialized) return;
    unawaited(native.refreshWidgets());
  }

  // ---------------------------------------------------------------- 查询

  List<Project> get sortedProjects {
    final list = List<Project>.from(_projects);
    list.sort((a, b) {
      final c = a.sortOrder.compareTo(b.sortOrder);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return list;
  }

  /// 习惯列表按 sort_order 排序（已归档习惯仍然置顶在 archived 排序里，
  /// 但习惯页过滤掉 archived 后用户看到的是非归档内按 sort_order 排列）。
  List<Habit> get sortedHabits {
    final list = List<Habit>.from(_habits);
    list.sort((a, b) {
      if (a.archived != b.archived) return a.archived ? 1 : -1;
      final c = a.sortOrder.compareTo(b.sortOrder);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return list;
  }

  Project? projectOf(int? id) {
    if (id == null) return null;
    for (final project in _projects) {
      if (project.id == id) return project;
    }
    return null;
  }

  static int _compareTask(TaskItem a, TaskItem b) {
    final c = a.sortOrder.compareTo(b.sortOrder);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// 用 [next] 覆盖内存中同 id 的任务；统一「改一条、刷新列表」的写法。
  void _replaceTask(TaskItem next) {
    _tasks = [
      for (final item in _tasks)
        if (item.id == next.id) next else item,
    ];
  }

  /// 今天最后一刻 23:59:59：「安排到今天」与每日任务零点重置共用的截止时刻。
  static DateTime endOfToday() {
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(hours: 23, minutes: 59, seconds: 59));
  }

  bool _visible(TaskItem task) {
    // 两个过滤条件独立叠加（AND 逻辑）：今日 + 项目可以同时生效。
    final projectOk =
        selectedProjectId == null || task.projectId == selectedProjectId;
    if (!projectOk) return false;
    if (showOverdueOnly && !isOverdue(task)) return false;
    if (!showTodayOnly) return true;
    return isInTodayView(task);
  }

  /// 逾期：未完成且截止时刻早于今天零点（语义与 `TaskItem.isOverdue` 一致）。
  /// 每日重复任务零点复位后 dueAt 已被推到今天，不会误判成逾期。
  bool isOverdue(TaskItem task) => task.isOverdue;

  /// 当前项目过滤下的逾期数，给首页计数条用（避免条上数字和列表不一致）。
  int get overdueInViewCount => _tasks
      .where(
        (t) =>
            t.isOverdue &&
            (selectedProjectId == null || t.projectId == selectedProjectId),
      )
      .length;

  void selectShowOverdueOnly(bool value) {
    if (showOverdueOnly == value) return;
    showOverdueOnly = value;
    notifyListeners();
  }

  /// 今日视图最终逻辑：
  ///   - 今日新建的（不管状态）
  ///   - 今日完成的（昨天做今天做完也要看得到）
  ///   - 今日截止的（用户主动安排到今天的）
  ///   - 往日遗留未完成的（灰显「补做」，可以随时补回来）
  bool isInTodayView(TaskItem task) {
    final now = DateTime.now();
    if (isToday(task.createdAt)) return true;
    // 每日重复任务零点复位后仍是今天的任务，不该被当成遗留。
    if (task.isDailyRepeat && task.status != TaskStatus.done) return true;
    if (task.completedAt != null && sameDay(task.completedAt!, now)) {
      return true;
    }
    if (task.dueAt != null && sameDay(task.dueAt!, now)) return true;
    return isCarryOverTask(task);
  }

  /// 「往日遗留、今天补做」：未完成，且创建日期或截止时刻早于今天零点。
  /// 这类任务在今日视图里灰显并带「补做」标记，完成后即回到普通样式。
  bool isCarryOverTask(TaskItem task) {
    if (task.status == TaskStatus.done) return false;
    if (task.isDailyRepeat) return false;
    final today = startOfDay(DateTime.now());
    if (startOfDay(task.createdAt).isBefore(today)) return true;
    return task.dueAt != null && task.dueAt!.isBefore(today);
  }

  /// 遗留天数：有截止日就按截止日算，否则按创建日算，最小为 1 天。
  int carryOverDaysOf(TaskItem task) {
    final today = startOfDay(DateTime.now());
    final due = task.dueAt;
    final from = due != null && due.isBefore(today) ? due : task.createdAt;
    final days = today.difference(startOfDay(from)).inDays;
    return days < 1 ? 1 : days;
  }

  /// 当前视图下该任务要显示的补做天数；非今日视图或普通任务返回 0。
  int carryOverDaysInView(TaskItem task) {
    if (!showTodayOnly || !isCarryOverTask(task)) return 0;
    return carryOverDaysOf(task);
  }

  /// 今日视图任务总数（三列合计），给 Chip / 侧栏显示计数用。
  int get todayViewCount => _tasks.where(isInTodayView).length;

  /// 当前视图标题：今日 / 项目 / 今日+项目 / 全部，顶部栏与平板侧栏共用。
  String get viewTitle {
    final project = projectOf(selectedProjectId);
    if (showOverdueOnly) {
      final base = project?.name ?? (showTodayOnly ? '今日任务' : '全部任务');
      return '$base · 逾期';
    }
    if (showTodayOnly && selectedProjectId != null) {
      return '${project?.name ?? ''} · 今日';
    }
    if (showTodayOnly) return '今日任务';
    return project?.name ?? '全部任务';
  }

  /// 「全部」是否处于选中态：非今日视图且没有选中具体项目。
  bool get allTasksSelected => !showTodayOnly && selectedProjectId == null;

  /// 点项目 chip：再点一次已选中的项目即回到「全部」语义（同时退出今日视图）。
  void toggleProject(int projectId) {
    selectProject(selectedProjectId == projectId ? null : projectId);
  }

  /// 今日视图内排序：今天的任务在前 → 往日遗留的「补做」在后；
  /// 各组内部仍按 sortOrder → id 保持用户手动排序。
  int _todayCompare(TaskItem a, TaskItem b) {
    final now = DateTime.now();
    int groupOf(TaskItem t) {
      if (isToday(t.createdAt)) return 0;
      if (t.isDailyRepeat) return 0;
      if (t.completedAt != null && sameDay(t.completedAt!, now)) return 0;
      if (t.dueAt != null && sameDay(t.dueAt!, now)) return 0;
      return 1;
    }

    final ga = groupOf(a), gb = groupOf(b);
    if (ga != gb) return ga.compareTo(gb);
    final c = a.sortOrder.compareTo(b.sortOrder);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  List<TaskItem> tasksFor(TaskStatus status) {
    final list = _tasks
        .where((task) => task.status == status && _visible(task))
        .toList();
    // 逾期置顶：同一列里先看该补的，再按用户手动顺序。
    list.sort((a, b) {
      final oa = isOverdue(a) ? 0 : 1;
      final ob = isOverdue(b) ? 0 : 1;
      if (oa != ob) return oa.compareTo(ob);
      return showTodayOnly ? _todayCompare(a, b) : _compareTask(a, b);
    });
    return list;
  }

  int countFor(TaskStatus status) => tasksFor(status).length;

  int get visibleTaskCount => _tasks.where(_visible).length;

  int taskCountOfProject(int projectId) =>
      _tasks.where((task) => task.projectId == projectId).length;

  /// 选择项目：
  ///   - 选具体项目 → 叠加在「今日」或「全部」之上，不影响 showTodayOnly
  ///   - 选 null（全部） → 同时退出今日视图，作为"回到全部视图"的语义入口
  void selectProject(int? projectId) {
    if (selectedProjectId == projectId &&
        (projectId != null || !showTodayOnly)) {
      return;
    }
    selectedProjectId = projectId;
    if (projectId == null) showTodayOnly = false; // 点"全部"或 toggle 已选中项目回全部时
    notifyListeners();
  }

  void selectShowTodayOnly(bool value) {
    if (showTodayOnly == value) return;
    showTodayOnly = value;
    notifyListeners();
  }

  // ---------------------------------------------------------------- 全局搜索
  // 搜索页用独立的一组筛选状态，不复用首页的 selectedProjectId / showTodayOnly：
  // 否则搜完返回首页，首页视图会被搜索条件悄悄改掉。

  String _searchQuery = '';
  int? _searchProjectId;
  TaskStatus? _searchStatus;
  TaskPriority? _searchPriority;
  bool _searchOverdueOnly = false;
  bool _searchTodayOnly = false;

  String get searchQuery => _searchQuery;
  int? get searchProjectId => _searchProjectId;
  TaskStatus? get searchStatus => _searchStatus;
  TaskPriority? get searchPriority => _searchPriority;
  bool get searchOverdueOnly => _searchOverdueOnly;
  bool get searchTodayOnly => _searchTodayOnly;

  /// 是否设置了任意筛选维度（不含关键词），决定要不要显示「清除筛选」。
  bool get hasSearchFilters =>
      _searchProjectId != null ||
      _searchStatus != null ||
      _searchPriority != null ||
      _searchOverdueOnly ||
      _searchTodayOnly;

  void setSearchQuery(String value) {
    if (_searchQuery == value) return;
    _searchQuery = value;
    notifyListeners();
  }

  void selectSearchProject(int? projectId) {
    if (_searchProjectId == projectId) return;
    _searchProjectId = projectId;
    notifyListeners();
  }

  void selectSearchStatus(TaskStatus? status) {
    if (_searchStatus == status) return;
    _searchStatus = status;
    notifyListeners();
  }

  void selectSearchPriority(TaskPriority? priority) {
    if (_searchPriority == priority) return;
    _searchPriority = priority;
    notifyListeners();
  }

  void selectSearchOverdueOnly(bool value) {
    if (_searchOverdueOnly == value) return;
    _searchOverdueOnly = value;
    notifyListeners();
  }

  void selectSearchTodayOnly(bool value) {
    if (_searchTodayOnly == value) return;
    _searchTodayOnly = value;
    notifyListeners();
  }

  void clearSearchFilters() {
    if (!hasSearchFilters) return;
    _searchProjectId = null;
    _searchStatus = null;
    _searchPriority = null;
    _searchOverdueOnly = false;
    _searchTodayOnly = false;
    notifyListeners();
  }

  /// 清空关键词 + 全部筛选（空态里的「清除条件」用）。
  void resetSearch() {
    if (!hasSearchFilters && _searchQuery.isEmpty) return;
    _searchQuery = '';
    _searchProjectId = null;
    _searchStatus = null;
    _searchPriority = null;
    _searchOverdueOnly = false;
    _searchTodayOnly = false;
    notifyListeners();
  }

  /// 搜索结果：标题 / 备注 LIKE（内存过滤，大小写不敏感，notes 为空安全），
  /// 叠加项目、状态、优先级、逾期、今日五个维度（AND），逾期项仍然置顶。
  List<TaskItem> get searchResults {
    final keyword = _searchQuery.trim().toLowerCase();
    final list = _tasks.where((task) {
      if (_searchProjectId != null && task.projectId != _searchProjectId) {
        return false;
      }
      if (_searchStatus != null && task.status != _searchStatus) return false;
      if (_searchPriority != null && task.priority != _searchPriority) {
        return false;
      }
      if (_searchOverdueOnly && !isOverdue(task)) return false;
      if (_searchTodayOnly && !isInTodayView(task)) return false;
      if (keyword.isEmpty) return true;
      if (task.title.toLowerCase().contains(keyword)) return true;
      return (task.notes ?? '').toLowerCase().contains(keyword);
    }).toList();
    list.sort((a, b) {
      final oa = isOverdue(a) ? 0 : 1;
      final ob = isOverdue(b) ? 0 : 1;
      if (oa != ob) return oa.compareTo(ob);
      return _compareTask(a, b);
    });
    return list;
  }

  /// 项目拖拽排序：根据 ReorderableListView.onReorderItem 回调算完的新顺序一次性落库 + 刷新。
  /// newIndex 已是 Flutter 调整过后的（移除 oldIndex 项后再插入），不用手动再调一次。
  Future<void> reorderProjects(int oldIndex, int newIndex) async {
    final list = List<Project>.from(sortedProjects);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    for (var i = 0; i < list.length; i++) {
      list[i] = list[i].copyWith(sortOrder: i);
    }
    await db.applyProjectOrder(list);
    _projects = list;
    notifyListeners();
  }

  /// 习惯拖拽排序：镜像 reorderProjects 逻辑，按非归档的 sortedHabits 顺序重排。
  Future<void> reorderHabits(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    final list = List<Habit>.from(
      sortedHabits.where((h) => !h.archived),
    );
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex < 0 || newIndex > list.length) return;

    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    for (var i = 0; i < list.length; i++) {
      list[i] = list[i].copyWith(sortOrder: i);
    }

    // 把所有非归档习惯的新 sortOrder 一次性落库；归档习惯保持原值不动。
    await db.applyHabitOrder(list);
    final idMap = {for (final h in list) h.id: h};
    _habits = [
      for (final h in _habits) idMap[h.id] ?? h,
    ];
    notifyListeners();
  }

  /// 同一列内（同 status）的拖拽重排。
  /// 索引基于 [tasksFor] 返回的当前列表（已应用 overdue 分组 + 用户可见过滤），
  /// 重排后给该列所有任务重新编号 sortOrder，保证下次排序尊重新顺序。
  Future<void> reorderTaskInColumn(
    TaskStatus status,
    int oldIndex,
    int newIndex,
  ) async {
    // onReorderItem 已自动调整 newIndex（当 oldIndex < newIndex 时减 1），
    // 但拖到末尾时 newIndex 会等于 oldIndex，直接忽略。
    if (oldIndex == newIndex) return;

    final column = List<TaskItem>.from(tasksFor(status));
    if (oldIndex < 0 || oldIndex >= column.length) return;
    if (newIndex < 0 || newIndex > column.length) return;

    final item = column.removeAt(oldIndex);
    column.insert(newIndex, item);

    // 逾期组内 + 非逾期组内各自编号，不破坏逾期置顶语义。
    final updates = <int, TaskItem>{};
    final overdueList = column.where((t) => isOverdue(t)).toList();
    final normalList = column.where((t) => !isOverdue(t)).toList();
    for (var i = 0; i < overdueList.length; i++) {
      updates[overdueList[i].id] = overdueList[i].copyWith(sortOrder: i);
    }
    for (var i = 0; i < normalList.length; i++) {
      updates[normalList[i].id] = normalList[i].copyWith(sortOrder: 1000 + i);
    }

    _tasks = [for (final t in _tasks) updates[t.id] ?? t];
    notifyListeners();
    await db.applyOrder(updates.values.toList());
  }

  // ---------------------------------------------------------------- 统计

  DateTime get _now => DateTime.now();

  List<TaskItem> get _todayDueTasks => _tasks
      .where((task) => task.dueAt != null && sameDay(task.dueAt!, _now))
      .toList();

  int get todayDueTotal => _todayDueTasks.length;

  int get todayDueDone => _todayDueTasks.where((task) => task.isDone).length;

  int get todayCompletedCount => _tasks
      .where(
        (task) => task.completedAt != null && sameDay(task.completedAt!, _now),
      )
      .length;

  int get overdueCount => _tasks.where((task) => task.isOverdue).length;

  int get doneCount => _tasks.where((task) => task.isDone).length;

  int get doingCount =>
      _tasks.where((task) => task.status == TaskStatus.doing).length;

  int get todoCount =>
      _tasks.where((task) => task.status == TaskStatus.todo).length;

  double get todayRate {
    final due = _todayDueTasks;
    if (due.isNotEmpty) {
      return due.where((task) => task.isDone).length / due.length;
    }
    if (_tasks.isEmpty) return 0;
    return doneCount / _tasks.length;
  }

  List<ProjectProgress> get projectProgresses {
    final result = <ProjectProgress>[];
    for (final project in sortedProjects) {
      final items = _tasks
          .where((task) => task.projectId == project.id)
          .toList();
      if (items.isEmpty) continue;
      result.add(
        ProjectProgress(
          project: project,
          total: items.length,
          done: items.where((task) => task.isDone).length,
          doing: items.where((task) => task.status == TaskStatus.doing).length,
        ),
      );
    }
    result.sort((a, b) => b.total.compareTo(a.total));
    return result;
  }

  // ---------------------------------------------------------------- 任务操作

  Future<TaskItem> createTask({
    required String title,
    String? notes,
    int? projectId,
    TaskPriority priority = TaskPriority.medium,
    DateTime? dueAt,
    TaskStatus status = TaskStatus.todo,
    List<int> reminderOffsets = const [],
    TimerDirection? timerDirection,
    int? timerDurationSec,
    bool repeatDaily = false,
  }) async {
    final now = DateTime.now();
    final column = _tasks.where((task) => task.status == status).toList()
      ..sort(_compareTask);
    final draft = TaskItem(
      id: 0,
      title: title.trim(),
      notes: (notes == null || notes.trim().isEmpty) ? null : notes.trim(),
      projectId: projectId,
      status: status,
      priority: priority,
      dueAt: dueAt,
      completedAt: status == TaskStatus.done ? now : null,
      sortOrder: column.length,
      createdAt: now,
      updatedAt: now,
      reminderOffsets: reminderOffsets,
      timerDirection: timerDirection,
      timerDurationSec: timerDirection == null ? null : timerDurationSec,
      repeatDaily: repeatDaily,
    );
    final id = await db.insertTask(draft);
    final created = draft.copyWith(id: id);
    _tasks = [..._tasks, created];
    notifyListeners();
    _refreshWidgets();
    unawaited(_syncReminders(created));
    return created;
  }

  Future<void> updateTask(TaskItem task) async {
    final now = DateTime.now();
    var next = task.copyWith(updatedAt: now);
    if (next.isDone && next.completedAt == null) {
      next = next.copyWith(completedAt: now);
    } else if (!next.isDone) {
      next = next.copyWith(completedAt: null);
    }
    await db.updateTask(next);
    _replaceTask(next);
    // 完成/撤销时同步维护完成流水（每日任务次日复位也不丢历史）。
    if (!task.isDone && next.isDone) {
      await _recordCompletion(next, next.completedAt ?? now);
      // 任务已完成，倒计时到点提醒不再需要。
      if (next.hasTimer) await native.cancelTimerNotification(next.id);
    } else if (task.isDone && !next.isDone) {
      await _removeLastCompletion(next.id);
    }
    notifyListeners();
    _refreshWidgets();
    unawaited(_syncReminders(next));
  }

  Future<void> _recordCompletion(TaskItem task, DateTime at) async {
    await db.recordCompletion(task, at);
    _taskCompletions = [
      ..._taskCompletions,
      TaskCompletion(
        id: 0,
        taskId: task.id,
        taskTitle: task.title,
        projectId: task.projectId,
        completedAt: at,
      ),
    ];
  }

  Future<void> _removeLastCompletion(int taskId) async {
    await db.removeLastCompletion(taskId);
    final indexes = [
      for (var i = 0; i < _taskCompletions.length; i++)
        if (_taskCompletions[i].taskId == taskId) i,
    ];
    if (indexes.isEmpty) return;
    final next = [..._taskCompletions]..removeAt(indexes.last);
    _taskCompletions = next;
  }

  /// 每日重复任务补算：把「已完成且完成日期早于今天」的重复任务重置回待开始。
  ///
  /// 不依赖后台服务——App 在前台时由零点定时器触发，不在前台时由
  /// 启动流程与回到前台的回调补算，语义始终是「按日期」而非「按运行时长」。
  Future<void> rolloverRecurringTasks({bool notify = true}) async {
    final now = DateTime.now();
    final today = startOfDay(now);
    final pending = _tasks
        .where(
          (task) =>
              task.isRecurring &&
              task.isDone &&
              (task.completedAt == null || task.completedAt!.isBefore(today)),
        )
        .toList();
    if (pending.isEmpty) return;

    for (final task in pending) {
      // 每日重复：完成后次日零点回到「待开始」，截止日自动设为今天。
      final due = DateTime(
        today.year,
        today.month,
        today.day,
        23,
        59,
        59,
        999,
      );
      final next = task.copyWith(
        status: TaskStatus.todo,
        completedAt: null,
        timerStartAt: null,
        dueAt: due,
        updatedAt: now,
      );
      await db.updateTask(next);
      _replaceTask(next);
      unawaited(native.cancelTimerNotification(next.id));
      unawaited(_syncReminders(next));
    }
    if (notify) notifyListeners();
    _refreshWidgets();
  }

  /// 把任务安排到今天：本质是把截止日设为今天 23:59。
  /// 调用后任务自动进入今日视图的今日截止组。
  Future<void> scheduleForToday(TaskItem task) async {
    if (task.id == 0) return;
    final now = DateTime.now();
    // 跳过已经是今天截止的
    if (task.dueAt != null && sameDay(task.dueAt!, now)) return;
    final next = task.copyWith(dueAt: endOfToday(), updatedAt: now);
    await db.updateTask(next);
    _replaceTask(next);
    notifyListeners();
    _refreshWidgets();
    unawaited(_syncReminders(next));
  }

  /// 安排下一次零点重置：定位到明天的 00:00:01，触发后重新排期。
  void scheduleMidnightRollover() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1));
    final delay = nextMidnight.difference(now) + const Duration(seconds: 1);
    _midnightTimer = Timer(delay, () {
      rolloverRecurringTasks();
      scheduleMidnightRollover();
    });
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    super.dispose();
  }

  Future<void> deleteTask(TaskItem task) async {
    try {
      await reminders.cancelTask(task.id);
    } catch (_) {
      // 忽略原生调度失败，继续删除本地数据。
    }
    await db.deleteTask(task.id);
    unawaited(native.cancelTimerNotification(task.id));
    _tasks = _tasks.where((item) => item.id != task.id).toList();
    notifyListeners();
    _refreshWidgets();
  }

  /// 撤销删除：把任务重新放回列表并恢复提醒调度。
  Future<void> restoreTask(TaskItem task) async {
    await db.restoreTask(task.id);
    if (_tasks.any((item) => item.id == task.id)) {
      _replaceTask(task);
    } else {
      _tasks = [..._tasks, task];
    }
    notifyListeners();
    _refreshWidgets();
    unawaited(_syncReminders(task));
  }

  /// 看板拖拽：移动状态并插入到 [beforeTaskId] 之前；为空时放到末尾。
  ///
  /// 乐观更新：先在内存里改完立即 notifyListeners() 让 UI 响应拖拽，
  /// 再异步落库；落库失败时回滚，避免本地 SQLite 极少数失败场景下数据不一致。
  Future<void> moveTask(
    TaskItem task,
    TaskStatus to, {
    int? beforeTaskId,
  }) async {
    if (task.id == 0) return;
    final snapshot = List<TaskItem>.from(_tasks);
    final snapshotCompletions = List<TaskCompletion>.from(_taskCompletions);
    final now = DateTime.now();
    final from = task.status;
    final moved = task.copyWith(
      status: to,
      completedAt: to == TaskStatus.done ? (task.completedAt ?? now) : null,
      updatedAt: now,
    );

    // 1. 在内存中算出目标列的新顺序（含 moved）。
    final target =
        _tasks.where((item) => item.status == to && item.id != task.id).toList()
          ..sort(_compareTask);
    var index = target.length;
    if (beforeTaskId != null) {
      final found = target.indexWhere((item) => item.id == beforeTaskId);
      if (found >= 0) index = found;
    }
    target.insert(index.clamp(0, target.length), moved);

    final updates = <int, TaskItem>{};
    for (var i = 0; i < target.length; i++) {
      updates[target[i].id] = target[i].copyWith(sortOrder: i);
    }

    // 2. 跨状态时还要重新索引源列的排序。
    if (from != to) {
      final source =
          _tasks
              .where((item) => item.status == from && item.id != task.id)
              .toList()
            ..sort(_compareTask);
      for (var i = 0; i < source.length; i++) {
        updates[source[i].id] = source[i].copyWith(sortOrder: i);
      }
    }

    // 3. 先把**所有内存状态**算完：tasks + taskCompletions。
    // 这样 notifyListeners 一次性发出时，所有依赖（weekDigest / dayPlanner / UI）
    // 都能拿到一致的最新值。
    _tasks = [for (final item in _tasks) updates[item.id] ?? item];
    if (from != to) {
      if (to == TaskStatus.done) {
        _taskCompletions = [
          ..._taskCompletions,
          TaskCompletion(
            id: 0,
            taskId: moved.id,
            taskTitle: moved.title,
            projectId: moved.projectId,
            completedAt: moved.completedAt ?? now,
          ),
        ];
      } else if (from == TaskStatus.done) {
        final indexes = [
          for (var i = 0; i < _taskCompletions.length; i++)
            if (_taskCompletions[i].taskId == moved.id) i,
        ];
        if (indexes.isNotEmpty) {
          final next = [..._taskCompletions]..removeAt(indexes.last);
          _taskCompletions = next;
        }
      }
    }
    notifyListeners();

    // 4. 异步落库；本地 SQLite 极快，几乎不会失败，但要有回滚兜底。
    try {
      await db.applyOrder(updates.values.toList());
      if (from != to) {
        if (to == TaskStatus.done) {
          await db.recordCompletion(moved, moved.completedAt ?? now);
        } else if (from == TaskStatus.done) {
          await db.removeLastCompletion(moved.id);
        }
      }
      _refreshWidgets();
      unawaited(_syncReminders(updates[task.id] ?? moved));
    } catch (_) {
      // 落库失败回滚，内存状态与 DB 保持一致。
      _tasks = snapshot;
      _taskCompletions = snapshotCompletions;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> toggleDone(TaskItem task) async {
    final to = task.isDone ? TaskStatus.todo : TaskStatus.done;
    await moveTask(task, to);
  }

  Future<void> _syncReminders(TaskItem task) async {
    try {
      await reminders.syncTask(task);
    } catch (_) {
      // 提醒失败不影响任务数据本身。
    }
  }

  // ---------------------------------------------------------------- 项目操作

  Future<Project> createProject(String name, int colorValue) async {
    var order = 0;
    for (final project in _projects) {
      if (project.sortOrder >= order) order = project.sortOrder + 1;
    }
    final draft = Project(
      id: 0,
      name: name.trim(),
      colorValue: colorValue,
      sortOrder: order,
      createdAt: DateTime.now(),
    );
    final id = await db.insertProject(draft);
    final created = draft.copyWith(id: id);
    _projects = [..._projects, created];
    notifyListeners();
    return created;
  }

  Future<void> updateProject(Project project) async {
    await db.updateProject(project);
    _projects = [
      for (final item in _projects)
        if (item.id == project.id) project else item,
    ];
    notifyListeners();
  }

  Future<void> deleteProject(int projectId) async {
    await db.deleteProject(projectId);
    _projects = _projects.where((item) => item.id != projectId).toList();
    final now = DateTime.now();
    _tasks = [
      for (final task in _tasks)
        task.projectId == projectId
            ? task.copyWith(projectId: null, updatedAt: now)
            : task,
    ];
    if (selectedProjectId == projectId) selectedProjectId = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------- 应用锁

  Future<bool> verifyPin(String pin) async {
    final salt = _settings.pinSalt;
    final hash = _settings.pinHash;
    if (salt == null || hash == null) return false;
    final actual = await CryptoService.hashPin(pin, salt);
    return CryptoService.constantTimeEquals(actual, hash);
  }

  Future<void> enableLock(String pin) async {
    final salt = CryptoService.newSalt();
    final hash = await CryptoService.hashPin(pin, salt);
    _settings
      ..pinSalt = salt
      ..pinHash = hash
      ..lockEnabled = true;
    await db.saveAppSettings(_settings);
    locked = false;
    biometricAvailable = await native.biometricAvailable();
    notifyListeners();
  }

  Future<void> changePin(String pin) async {
    final salt = CryptoService.newSalt();
    final hash = await CryptoService.hashPin(pin, salt);
    _settings
      ..pinSalt = salt
      ..pinHash = hash;
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  Future<void> disableLock() async {
    _settings
      ..lockEnabled = false
      ..biometricEnabled = false
      ..pinSalt = null
      ..pinHash = null;
    await db.saveAppSettings(_settings);
    locked = false;
    notifyListeners();
  }

  Future<bool> setBiometricEnabled(bool enabled) async {
    if (enabled) {
      if (!_settings.lockEnabled) return false;
      biometricAvailable = await native.biometricAvailable();
      if (!biometricAvailable) return false;
    }
    _settings.biometricEnabled = enabled;
    await db.saveAppSettings(_settings);
    notifyListeners();
    return true;
  }

  void lockNow() {
    if (!_settings.lockEnabled) return;
    locked = true;
    notifyListeners();
  }

  void unlock() {
    if (!locked) return;
    locked = false;
    notifyListeners();
  }

  Future<bool> unlockWithBiometric() async {
    if (!_settings.biometricEnabled) return false;
    final ok = await native.authenticateBiometric();
    if (ok) unlock();
    return ok;
  }

  // ---------------------------------------------------------------- 数据安全

  Future<String> exportBackup(String password) async {
    final bytes = await backup.createEncrypted(password);
    final name = '目标工作台备份-${backupStamp(DateTime.now())}.gzb';
    final saved = await native.exportFile(fileName: name, bytes: bytes);
    if (!saved) throw const BackupException('未能写入所选位置，请重试');
    return '$name（${fileSizeLabel(bytes.length)}）';
  }

  Future<void> restoreBackup(Uint8List bytes, String password) async {
    await backup.restore(bytes, password);
    _projects = await db.loadProjects();
    _tasks = await db.loadTasks();
    _taskCompletions = await db.loadTaskCompletions();
    _habits = await db.loadHabits();
    _habitLogs = await db.loadHabitLogs();
    selectedProjectId = null;
    notifyListeners();
    _refreshWidgets();
  }

  /// 局域网同步完成后重新读取本地数据，并重新登记任务提醒。
  Future<void> refreshAfterSync() async {
    _projects = await db.loadProjects();
    _tasks = await db.loadTasks();
    _habits = await db.loadHabits();
    _habitLogs = await db.loadHabitLogs();
    if (selectedProjectId != null && projectOf(selectedProjectId) == null) {
      selectedProjectId = null;
    }
    notifyListeners();
    try {
      await reminders.resyncAll();
    } catch (_) {
      // 原生提醒登记失败不影响已同步的数据。
    }
  }

  Future<void> clearAllData() async {
    try {
      await reminders.cancelAll();
    } catch (_) {
      // 忽略原生取消失败。
    }
    await db.clearAllData();
    _projects = const [];
    _tasks = const [];
    _taskCompletions = const [];
    _habits = const [];
    _habitLogs = const [];
    // 设备标识属于本机配置，不随用户数据清空。
    _settings = AppSettings(
      seeded: true,
      deviceId: _settings.deviceId,
      deviceName: _settings.deviceName,
    );
    await db.saveAppSettings(_settings);
    selectedProjectId = null;
    locked = false;
    notifyListeners();
    _refreshWidgets();
  }

  Future<bool> notificationPermission() => native.notificationPermission();

  Future<bool> requestNotificationPermission() =>
      native.requestNotificationPermission();

  Future<bool> batteryWhitelist() => native.batteryWhitelist();

  Future<bool> openBatterySettings() => native.openBatteryOptimizationSettings();

  /// 早间摘要开关：先落库再让原生排/取消每天 08:00 的通知。
  Future<void> setMorningDigest(bool value) async {
    if (_settings.morningDigest == value) return;
    _settings.morningDigest = value;
    await db.saveAppSettings(_settings);
    notifyListeners();
    await native.setMorningDigest(value);
  }

  Future<void> setEveningReview(bool value) async {
    if (_settings.eveningReview == value) return;
    _settings.eveningReview = value;
    await db.saveAppSettings(_settings);
    notifyListeners();
    await native.setEveningReview(value);
  }

  Future<void> setDayPlanner(bool value) async {
    if (_settings.dayPlanner == value) return;
    _settings.dayPlanner = value;
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 标记今日排期建议已展示（每日首次打开的脉冲提示用）。
  Future<void> markPlannerShownToday() async {
    final today = dayKey(DateTime.now());
    if (_settings.lastPlannerShownDate == today) return;
    _settings.lastPlannerShownDate = today;
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 今天是否还没看过排期建议的脉冲提示。
  bool get showPlannerPulse {
    if (!_settings.dayPlanner) return false;
    final today = dayKey(DateTime.now());
    return _settings.lastPlannerShownDate != today;
  }

  // ---------------------------------------------------------------- 工作台排版

  /// 工作台可见模块（按用户排版顺序）。
  /// 未自定义过（order 为空）时用默认顺序；未知 id 与用户隐藏的模块一律过滤。
  List<DashboardSection> get dashboardVisibleSections {
    final known = {for (final s in DashboardLayout.all) s.id};
    final hidden = _settings.dashboardHidden.toSet();
    final order = _settings.dashboardOrder.isEmpty
        ? DashboardLayout.defaultOrder
        : _settings.dashboardOrder;
    return [
      for (final id in order)
        if (known.contains(id) && !hidden.contains(id))
          DashboardLayout.sectionOf(id),
    ];
  }

  /// 某模块当前是否可见。
  bool isDashboardSectionVisible(String id) =>
      !_settings.dashboardHidden.contains(id);

  /// 工作台卡片长按拖拽排序：只重排可见模块，
  /// 隐藏模块保持原相对顺序追加在末尾，一次落库。
  Future<void> reorderDashboard(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    final visible = dashboardVisibleSections;
    if (oldIndex < 0 || oldIndex >= visible.length) return;
    if (newIndex < 0 || newIndex > visible.length) return;

    final list = List<DashboardSection>.from(visible);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);

    final order = _settings.dashboardOrder.isEmpty
        ? DashboardLayout.defaultOrder
        : _settings.dashboardOrder;
    final hiddenIds = [
      for (final id in order)
        if (_settings.dashboardHidden.contains(id)) id,
    ];
    _settings.dashboardOrder = [...list.map((s) => s.id), ...hiddenIds];
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 显示 / 隐藏某个工作台模块。
  Future<void> setDashboardSectionVisible(String id, bool visible) async {
    if (!DashboardLayout.all.any((s) => s.id == id)) return;
    final hidden = List<String>.from(_settings.dashboardHidden);
    if (visible) {
      if (!hidden.remove(id)) return;
    } else {
      if (hidden.contains(id)) return;
      hidden.add(id);
    }
    _settings.dashboardHidden = hidden;
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 恢复默认排版：所有模块按默认顺序重新显示。
  Future<void> resetDashboardLayout() async {
    _settings.dashboardOrder = List.of(DashboardLayout.defaultOrder);
    _settings.dashboardHidden = const [];
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 复盘排版

  /// 每周复盘页区块的默认顺序（与 WeeklyReviewScreen 的区块一一对应）。
  /// 信息密度集中在复盘页：任务/习惯完成率 → 习惯时长 → 连击 → 习惯热力图
  /// → 项目推进 → 趋势图 → 周对比 → 一键总结。
  /// 4.2.0 的 dual_ring（双环合一）已拆分为 task_rate + habit_rate 两张独立卡。
  /// heatmap / trend_cmp 是新增卡，出厂默认隐藏（见 reviewDefaultHidden），
  /// 用户到「编辑」弹层自行打开后才展示，位置即此处默认序。
  static const List<String> reviewDefaultOrder = [
    'task_rate',
    'habit_rate',
    'habit_duration',
    'streak',
    'heatmap',
    'project',
    'chart',
    'trend_cmp',
    'summary',
  ];

  /// 出厂默认隐藏的复盘区块：新增卡默认不打扰老用户，自行到「编辑」弹层打开。
  static const List<String> reviewDefaultHidden = ['heatmap', 'trend_cmp'];

  /// 复盘页区块顺序（未知 id 过滤；老用户缺的新区块自动补到末尾，
  /// 保证升级后新卡片一定出现，用户可再拖到想放的位置）。
  /// 老版本 dual_ring 双环卡自动原位展开为 task_rate + habit_rate，顺序不丢。
  List<String> get reviewOrder {
    final known = reviewDefaultOrder.toSet();
    final expanded = <String>[];
    for (final id in _settings.reviewOrder) {
      if (id == 'dual_ring') {
        expanded.addAll(['task_rate', 'habit_rate']);
      } else if (known.contains(id)) {
        expanded.add(id);
      }
    }
    // 去重并补全缺失的默认区块（追加到末尾，不影响已有顺序）。
    final stored = <String>[];
    for (final id in expanded) {
      if (!stored.contains(id)) stored.add(id);
    }
    for (final id in reviewDefaultOrder) {
      if (!stored.contains(id)) stored.add(id);
    }
    if (stored.isNotEmpty) return stored;
    return List.of(reviewDefaultOrder);
  }

  /// 出厂默认隐藏的新复盘卡一次性补进 reviewHidden（升级后不自动出现）。
  Future<void> _seedReviewHiddenDefaults() async {
    final missing = reviewDefaultHidden
        .where((id) => !_settings.reviewHidden.contains(id))
        .toList();
    if (missing.isEmpty) return;
    _settings.reviewHidden = [..._settings.reviewHidden, ...missing];
    await db.saveAppSettings(_settings);
  }

  /// 某复盘区块当前是否可见（用户可在「编辑」弹层中隐藏）。
  bool isReviewSectionVisible(String id) =>
      !_settings.reviewHidden.contains(id);

  /// 显示 / 隐藏某个复盘区块。
  Future<void> setReviewSectionVisible(String id, bool visible) async {
    if (!reviewDefaultOrder.contains(id)) return;
    final hidden = List<String>.from(_settings.reviewHidden);
    if (visible) {
      if (!hidden.remove(id)) return;
    } else {
      if (hidden.contains(id)) return;
      hidden.add(id);
    }
    _settings.reviewHidden = hidden;
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 复盘页区块长按拖拽排序，顺序落库。
  /// 复盘页区块长按拖拽排序。
  /// [visibleIds] 是当前屏幕上实际渲染的区块 id 序列（条件隐藏的区块不在内），
  /// 由 WeeklyReviewScreen 传入，避免"隐藏区块导致索引错位"：
  /// 拖拽只重排可见区块，隐藏区块（如无项目时）保持原相对顺序追加在末尾。
  Future<void> reorderReview(
    int oldIndex,
    int newIndex,
    List<String> visibleIds,
  ) async {
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= visibleIds.length) return;
    if (newIndex < 0 || newIndex > visibleIds.length) return;

    final ids = List<String>.from(visibleIds);
    final item = ids.removeAt(oldIndex);
    ids.insert(newIndex, item);

    // 合并当前不在可见序列里的区块（条件隐藏项），保持原相对顺序。
    final hidden = [
      for (final id in reviewOrder)
        if (!ids.contains(id)) id,
    ];
    _settings.reviewOrder = [...ids, ...hidden];
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 直接设置复盘区块顺序（用于测试与迁移场景；未知 id 在 getter 中被过滤）。
  Future<void> setReviewOrder(List<String> order) async {
    _settings.reviewOrder = List<String>.from(order);
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  /// 恢复复盘页默认排版：顺序回默认，显隐回出厂（已有卡全部显示，
  /// 出厂默认隐藏的新卡 heatmap / trend_cmp 保持隐藏）。
  Future<void> resetReviewLayout() async {
    _settings.reviewOrder = const [];
    _settings.reviewHidden = List.of(reviewDefaultHidden);
    await db.saveAppSettings(_settings);
    notifyListeners();
  }

  // ---------------------------------------------------------------- 习惯

  Future<Habit> createHabit({
    required String title,
    String? description,
    int? projectId,
    required int colorValue,
    HabitFrequency frequency = HabitFrequency.daily,
    int targetCount = 1,
    String? unit,
    HabitDirection direction = HabitDirection.positive,
    int? negativeTarget,
    List<String> reminderTimes = const [],
    DateTime? startDate,
    TimerDirection? timerDirection,
    int? timerDurationSec,
  }) async {
    final now = DateTime.now();
    final draft = Habit(
      id: 0,
      title: title.trim(),
      description: description?.trim(),
      projectId: projectId,
      colorValue: colorValue,
      frequency: frequency,
      targetCount: targetCount,
      unit: unit,
      direction: direction,
      negativeTarget: negativeTarget,
      reminderTimes: reminderTimes,
      startDate: dayKey(startDate ?? now),
      archived: false,
      createdAt: now,
      updatedAt: now,
      timerDirection: timerDirection,
      timerDurationSec: timerDurationSec,
    );
    final id = await db.insertHabit(draft);
    final created = draft.copyWith(id: id);
    _habits = [..._habits, created];
    notifyListeners();
    unawaited(reminders.syncHabitReminders());
    _refreshWidgets();
    return created;
  }

  Future<void> updateHabit(Habit habit) async {
    await db.updateHabit(habit);
    _habits = [
      for (final h in _habits)
        if (h.id == habit.id) habit else h,
    ];
    notifyListeners();
    unawaited(reminders.syncHabitReminders());
    _refreshWidgets();
  }

  Future<void> deleteHabit(int habitId) async {
    await db.deleteHabit(habitId);
    _habits = _habits.where((h) => h.id != habitId).toList();
    _habitLogs = _habitLogs.where((l) => l.habitId != habitId).toList();
    notifyListeners();
    unawaited(reminders.syncHabitReminders());
    _refreshWidgets();
  }

  /// 撤销删除习惯：连同打卡记录一起恢复。
  Future<void> restoreHabit(int habitId) async {
    await db.restoreHabit(habitId);
    _habits = await db.loadHabits();
    _habitLogs = await db.loadHabitLogs();
    notifyListeners();
    unawaited(reminders.syncHabitReminders());
    _refreshWidgets();
  }

  /// 某习惯在指定日期的全部打卡记录（习惯日志按天聚合的统一入口）。
  List<HabitLog> _logsOn(Habit habit, DateTime day) {
    final key = dayKey(day);
    return [
      for (final log in _habitLogs)
        if (log.habitId == habit.id && log.logDate == key) log,
    ];
  }

  /// 某习惯在指定日期是否已完成目标（考虑方向：正向看 value>=targetCount，反向看 value<=negativeTarget）。
  bool habitCompletedOn(Habit habit, DateTime day) {
    final logs = _logsOn(habit, day);
    if (logs.isEmpty) return false;
    final sum = logs.fold<double>(0, (s, l) => s + (l.value ?? 1));
    if (habit.direction == HabitDirection.negative) {
      return sum <= (habit.negativeTarget ?? 0);
    }
    return sum >= habit.targetCount;
  }

  bool habitCompletedToday(Habit habit) =>
      habitCompletedOn(habit, DateTime.now());

  /// 指定日期的累计值（正向/反向都看 value 累加）。
  double habitValueOn(Habit habit, DateTime day) {
    final logs = _logsOn(habit, day);
    return logs.fold<double>(0, (s, l) => s + (l.value ?? 1));
  }

  double habitTodayValue(Habit habit) => habitValueOn(habit, DateTime.now());

  /// 打卡（upsert：同习惯同日期覆盖）。今天是 `checkHabitForDate` 的常规入口。
  Future<void> checkInHabit(Habit habit, {double? value, String? note}) async {
    await checkHabitForDate(habit, DateTime.now(), value: value, note: note);
  }

  /// 给指定日期打卡；补打卡与当日打卡共用一条写库路径，只换 `log_date`。
  /// 未来日期直接拒绝（返回 false），由 UI 给出提示。
  Future<bool> checkHabitForDate(
    Habit habit,
    DateTime date, {
    double? value,
    String? note,
  }) async {
    final target = startOfDay(date);
    if (target.isAfter(startOfDay(DateTime.now()))) return false;
    final now = DateTime.now();
    final existing = _logsOn(habit, target);
    final newValue = (value ?? 1);
    final sum = existing.isNotEmpty
        ? (existing.first.value ?? 0) + newValue
        : newValue;
    // 正向习惯单日封顶 targetCount，避免连点把「8/8」打成「12/8」；
    // 反向习惯不做上限（超限本身就是要看到的信号）。
    final capped = habit.direction == HabitDirection.positive
        ? sum.clamp(
            0.0,
            (habit.targetCount <= 0 ? 1 : habit.targetCount).toDouble(),
          )
        : sum;
    final log = HabitLog(
      id: existing.isNotEmpty ? existing.first.id : 0,
      habitId: habit.id,
      logDate: dayKey(target),
      // value 可能为 null（纯布尔打卡或跨设备同步来的记录），用 0 兜底避免空指针。
      value: capped,
      note: note,
      createdAt: now,
    );
    await db.upsertHabitLog(log);
    _habitLogs = await db.loadHabitLogs();
    notifyListeners();
    _refreshWidgets();
    return true;
  }

  /// 撤销今日打卡。
  Future<void> undoTodayCheckIn(Habit habit) async {
    await uncheckHabitForDate(habit, DateTime.now());
  }

  /// 撤销指定日期的打卡（整天记录一并删除）；未来日期无记录可撤，直接返回 false。
  Future<bool> uncheckHabitForDate(Habit habit, DateTime date) async {
    final day = startOfDay(date);
    final existing = _logsOn(habit, day);
    if (existing.isEmpty) return false;
    for (final log in existing) {
      await db.deleteHabitLog(log.id);
    }
    final key = dayKey(day);
    _habitLogs = _habitLogs
        .where((l) => !(l.habitId == habit.id && l.logDate == key))
        .toList();
    notifyListeners();
    _refreshWidgets();
    return true;
  }

  /// 恢复指定日期的习惯打卡值（用于 undo：把已累加的值恢复到之前的快照）。
  /// [value] 为 null 或 <=0 时等价于 uncheck（删掉当天日志）。
  Future<void> restoreHabitLogValue(
    Habit habit,
    DateTime date,
    double? value,
  ) async {
    final day = startOfDay(date);
    final key = dayKey(day);
    final existing = _logsOn(habit, day);
    final now = DateTime.now();
    if (value == null || value <= 0) {
      for (final log in existing) {
        await db.deleteHabitLog(log.id);
      }
    } else {
      final log = HabitLog(
        id: existing.isNotEmpty ? existing.first.id : 0,
        habitId: habit.id,
        logDate: key,
        value: value,
        note: existing.isNotEmpty ? existing.first.note : null,
        createdAt: existing.isNotEmpty ? existing.first.createdAt : now,
      );
      await db.upsertHabitLog(log);
    }
    _habitLogs = await db.loadHabitLogs();
    notifyListeners();
    _refreshWidgets();
  }

  /// 补打卡窗口：UI 默认只开放最近 14 天，更早的周可查看但不可补打。
  static const int backfillWindowDays = 14;

  bool canBackfillOn(DateTime day) {
    final today = startOfDay(DateTime.now());
    final target = startOfDay(day);
    if (target.isAfter(today)) return false;
    return today.difference(target).inDays < backfillWindowDays;
  }

  /// 连续天数 streak（截至今天，最近一次中断日算起）。
  int habitStreak(Habit habit) {
    final today = startOfDay(DateTime.now());
    var streak = 0;
    for (var offset = 0; offset < 365; offset++) {
      final d = today.subtract(Duration(days: offset));
      final key = dayKey(d);
      final completed = _habitLogs.any(
        (l) => l.habitId == habit.id && l.logDate == key,
      );
      // 严格按"是否有打卡记录"判断 streak。
      // 若用户需要"目标未达也不算完成"的严格模式，可以以后调。
      if (completed) {
        streak++;
      } else {
        break;
      }
    }
    return streak;
  }

  // ---------------------------------------------------------------- 任务计时

  Future<void> startTaskTimer(
    TaskItem task,
    TimerDirection direction, {
    required int durationSec,
  }) async {
    await updateTask(
      task.copyWith(
        timerDirection: direction,
        timerDurationSec: durationSec,
        timerStartAt: DateTime.now(),
      ),
    );
    _activeTimerId = task.id;
    _activeTimerType = 'task';
    // 反向倒计时：到点即使 App 在后台也能收到本地通知；正向累计不需要。
    if (direction == TimerDirection.reverse) {
      await native.scheduleTimerNotification(
        taskId: task.id,
        delay: Duration(seconds: durationSec),
        title: task.title,
      );
    }
    // 启动 Android 前台服务：状态栏常驻显示计时进度
    try {
      await native.startForegroundTimer(
        title: task.title,
        timerType: 'task',
        entityId: task.id,
        direction: direction.name,
        durationSec: durationSec,
      );
    } catch (_) {}
  }

  Future<void> pauseTaskTimer(TaskItem task) async {
    // 暂停 = 清除 startAt；重新开始时从现在算。
    await updateTask(task.copyWith(timerStartAt: null));
    if (_activeTimerId == task.id && _activeTimerType == 'task') {
      _activeTimerId = null;
      _activeTimerType = null;
    }
    await native.cancelTimerNotification(task.id);
    try {
      await native.stopForegroundTimer();
    } catch (_) {}
  }

  Future<void> resetTaskTimer(TaskItem task) async {
    await updateTask(
      task.copyWith(
        timerStartAt: null,
        timerDirection: null,
        timerDurationSec: null,
      ),
    );
    if (_activeTimerId == task.id && _activeTimerType == 'task') {
      _activeTimerId = null;
      _activeTimerType = null;
    }
    await native.cancelTimerNotification(task.id);
    try {
      await native.stopForegroundTimer();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- 习惯计时

  Future<void> startHabitTimer(Habit habit) async {
    final now = DateTime.now();
    _habits = [
      for (final h in _habits)
        if (h.id == habit.id) h.copyWith(timerStartAt: now) else h,
    ];
    await db.updateHabit(habit.copyWith(timerStartAt: now));
    _activeTimerId = habit.id;
    _activeTimerType = 'habit';
    notifyListeners();
    // 启动 Android 前台服务：状态栏常驻显示计时进度
    try {
      await native.startForegroundTimer(
        title: habit.title,
        timerType: 'habit',
        entityId: habit.id,
        direction: habit.timerDirection?.name ?? 'forward',
        durationSec: habit.timerDurationSec ?? 0,
      );
    } catch (_) {}
  }

  Future<void> pauseHabitTimer(Habit habit) async {
    final elapsed = habit.elapsedSec;
    final startAt = habit.timerStartAt ?? DateTime.now();
    final endAt = DateTime.now();
    final nowTotal = habit.totalDurationSec + elapsed;

    // 写会话流水。
    if (elapsed > 0) {
      await db.insertHabitSession(
        habitId: habit.id,
        startAt: startAt,
        endAt: endAt,
        durationSec: elapsed,
      );
    }

    // 清空 startAt，累加总时长。
    final updated = habit.copyWith(
      timerStartAt: null,
      totalDurationSec: nowTotal,
    );
    _habits = [
      for (final h in _habits)
        if (h.id == habit.id) updated else h,
    ];
    await db.updateHabit(updated);

    if (_activeTimerId == habit.id && _activeTimerType == 'habit') {
      _activeTimerId = null;
      _activeTimerType = null;
    }

    // 反向倒计时刚好用完 → 自动打卡一次。
    if (habit.timerDirection == TimerDirection.reverse &&
        habit.remainingSec <= 0) {
      await checkHabitForDate(habit, DateTime.now());
    }

    try {
      await native.stopForegroundTimer();
    } catch (_) {}

    notifyListeners();
  }

  Future<void> resetHabitTimer(Habit habit) async {
    final updated = habit.copyWith(timerStartAt: null);
    _habits = [
      for (final h in _habits)
        if (h.id == habit.id) updated else h,
    ];
    await db.updateHabit(updated);
    if (_activeTimerId == habit.id && _activeTimerType == 'habit') {
      _activeTimerId = null;
      _activeTimerType = null;
    }
    try {
      await native.stopForegroundTimer();
    } catch (_) {}
    notifyListeners();
  }

  /// 本周完成任务数 / 总数 / 逾期。
  ({int done, int total, int overdue, double rate}) thisWeekTaskStats() {
    final range = weekRange(DateTime.now());
    return taskStatsInRange(range.start, range.end, liveOverdue: true);
  }

  /// 指定区间的任务统计（历史周快照按同一口径回算）。
  ///
  /// - total：该区间结束前创建的任务（与本周口径一致）；
  /// - done：区间内的完成流水去重 + completedAt 落在区间的任务兜底；
  /// - overdue：本周用「现在是否逾期」实时口径；历史周用「该区间内到期
  ///   且到周末仍未完成」的口径，否则后来补做的任务会篡改历史快照。
  ({int done, int total, int overdue, double rate}) taskStatsInRange(
    DateTime start,
    DateTime end, {
    bool liveOverdue = false,
  }) {
    final total = _tasks.where((task) => !task.createdAt.isAfter(end)).length;
    final doneIds = _completedIdsInRange(start, end);
    final done = doneIds.length;
    final overdue = liveOverdue
        ? _tasks.where((t) => t.isOverdue).length
        : _tasks.where((t) {
            final due = t.dueAt;
            if (due == null || due.isBefore(start) || due.isAfter(end)) {
              return false;
            }
            return !doneIds.contains(t.id) && t.status != TaskStatus.done;
          }).length;
    return (
      done: done,
      total: total,
      overdue: overdue,
      rate: total == 0 ? 0 : (done / total).clamp(0.0, 1.0),
    );
  }

  /// 区间内完成过的任务 id（流水 + completedAt 兜底，去重）。
  Set<int> _completedIdsInRange(DateTime start, DateTime end) {
    final doneIds = <int>{};
    for (final c in _taskCompletions) {
      if (c.completedAt.isBefore(start) || c.completedAt.isAfter(end)) continue;
      doneIds.add(c.taskId);
    }
    // 直接以「已完成」状态新建/导入的任务不会有完成流水，
    // 用 completedAt 兜底，避免完成率因此偏低。
    for (final t in _tasks) {
      final at = t.completedAt;
      if (at == null || at.isBefore(start) || at.isAfter(end)) continue;
      doneIds.add(t.id);
    }
    return doneIds;
  }

  /// 周一到周日每日「完成数 / 当日任务总数」，柱图高度即完成率。
  ///
  /// - total：当天新建 + 当天到期 + 当天完成，按任务 id 去重；
  /// - done：当天完成流水按 taskId 去重，并并入 completedAt 落在当天的任务。
  List<({int done, int total})> weekDailyTaskStats() =>
      weekDailyTaskStatsFor(weekRange(DateTime.now()).start);

  /// 指定周一所属那一周的每日完成情况（历史周柱图用同一口径还原）。
  List<({int done, int total})> weekDailyTaskStatsFor(DateTime weekStart) {
    final start = startOfWeek(weekStart);
    final range = (start: start, end: start.add(const Duration(days: 6)));
    final stats = List<({int done, int total})>.generate(
      7,
      (_) => (done: 0, total: 0),
    );

    // 每日任务池：按天收集任务 id，避免「当天新建且当天到期」重复计数。
    final dayTaskIds = List<Set<int>>.generate(7, (_) => <int>{});
    for (final task in _tasks) {
      final created = startOfDay(task.createdAt);
      final createdIndex = created.difference(range.start).inDays;
      if (createdIndex >= 0 && createdIndex < 7) {
        dayTaskIds[createdIndex].add(task.id);
      }
      final due = task.dueAt;
      if (due != null) {
        final dueIndex = startOfDay(due).difference(range.start).inDays;
        if (dueIndex >= 0 && dueIndex < 7) dayTaskIds[dueIndex].add(task.id);
      }
    }

    // 完成流水：每日任务次日复位后仍能在历史里计数。
    final dayDoneIds = List<Set<int>>.generate(7, (_) => <int>{});
    for (final completion in _taskCompletions) {
      final index = startOfDay(completion.completedAt)
          .difference(range.start)
          .inDays;
      if (index >= 0 && index < 7) dayDoneIds[index].add(completion.taskId);
    }
    // 直接以「已完成」状态新建/导入的任务没有流水，用 completedAt 兜底。
    for (final task in _tasks) {
      final at = task.completedAt;
      if (at == null) continue;
      final index = startOfDay(at).difference(range.start).inDays;
      if (index >= 0 && index < 7) dayDoneIds[index].add(task.id);
    }

    for (var i = 0; i < 7; i++) {
      // 当天完成的任务也属于当天的任务，并进总数后完成率必然 ≤ 100%。
      final totalIds = dayTaskIds[i].union(dayDoneIds[i]);
      stats[i] = (done: dayDoneIds[i].length, total: totalIds.length);
    }
    return stats;
  }

  /// 上周完成任务数（按不重复任务计），用于本周环比。
  int lastWeekTaskDone() {
    final thisWeek = weekRange(DateTime.now());
    final start = thisWeek.start.subtract(const Duration(days: 7));
    final end = thisWeek.start.subtract(const Duration(milliseconds: 1));
    bool inRange(DateTime at) => !at.isBefore(start) && !at.isAfter(end);

    final ids = <int>{};
    for (final completion in _taskCompletions) {
      if (inRange(completion.completedAt)) ids.add(completion.taskId);
    }
    for (final task in _tasks) {
      final at = task.completedAt;
      if (at != null && inRange(at)) ids.add(task.id);
    }
    return ids.length;
  }

  /// 单个习惯本周「次数」统计：目标次数 vs 实际打卡次数。
  /// 正向习惯按 `targetCount` 累计（一天可打卡多次，HabitLog.value 记为次数）；
  /// 反向习惯按天计，当天累计值不超过上限即视为达标。
  /// 只统计「习惯已开始且已过去（含今天）」的日子，未来天数不计入目标，
  /// 否则周一看板会显示 1/7 这种没意义的完成率。
  ({int done, int target}) habitWeekCounts(Habit habit) {
    final range = weekRange(DateTime.now());
    return habitCountsInRange(habit, range.start, range.end);
  }

  /// 指定区间的习惯次数统计；区间内「今天之后的日子」不计入目标，
  /// 历史周则整周都算（那些日子早已经过去了）。
  ({int done, int target}) habitCountsInRange(
    Habit habit,
    DateTime start,
    DateTime end,
  ) {
    final today = startOfDay(DateTime.now());
    final startedAt = DateTime.tryParse(habit.startDate);
    if (startedAt == null) return (done: 0, target: 0);
    final rangeStart = startOfDay(start);
    var from = startOfDay(startedAt).isAfter(rangeStart)
        ? startOfDay(startedAt)
        : rangeStart;
    var to = startOfDay(end);
    if (today.isBefore(to)) to = today;
    if (from.isAfter(to)) return (done: 0, target: 0);

    var target = 0;
    var done = 0;
    for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) {
      final key = dayKey(d);
      final logs = _habitLogs
          .where((l) => l.habitId == habit.id && l.logDate == key)
          .toList();
      final times = logs.fold<double>(0, (sum, l) => sum + (l.value ?? 1));
      if (habit.direction == HabitDirection.negative) {
        target++;
        if (logs.isNotEmpty && times <= (habit.negativeTarget ?? 0)) done++;
        continue;
      }
      final goal = habit.targetCount <= 0 ? 1 : habit.targetCount;
      target += goal;
      done += times.clamp(0, goal).round();
    }
    return (done: done, target: target);
  }

  /// 全部在用习惯的本周次数合计。
  ({int done, int target}) thisWeekHabitCounts() {
    final range = weekRange(DateTime.now());
    return habitCountsForRange(range.start, range.end);
  }

  /// 全部在用习惯在指定区间的次数合计（历史周快照用）。
  ({int done, int target}) habitCountsForRange(DateTime start, DateTime end) {
    var target = 0;
    var done = 0;
    for (final habit in _habits.where((h) => !h.archived)) {
      final counts = habitCountsInRange(habit, start, end);
      done += counts.done;
      target += counts.target;
    }
    return (done: done, target: target);
  }

  /// 本周习惯完成率（按打卡次数 / 目标次数计算）。
  double thisWeekHabitRate() {
    final counts = thisWeekHabitCounts();
    if (counts.target == 0) return 0;
    return (counts.done / counts.target).clamp(0.0, 1.0);
  }

  /// 本周全部习惯的计时累计（秒），异步查询 habit_session_logs。
  Future<int> thisWeekHabitDuration() async {
    final range = weekRange(DateTime.now());
    var total = 0;
    for (final h in _habits.where((h) => !h.archived && h.hasTimer)) {
      total += await db.sumHabitDurationInRange(h.id, range.start, range.end);
    }
    return total;
  }

  /// 全部习惯的累计计时总时长（秒，从 Habit 模型读取，无需额外 DB 查询）。
  int totalHabitDurationAll() {
    return _habits.where((h) => !h.archived).fold<int>(
          0,
          (sum, h) => sum + h.totalDurationSec,
        );
  }

  /// 连击统计：每个习惯的当前连续打卡天数与历史最长连续天数。
  /// 连击是日频概念，只对每日频次（frequency == daily）的在用习惯计算；
  /// 直接读 habit_logs 打卡记录实时推导，无需额外存储字段。
  /// 当前连击：从今天往前数连续打卡天数；今天还没打卡则从昨天起算（不算断）。
  Future<Map<int, ({int current, int longest})>> habitStreaks() async {
    final logs = await db.loadHabitLogs();
    final byHabit = <int, Set<String>>{};
    for (final log in logs) {
      byHabit.putIfAbsent(log.habitId, () => {}).add(log.logDate);
    }
    String key(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final result = <int, ({int current, int longest})>{};
    for (final h in _habits.where((h) => !h.archived && h.frequency == HabitFrequency.daily)) {
      final dates = byHabit[h.id];
      if (dates == null || dates.isEmpty) {
        result[h.id] = (current: 0, longest: 0);
        continue;
      }
      // 当前连击：今天没打则从昨天开始数（给今天留打卡机会）。
      var current = 0;
      var cursor = DateTime.now();
      if (!dates.contains(key(cursor))) {
        cursor = cursor.subtract(const Duration(days: 1));
      }
      while (dates.contains(key(cursor))) {
        current++;
        cursor = cursor.subtract(const Duration(days: 1));
      }
      // 最长连击：扫描全部打卡日期，找最长连续段。
      final sorted = dates.map(DateTime.parse).toList()..sort();
      var longest = 0;
      var run = 0;
      DateTime? prev;
      for (final d in sorted) {
        if (prev != null && d.difference(prev).inDays == 1) {
          run++;
        } else {
          run = 1;
        }
        if (run > longest) longest = run;
        prev = d;
      }
      result[h.id] = (current: current, longest: longest);
    }
    return result;
  }

  /// 习惯热力图：本周（周一→周日）每个在用习惯每天是否打过卡。
  /// 完成口径：当天存在任意打卡流水即算覆盖（与连击口径一致）。
  /// 直接读内存缓存的 _habitLogs，同步返回，供复盘页热力图卡渲染。
  Map<int, List<bool>> habitHeatmapWeek() {
    final range = weekRange(DateTime.now());
    final start = startOfWeek(range.start);
    final days = [
      for (var i = 0; i < 7; i++) dayKey(start.add(Duration(days: i))),
    ];
    final byHabit = <int, Set<String>>{};
    for (final log in _habitLogs) {
      byHabit.putIfAbsent(log.habitId, () => {}).add(log.logDate);
    }
    final result = <int, List<bool>>{};
    for (final h in _habits.where((h) => !h.archived)) {
      final dates = byHabit[h.id] ?? const <String>{};
      result[h.id] = [for (final d in days) dates.contains(d)];
    }
    return result;
  }

  /// 本周 vs 上周的趋势对比（周对比卡数据源）。
  /// 三个维度：任务完成率、习惯完成率、习惯计时时长（无计时习惯时后者为 0）。
  Future<
      ({
        double taskRate,
        double taskRateLast,
        double habitRate,
        double habitRateLast,
        int habitSec,
        int habitSecLast,
      })> weeklyTrendCompare() async {
    final now = DateTime.now();
    final thisRange = weekRange(now);
    final lastRange =
        weekRange(thisRange.start.subtract(const Duration(days: 1)));
    final thisTask = taskStatsInRange(thisRange.start, thisRange.end);
    final lastTask = taskStatsInRange(lastRange.start, lastRange.end);
    final thisHabit = habitCountsForRange(thisRange.start, thisRange.end);
    final lastHabit = habitCountsForRange(lastRange.start, lastRange.end);
    var habitSec = 0;
    var habitSecLast = 0;
    for (final h in _habits.where((h) => !h.archived && h.hasTimer)) {
      habitSec +=
          await db.sumHabitDurationInRange(h.id, thisRange.start, thisRange.end);
      habitSecLast += await db.sumHabitDurationInRange(
          h.id, lastRange.start, lastRange.end);
    }
    double rate(int done, int total) =>
        total == 0 ? 0 : (done / total).clamp(0.0, 1.0);
    return (
      taskRate: rate(thisTask.done, thisTask.total),
      taskRateLast: rate(lastTask.done, lastTask.total),
      habitRate: rate(thisHabit.done, thisHabit.target),
      habitRateLast: rate(lastHabit.done, lastHabit.target),
      habitSec: habitSec,
      habitSecLast: habitSecLast,
    );
  }

  /// 每个启用了计时器的习惯在指定周的累计时长（秒）。
  /// range 由 weekRange(startOfWeek) 给出；空习惯不包含在内。
  Future<Map<int, int>> habitDurationMapInRange(
    DateTime start,
    DateTime end,
  ) async {
    final map = <int, int>{};
    for (final h in _habits.where((h) => !h.archived && h.hasTimer)) {
      final sec = await db.sumHabitDurationInRange(h.id, start, end);
      if (sec > 0) map[h.id] = sec;
    }
    return map;
  }

  /// 本周复盘摘要：任务/习惯完成情况 + 环比 + 亮点 + 建议。
  /// 复盘页卡片与导出的 txt 文本共用同一份数据，避免口径不一致。
  WeekDigest get weekDigest {
    final stats = thisWeekTaskStats();
    final habitCounts = thisWeekHabitCounts();
    final habits = _habits.where((h) => !h.archived).toList();

    _HabitPick? best;
    _HabitPick? weak;
    Habit? streakHabit;
    var streakDays = 0;
    for (final habit in habits) {
      final counts = habitWeekCounts(habit);
      if (counts.target > 0) {
        final rate = counts.done / counts.target;
        if (best == null || rate > best.rate) {
          best = _HabitPick(habit.title, counts.done, counts.target, rate);
        }
        if (weak == null || rate < weak.rate) {
          weak = _HabitPick(habit.title, counts.done, counts.target, rate);
        }
      }
      final streak = habitStreak(habit);
      if (streak > streakDays) {
        streakDays = streak;
        streakHabit = habit;
      }
    }

    // 状态最好的一天：只统计已经过去（含今天）且有任务的日期。
    final daily = weekDailyTaskStats();
    final todayIndex = DateTime.now().weekday - 1;
    String? bestDay;
    var bestDayRate = 0.0;
    for (var i = 0; i <= todayIndex && i < daily.length; i++) {
      final day = daily[i];
      if (day.total == 0) continue;
      final rate = day.done / day.total;
      if (bestDay == null || rate > bestDayRate) {
        bestDay = weekdayZh(
          weekRange(DateTime.now()).start.add(Duration(days: i)),
        );
        bestDayRate = rate;
      }
    }

    return WeekDigest(
      taskDone: stats.done,
      taskTotal: stats.total,
      overdue: stats.overdue,
      taskRate: stats.rate,
      habitDone: habitCounts.done,
      habitTarget: habitCounts.target,
      habitRate: thisWeekHabitRate(),
      bestHabit: best?.title,
      bestRate: best?.rate ?? 0,
      weakestHabit: weak?.title,
      weakestDone: weak?.done ?? 0,
      weakestTarget: weak?.target ?? 0,
      weakestRate: weak?.rate ?? 0,
      streakHabit: streakHabit?.title,
      streakDays: streakDays,
      bestDay: bestDay,
      bestDayRate: bestDayRate,
      lastWeekDone: lastWeekTaskDone(),
    );
  }

  /// 规则模板化一键总结（离线，不依赖大模型）。
  String buildWeeklySummary() {
    final digest = weekDigest;
    final range = weekRange(DateTime.now());
    final buffer = StringBuffer()
      ..writeln('本周小结 · ${weekdayZh(range.start)} - ${weekdayZh(range.end)}')
      ..writeln()
      ..writeln(digest.headline)
      ..writeln();

    if (digest.taskTotal > 0) {
      buffer.writeln(
        '• 任务完成 ${digest.taskDone}/${digest.taskTotal}'
        '（${(digest.taskRate * 100).round()}%），${digest.trendText}',
      );
    }
    if (digest.habitTarget > 0) {
      buffer.writeln(
        '• 习惯打卡 ${digest.habitDone}/${digest.habitTarget} 次'
        '（${(digest.habitRate * 100).round()}%）',
      );
      if (digest.streakDays >= 2 && digest.streakHabit != null) {
        buffer.writeln('• 最长连续：${digest.streakHabit} ${digest.streakDays} 天');
      }
      if (digest.weakestHabit != null && digest.weakestRate < 0.6) {
        buffer.writeln(
          '• 需要关注：${digest.weakestHabit} 本周 ${digest.weakestDone}/${digest.weakestTarget} 次',
        );
      }
    }
    if (digest.bestDay != null) {
      buffer.writeln(
        '• 状态最好：${digest.bestDay}（${(digest.bestDayRate * 100).round()}%）',
      );
    }
    if (digest.overdue > 0) {
      buffer.writeln('• 仍有 ${digest.overdue} 项逾期任务待处理');
    }

    buffer.writeln();
    buffer.writeln('下周建议：${digest.suggestion}');
    return buffer.toString();
  }

  /// 只复制本周小结到剪贴板（导出 txt 走 [exportWeeklySummary]）。
  Future<void> copyWeeklySummary() async {
    await native.copyToClipboard(buildWeeklySummary());
  }

  // ---------------------------------------------------------------- 复盘快照

  /// 保存本周复盘快照到本地 review_snapshots 表。
  Future<int?> saveWeeklySnapshot() async {
    final stats = thisWeekTaskStats();
    final habitRate = thisWeekHabitRate();
    final range = weekRange(DateTime.now());
    final activeHabits = _habits.where((h) => !h.archived).toList();
    var streakSum = 0;
    for (final h in activeHabits) {
      streakSum += habitStreak(h);
    }
    final avgStreak = activeHabits.isEmpty
        ? 0.0
        : streakSum / activeHabits.length;

    final summary = buildWeeklySummary();

    try {
      final row = {
        'week_start': dayKey(range.start),
        'week_end': dayKey(range.end),
        'tasks_done': stats.done,
        'tasks_total': stats.total,
        'tasks_overdue': stats.overdue,
        'habits_streak_avg': avgStreak,
        'habits_completion_rate': habitRate,
        'auto_summary': summary,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      };
      final id = await db.insertSnapshot(row);
      return id;
    } catch (_) {
      // 表不存在或冲突时静默忽略，不影响主流程。
      return null;
    }
  }

  // ---------------------------------------------------------------- 历史周复盘

  List<ReviewSnapshot> get snapshots => _snapshots;

  ReviewSnapshot? snapshotForWeek(DateTime weekStart) {
    final key = dayKey(startOfWeek(weekStart));
    for (final snapshot in _snapshots) {
      if (snapshot.weekStart == key) return snapshot;
    }
    return null;
  }

  /// 打开复盘页时补写上一周（幂等）。
  ///
  /// 历史页只读快照，所以补写必须用「该周范围」的口径回算，
  /// 而不是复用本周的实时统计，否则补出来的数字会和当时看到的不一样。
  Future<void> ensurePreviousWeekSnapshot() async {
    final current = weekRange(DateTime.now());
    final start = current.start.subtract(const Duration(days: 7));
    final end = start.add(const Duration(days: 6));
    if (snapshotForWeek(start) != null) return;

    final stats = taskStatsInRange(start, end);
    final counts = habitCountsForRange(start, end);
    // 上周完全没记录时不留空快照，避免历史列表被一行行 0 值刷屏。
    if (stats.total == 0 && counts.target == 0 && stats.overdue == 0) return;

    final activeHabits = _habits.where((h) => !h.archived).toList();
    var streakSum = 0;
    for (final habit in activeHabits) {
      streakSum += habitStreak(habit);
    }
    final avgStreak = activeHabits.isEmpty
        ? 0.0
        : streakSum / activeHabits.length;

    try {
      await db.insertSnapshot({
        'week_start': dayKey(start),
        'week_end': dayKey(end),
        'tasks_done': stats.done,
        'tasks_total': stats.total,
        'tasks_overdue': stats.overdue,
        'habits_streak_avg': avgStreak,
        'habits_completion_rate': counts.target == 0
            ? 0.0
            : (counts.done / counts.target).clamp(0.0, 1.0),
        'auto_summary': buildSummaryForRange(start, end),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
      _snapshots = await db.loadSnapshots();
      notifyListeners();
    } catch (_) {
      // 快照写失败不影响复盘页主流程，下次打开会再补。
    }
  }

  /// 按指定周生成小结文本：写快照时落库，历史页直接展示同一份文案。
  String buildSummaryForRange(DateTime start, DateTime end) {
    final stats = taskStatsInRange(start, end);
    final counts = habitCountsForRange(start, end);
    final habitRate = counts.target == 0
        ? 0.0
        : (counts.done / counts.target).clamp(0.0, 1.0);
    final level = <double>[
      if (stats.total > 0) stats.rate,
      if (counts.target > 0) habitRate,
    ];
    final average = level.isEmpty
        ? 0.0
        : level.reduce((a, b) => a + b) / level.length;
    final prefix = average >= 0.85
        ? '这周节奏很稳'
        : average >= 0.6
        ? '这周节奏不错'
        : average >= 0.4
        ? '这周完成了一半左右'
        : '这周有点掉队';
    final parts = <String>[
      if (stats.total > 0) '任务 ${(stats.rate * 100).round()}%',
      if (counts.target > 0) '习惯 ${(habitRate * 100).round()}%',
    ];
    final headline = parts.isEmpty ? '这周还没有记录' : '$prefix：${parts.join('，')}';

    final buffer = StringBuffer()
      ..writeln('本周小结 · ${weekdayZh(start)} - ${weekdayZh(end)}')
      ..writeln()
      ..writeln(headline)
      ..writeln();
    if (stats.total > 0) {
      buffer.writeln(
        '• 任务完成 ${stats.done}/${stats.total}'
        '（${(stats.rate * 100).round()}%）',
      );
    }
    if (counts.target > 0) {
      buffer.writeln(
        '• 习惯打卡 ${counts.done}/${counts.target} 次'
        '（${(habitRate * 100).round()}%）',
      );
    }
    if (stats.overdue > 0) {
      buffer.writeln('• 有 ${stats.overdue} 项该周到期但未完成');
    }
    final suggestion = stats.overdue > 0
        ? '先把逾期任务清掉，本周完成率会立刻回升'
        : counts.target > 0 && habitRate < 0.5
        ? '把习惯目标降到能稳定完成的量，先保证不断档'
        : stats.total == 0
        ? '给这周定 1 个必须完成的小目标'
        : '保持节奏，下周给新目标留 20% 的余量';
    buffer
      ..writeln()
      ..writeln('下周建议：$suggestion');
    return buffer.toString();
  }

  /// 历史快照的小结文案：优先用落库时的 auto_summary；
  /// 老数据缺失时按同一口径现算一份，保证复制 / 导出与页面展示一致。
  String snapshotSummaryText(ReviewSnapshot snapshot) {
    final stored = snapshot.autoSummary?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    final start = DateTime.tryParse(snapshot.weekStart);
    final end = DateTime.tryParse(snapshot.weekEnd);
    if (start == null || end == null) return snapshot.oneLineSummary;
    return buildSummaryForRange(start, end);
  }

  /// 复制 + 导出历史周小结，格式与本周期一致。
  Future<void> exportSnapshotSummary(ReviewSnapshot snapshot) async {
    final text =
        '====== 目标工作台 · 每周总结 ======\n\n'
        '${snapshotSummaryText(snapshot)}';
    await native.copyToClipboard(text);
    final bytes = Uint8List.fromList(text.codeUnits);
    await native.exportFile(
      fileName: 'weekly-summary-${snapshot.weekStart}.txt',
      bytes: bytes,
    );
  }

  /// 把一键总结复制到剪贴板 + 生成 .txt 导出。
  Future<void> exportWeeklySummary() async {
    final summary = buildWeeklySummary();
    final buffer = StringBuffer();
    buffer.writeln('====== 目标工作台 · 每周总结 ======');
    buffer.writeln();
    buffer.writeln(summary);
    final text = buffer.toString();
    await native.copyToClipboard(text);
    final bytes = Uint8List.fromList(text.codeUnits);
    final name = 'weekly-summary-${backupStamp(DateTime.now())}.txt';
    await native.exportFile(fileName: name, bytes: bytes);
  }

  // ---------------------------------------------------------------- 种子数据

  Future<void> _seedDemoData() async {
    final now = DateTime.now();
    final today = startOfDay(now);
    DateTime at(int dayOffset, int hour, int minute) =>
        today.add(Duration(days: dayOffset, hours: hour, minutes: minute));

    final productId = await db.insertProject(
      Project(
        id: 0,
        name: '产品迭代',
        colorValue: AppColors.accentValue,
        sortOrder: 0,
        createdAt: now,
      ),
    );
    final growthId = await db.insertProject(
      Project(
        id: 0,
        name: '个人成长',
        colorValue: AppColors.successValue,
        sortOrder: 1,
        createdAt: now,
      ),
    );

    Future<void> add({
      required String title,
      required int? projectId,
      required TaskPriority priority,
      required DateTime due,
      required TaskStatus status,
      String? notes,
      bool completed = false,
    }) async {
      final task = TaskItem(
        id: 0,
        title: title,
        projectId: projectId,
        notes: notes,
        status: status,
        priority: priority,
        dueAt: due,
        completedAt: completed ? now.subtract(const Duration(hours: 2)) : null,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      );
      await db.insertTask(task);
    }

    await add(
      title: '梳理 1.0 需求清单',
      projectId: productId,
      priority: TaskPriority.high,
      due: at(0, 18, 0),
      status: TaskStatus.doing,
      notes: '只保留核心任务管理、进度统计与提醒。',
    );
    await add(
      title: '完成看板拖拽交互',
      projectId: productId,
      priority: TaskPriority.medium,
      due: at(1, 12, 0),
      status: TaskStatus.todo,
    );
    await add(
      title: '整理本地数据备份方案',
      projectId: productId,
      priority: TaskPriority.low,
      due: at(0, 10, 0),
      status: TaskStatus.done,
      completed: true,
    );
    await add(
      title: '复盘本周进度',
      projectId: productId,
      priority: TaskPriority.medium,
      due: at(0, 20, 0),
      status: TaskStatus.todo,
    );
    await add(
      title: '设计设置页与隐私说明',
      projectId: productId,
      priority: TaskPriority.high,
      due: at(3, 18, 0),
      status: TaskStatus.todo,
    );
    await add(
      title: '阅读 30 分钟',
      projectId: growthId,
      priority: TaskPriority.low,
      due: at(0, 9, 0),
      status: TaskStatus.done,
      completed: true,
    );
    await add(
      title: '健身 45 分钟',
      projectId: growthId,
      priority: TaskPriority.medium,
      due: at(0, 21, 0),
      status: TaskStatus.todo,
    );
    await add(
      title: '月度读书笔记',
      projectId: growthId,
      priority: TaskPriority.low,
      due: at(5, 21, 0),
      status: TaskStatus.todo,
    );

    // 种子习惯数据：2 正向 + 1 反向
    await db.insertHabit(
      Habit(
        id: 0,
        title: '每天阅读',
        description: '纸质书或电子书都行',
        projectId: growthId,
        colorValue: AppColors.successValue,
        frequency: HabitFrequency.daily,
        targetCount: 1,
        unit: '页',
        direction: HabitDirection.positive,
        reminderTimes: const ['21:30'],
        startDate: dayKey(today),
        archived: false,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.insertHabit(
      Habit(
        id: 0,
        title: '喝水 8 杯',
        description: '保持每天喝够水',
        colorValue: AppColors.accentValue,
        frequency: HabitFrequency.daily,
        targetCount: 8,
        unit: '杯',
        direction: HabitDirection.positive,
        startDate: dayKey(today),
        archived: false,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.insertHabit(
      Habit(
        id: 0,
        title: '不熬夜',
        description: '12 点前睡觉',
        colorValue: AppColors.highValue,
        frequency: HabitFrequency.daily,
        targetCount: 1,
        direction: HabitDirection.negative,
        negativeTarget: 0,
        startDate: dayKey(today),
        archived: false,
        createdAt: now,
        updatedAt: now,
      ),
    );

    // 按插入顺序修正排序，保证看板排列自然。
    var todo = 0;
    var doing = 0;
    var done = 0;
    final rows = await db.loadTasks();
    for (final task in rows) {
      final order = task.status == TaskStatus.todo
          ? todo++
          : task.status == TaskStatus.doing
          ? doing++
          : done++;
      await db.updateTask(task.copyWith(sortOrder: order));
    }
  }
}

/// 单个习惯的本周成绩，用于挑出亮点与短板。
class _HabitPick {
  const _HabitPick(this.title, this.done, this.target, this.rate);
  final String title;
  final int done;
  final int target;
  final double rate;
}

/// 一周复盘摘要数据。
///
/// 全部由本地数据现算：任务/习惯完成率、与上周的对比、最好的一天、
/// 最长连续与最需要关注的习惯，以及一条随数据变化的建议。
class WeekDigest {
  const WeekDigest({
    required this.taskDone,
    required this.taskTotal,
    required this.overdue,
    required this.taskRate,
    required this.habitDone,
    required this.habitTarget,
    required this.habitRate,
    required this.bestHabit,
    required this.bestRate,
    required this.weakestHabit,
    required this.weakestDone,
    required this.weakestTarget,
    required this.weakestRate,
    required this.streakHabit,
    required this.streakDays,
    required this.bestDay,
    required this.bestDayRate,
    required this.lastWeekDone,
  });

  final int taskDone;
  final int taskTotal;
  final int overdue;
  final double taskRate;

  final int habitDone;
  final int habitTarget;
  final double habitRate;

  final String? bestHabit;
  final double bestRate;
  final String? weakestHabit;
  final int weakestDone;
  final int weakestTarget;
  final double weakestRate;

  final String? streakHabit;
  final int streakDays;

  final String? bestDay;
  final double bestDayRate;

  final int lastWeekDone;

  /// 历史快照没有逐习惯明细，用「习惯完成率」单值构造摘要，
  /// 只用于 headline / suggestion 这类文案，数字展示仍读快照本身。
  factory WeekDigest.fromSnapshot(ReviewSnapshot snapshot) {
    final total = snapshot.tasksTotal;
    final rate = total == 0
        ? 0.0
        : (snapshot.tasksDone / total).clamp(0.0, 1.0);
    final habitRate = snapshot.habitsCompletionRate.clamp(0.0, 1.0);
    return WeekDigest(
      taskDone: snapshot.tasksDone,
      taskTotal: total,
      overdue: snapshot.tasksOverdue,
      taskRate: rate,
      habitDone: 0,
      habitTarget: habitRate > 0 ? 1 : 0,
      habitRate: habitRate,
      bestHabit: null,
      bestRate: 0,
      weakestHabit: null,
      weakestDone: 0,
      weakestTarget: 0,
      weakestRate: 0,
      streakHabit: null,
      streakDays: snapshot.habitsStreakAvg.round(),
      bestDay: null,
      bestDayRate: 0,
      lastWeekDone: 0,
    );
  }

  bool get hasTasks => taskTotal > 0;
  bool get hasHabits => habitTarget > 0;
  int get trend => taskDone - lastWeekDone;

  /// 与上周的对比文案。
  String get trendText {
    if (lastWeekDone == 0) return taskDone > 0 ? '这是记录的第一周' : '暂无上周数据';
    if (trend > 0) return '比上周多 $trend 项';
    if (trend < 0) return '比上周少 ${-trend} 项';
    return '和上周持平';
  }

  /// 一句话结论：跟着数据变，不是固定模板。
  String get headline {
    final rates = <double>[if (hasTasks) taskRate, if (hasHabits) habitRate];
    if (rates.isEmpty) return '本周还没有记录，先建一个任务或习惯开始吧';
    final level = rates.reduce((a, b) => a + b) / rates.length;
    final prefix = level >= 0.85
        ? '这周节奏很稳'
        : level >= 0.6
        ? '这周节奏不错'
        : level >= 0.4
        ? '这周完成了一半左右'
        : '这周有点掉队';
    final parts = <String>[
      if (hasTasks) '任务 ${(taskRate * 100).round()}%',
      if (hasHabits) '习惯 ${(habitRate * 100).round()}%',
    ];
    return '$prefix：${parts.join('，')}';
  }

  /// 下周建议：按当前数据的短板给一条可执行的建议。
  String get suggestion {
    if (overdue > 0) return '先把 $overdue 项逾期任务清掉，今日完成率会立刻回升';
    if (hasHabits && weakestHabit != null && weakestRate < 0.5) {
      return '把「$weakestHabit」的目标降到能稳定完成的量，先保证不断档';
    }
    if (!hasTasks) return '给这周定 1 个必须完成的小目标，比列一堆更有效';
    if (taskRate >= 0.8 && (!hasHabits || habitRate >= 0.7)) {
      return '保持当前节奏，下周给新目标留出 20% 的余量';
    }
    return '挑最重要的 1 个任务先做完，别同时开太多';
  }
}
