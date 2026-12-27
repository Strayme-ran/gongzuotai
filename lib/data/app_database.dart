import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../core/app_theme.dart';
import 'models/app_settings.dart';
import 'models/habit.dart';
import 'models/habit_log.dart';
import 'models/project.dart';
import 'models/review_snapshot.dart';
import 'models/task_item.dart';
import 'models/task_completion.dart';

class StoredReminder {
  const StoredReminder({
    required this.id,
    required this.taskId,
    required this.offsetMinutes,
    required this.scheduledAt,
  });

  final int id;
  final int taskId;
  final int offsetMinutes;
  final DateTime scheduledAt;
}

/// 一次同步中实际被写入本机的记录条数。
class SyncApplyResult {
  const SyncApplyResult({
    this.projects = 0,
    this.tasks = 0,
    this.habits = 0,
    this.habitLogs = 0,
  });

  final int projects;
  final int tasks;
  final int habits;
  final int habitLogs;

  int get total => projects + tasks + habits + habitLogs;
}

/// 本地 SQLite 数据库：任务、项目、习惯、复盘快照和应用设置全部保存在应用私有目录。
class AppDatabase {
  AppDatabase._(this._db);

  final Database _db;

  static const settingsKey = 'app_settings';
  static const _schemaVersion = 7;

  /// 公开的 v6 迁移入口（供测试验证 v5→v6 升级路径）。
  static Future<void> migrateToV6(Database db) => _migrateV6(db);

  /// 公开的 v7 迁移入口（供测试验证 v6→v7 升级路径）。
  static Future<void> migrateToV7(Database db) => _migrateV7(db);

  static Future<AppDatabase> open({
    String? path,
    DatabaseFactory? factory,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final dbPath = path ?? '${await dbFactory.getDatabasesPath()}/goaldesk.db';
    final db = await dbFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createSchema,
        onUpgrade: _migrateSchema,
      ),
    );
    return AppDatabase._(db);
  }

  static Future<void> _createSchema(Database db, int version) async {
    await _migrateV1(db);
    await _migrateV2(db);
    await _migrateV3(db);
    await _migrateV4(db);
    await _migrateV5(db);
    await _migrateV6(db);
    await _migrateV7(db);
  }

  static Future<void> _migrateSchema(Database db, int oldV, int newV) async {
    if (oldV < 2) {
      await _migrateV2(db);
    }
    if (oldV < 3) {
      await _migrateV3(db);
    }
    if (oldV < 4) {
      await _migrateV4(db);
    }
    if (oldV < 5) {
      await _migrateV5(db);
    }
    if (oldV < 6) {
      await _migrateV6(db);
    }
    if (oldV < 7) {
      await _migrateV7(db);
    }
  }

  /// ---- Version 1 ---- 原始任务/项目/提醒表
  static Future<void> _migrateV1(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS projects(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tasks(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        project_id INTEGER,
        title TEXT NOT NULL,
        notes TEXT,
        status INTEGER NOT NULL DEFAULT 0,
        priority INTEGER NOT NULL DEFAULT 1,
        due_at INTEGER,
        completed_at INTEGER,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY(project_id) REFERENCES projects(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS reminders(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id INTEGER NOT NULL,
        offset_minutes INTEGER NOT NULL,
        scheduled_at INTEGER NOT NULL,
        enabled INTEGER NOT NULL DEFAULT 1,
        FOREIGN KEY(task_id) REFERENCES tasks(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tasks_project ON tasks(project_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tasks_due ON tasks(due_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reminders_task ON reminders(task_id)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings(
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  /// ---- Version 2 ---- 习惯 / 日志 / 复盘 / 任务计时字段
  static Future<void> _migrateV2(Database db) async {
    // tasks 表新增计时字段（ALTER TABLE 幂等靠 try/catch，SQLite 没 IF NOT EXISTS 给列）
    for (final col in const [
      ('timer_direction', 'TEXT'),
      ('timer_duration_sec', 'INTEGER'),
      ('timer_start_at', 'INTEGER'),
    ]) {
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN ${col.$1} ${col.$2}');
      } catch (_) {}
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS habits(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        description TEXT,
        project_id INTEGER,
        color INTEGER NOT NULL,
        frequency TEXT NOT NULL,
        target_count INTEGER NOT NULL DEFAULT 1,
        unit TEXT,
        direction TEXT NOT NULL,
        negative_target INTEGER,
        reminder_times TEXT,
        start_date TEXT NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY(project_id) REFERENCES projects(id) ON DELETE SET NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS habit_logs(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        habit_id INTEGER NOT NULL,
        log_date TEXT NOT NULL,
        value REAL,
        note TEXT,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE,
        UNIQUE(habit_id, log_date)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_habits_project ON habits(project_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_habits_log_date ON habit_logs(log_date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_habits_log_habit ON habit_logs(habit_id)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS review_snapshots(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        week_start TEXT NOT NULL,
        week_end TEXT NOT NULL,
        tasks_done INTEGER NOT NULL DEFAULT 0,
        tasks_total INTEGER NOT NULL DEFAULT 0,
        tasks_overdue INTEGER NOT NULL DEFAULT 0,
        habits_streak_avg REAL NOT NULL DEFAULT 0,
        habits_completion_rate REAL NOT NULL DEFAULT 0,
        auto_summary TEXT,
        created_at INTEGER NOT NULL,
        UNIQUE(week_start)
      )
    ''');
  }

  /// ---- Version 3 ---- 跨设备同步元数据（uid / updated_at / deleted_at）
  ///
  /// 采用软删除：删除只写 deleted_at 墓碑，保证另一台设备能收到删除动作。
  static Future<void> _migrateV3(Database db) async {
    Future<void> addColumn(String table, String column, String type) async {
      try {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      } catch (_) {
        // 列已存在（重复迁移时忽略）。
      }
    }

    await addColumn('projects', 'uid', 'TEXT');
    await addColumn('projects', 'updated_at', 'INTEGER');
    await addColumn('projects', 'deleted_at', 'INTEGER');
    await addColumn('tasks', 'uid', 'TEXT');
    await addColumn('tasks', 'deleted_at', 'INTEGER');
    await addColumn('habits', 'uid', 'TEXT');
    await addColumn('habits', 'deleted_at', 'INTEGER');
    await addColumn('habit_logs', 'updated_at', 'INTEGER');
    await addColumn('habit_logs', 'deleted_at', 'INTEGER');

    // 老数据补齐：uid 用 SQLite 随机 16 字节生成，之后不再变化。
    for (final table in const ['projects', 'tasks', 'habits']) {
      await db.execute(
        "UPDATE $table SET uid = lower(hex(randomblob(16))) WHERE uid IS NULL OR uid = ''",
      );
    }
    await db.execute(
      'UPDATE projects SET updated_at = created_at WHERE updated_at IS NULL',
    );
    await db.execute(
      'UPDATE habit_logs SET updated_at = created_at WHERE updated_at IS NULL',
    );

    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_projects_uid ON projects(uid)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_tasks_uid ON tasks(uid)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_habits_uid ON habits(uid)',
    );
  }

  /// ---- Version 4 ---- 每日重复任务
  ///
  /// repeat_daily = 1 的任务在完成后的次日零点自动回到「待开始」，
  /// 用于「每天固定打卡」这类周期性事项。
  static Future<void> _migrateV4(Database db) async {
    try {
      await db.execute(
        'ALTER TABLE tasks ADD COLUMN repeat_daily INTEGER NOT NULL DEFAULT 0',
      );
    } catch (_) {
      // 列已存在（重复迁移时忽略）。
    }
  }

  /// ---- Version 5 ---- 完成事件流水
  ///
  /// 任务上的 completed_at 只会保留「最近一次」完成，每日重复任务次日复位后
  /// 就再也查不到历史。这里改为把每次完成写成一条流水，复盘趋势图与完成率
  /// 都读这张表，每日任务每天打卡才能如实累计。
  static Future<void> _migrateV5(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS task_completions(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id INTEGER NOT NULL,
        task_title TEXT,
        project_id INTEGER,
        completed_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_completions_time ON task_completions(completed_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_completions_task ON task_completions(task_id)',
    );
    // 回填历史完成记录，避免升级后趋势图突然变空。
    await db.execute('''
      INSERT INTO task_completions(task_id, task_title, project_id, completed_at)
      SELECT id, title, project_id, completed_at FROM tasks
      WHERE completed_at IS NOT NULL AND deleted_at IS NULL
    ''');
  }

  /// ---- Version 6 ---- 习惯计时
  ///
  /// 给 habits 表加计时字段（与 TaskItem 同构：direction / duration / start_at），
  /// 新建 habit_session_logs 表存计时会话记录（用于周复盘统计累计时长）。
  static Future<void> _migrateV6(Database db) async {
    Future<void> addColumn(String table, String column, String type) async {
      try {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      } catch (_) {
        // 列已存在（重复迁移时忽略）。
      }
    }

    // habits 加计时字段
    await addColumn('habits', 'timer_direction', 'TEXT');
    await addColumn('habits', 'timer_duration_sec', 'INTEGER');
    await addColumn('habits', 'timer_start_at', 'INTEGER');
    await addColumn('habits', 'total_duration_sec', 'INTEGER NOT NULL DEFAULT 0');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS habit_session_logs(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        habit_id INTEGER NOT NULL,
        start_at INTEGER NOT NULL,
        end_at INTEGER NOT NULL,
        duration_sec INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_session_habit ON habit_session_logs(habit_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_session_start ON habit_session_logs(start_at)',
    );
  }

  /// ---- Version 7 ---- 习惯排序
  ///
  /// 给 habits 表加 sort_order 列，支持用户在习惯页通过长按拖拽自由排布优先级。
  static Future<void> _migrateV7(Database db) async {
    try {
      await db.execute(
        'ALTER TABLE habits ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0',
      );
    } catch (_) {
      // 列已存在（重复迁移时忽略）。
    }
  }

  Future<void> close() => _db.close();

  static final Random _random = Random.secure();

  /// 32 位十六进制 uid：跨设备唯一标识，与本地自增 id 解耦。
  static String newUid() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  // ------------------------------------------------------------------ 项目

  Future<List<Project>> loadProjects() async {
    final rows = await _db.query(
      'projects',
      where: 'deleted_at IS NULL',
      orderBy: 'sort_order ASC, id ASC',
    );
    return rows.map(Project.fromMap).toList();
  }

  Future<int> insertProject(Project project) {
    return _db.insert('projects', {
      ...project.toMap(),
      'uid': newUid(),
      'updated_at': project.createdAt.millisecondsSinceEpoch,
    });
  }

  Future<void> updateProject(Project project) {
    return _db.update(
      'projects',
      {
        'name': project.name,
        'color': project.colorValue,
        'sort_order': project.sortOrder,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [project.id],
    );
  }

  /// 项目拖拽排序：一个 batch 把所有项目的 sort_order 一次性落库。
  Future<void> applyProjectOrder(List<Project> ordered) async {
    final batch = _db.batch();
    for (var i = 0; i < ordered.length; i++) {
      batch.update(
        'projects',
        {'sort_order': i, 'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [ordered[i].id],
      );
    }
    await batch.commit(noResult: true);
  }

  /// 习惯拖拽排序：一个 batch 把所有习惯的 sort_order 一次性落库。
  Future<void> applyHabitOrder(List<Habit> ordered) async {
    final batch = _db.batch();
    for (var i = 0; i < ordered.length; i++) {
      batch.update(
        'habits',
        {'sort_order': i, 'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [ordered[i].id],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteProject(int id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      // 软删除项目：保留墓碑供另一台设备同步；任务/习惯解除归属。
      await txn.update(
        'projects',
        {'deleted_at': now, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'tasks',
        {'project_id': null, 'updated_at': now},
        where: 'project_id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'habits',
        {'project_id': null, 'updated_at': now},
        where: 'project_id = ?',
        whereArgs: [id],
      );
    });
  }

  // ------------------------------------------------------------------ 任务

  Future<List<TaskItem>> loadTasks() async {
    final rows = await _db.query(
      'tasks',
      where: 'deleted_at IS NULL',
      orderBy: 'sort_order ASC, id ASC',
    );
    final reminderRows = await _db.query(
      'reminders',
      columns: ['task_id', 'offset_minutes'],
    );
    final offsets = <int, List<int>>{};
    for (final row in reminderRows) {
      final taskId = (row['task_id'] as num).toInt();
      offsets
          .putIfAbsent(taskId, () => [])
          .add((row['offset_minutes'] as num).toInt());
    }
    return rows
        .map(
          (row) => TaskItem.fromMap(
            row,
            reminderOffsets: offsets[(row['id'] as num).toInt()] ?? const [],
          ),
        )
        .toList();
  }

  Future<int> insertTask(TaskItem task) {
    return _db.insert('tasks', {...task.toMap(), 'uid': newUid()});
  }

  Future<void> updateTask(TaskItem task) {
    return _db.update(
      'tasks',
      task.copyWith(id: 0).toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [task.id],
    );
  }

  Future<void> deleteTask(int id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      await txn.delete('reminders', where: 'task_id = ?', whereArgs: [id]);
      await txn.update(
        'tasks',
        {'deleted_at': now, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  /// 撤销删除：把墓碑列清空，让任务重新出现在列表里。
  Future<void> restoreTask(int id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.update(
      'tasks',
      {'deleted_at': null, 'updated_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 批量持久化某一状态下的顺序与完成状态。
  Future<void> applyOrder(List<TaskItem> ordered) async {
    final batch = _db.batch();
    for (var i = 0; i < ordered.length; i++) {
      final task = ordered[i];
      batch.update(
        'tasks',
        {
          'sort_order': i,
          'status': task.status.index,
          'completed_at': task.completedAt?.millisecondsSinceEpoch,
          'updated_at': task.updatedAt.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [task.id],
      );
    }
    await batch.commit(noResult: true);
  }

  // ------------------------------------------------------------------ 完成流水

  /// 记录一次任务完成。
  Future<void> recordCompletion(TaskItem task, DateTime at) {
    return _db.insert('task_completions', {
      'task_id': task.id,
      'task_title': task.title,
      'project_id': task.projectId,
      'completed_at': at.millisecondsSinceEpoch,
    });
  }

  /// 撤销完成：删掉该任务最近的一条完成记录。
  Future<void> removeLastCompletion(int taskId) async {
    await _db.delete(
      'task_completions',
      where:
          'id = (SELECT id FROM task_completions WHERE task_id = ? '
          'ORDER BY completed_at DESC, id DESC LIMIT 1)',
      whereArgs: [taskId],
    );
  }

  /// 读取全部完成流水（按时间升序）。
  Future<List<TaskCompletion>> loadTaskCompletions() async {
    final rows = await _db.query(
      'task_completions',
      orderBy: 'completed_at ASC',
    );
    return [for (final row in rows) TaskCompletion.fromMap(row)];
  }

  // ------------------------------------------------------------------ 提醒

  Future<int> insertReminder(
    int taskId,
    int offsetMinutes,
    DateTime scheduledAt,
  ) {
    return _db.insert('reminders', {
      'task_id': taskId,
      'offset_minutes': offsetMinutes,
      'scheduled_at': scheduledAt.millisecondsSinceEpoch,
    });
  }

  Future<List<StoredReminder>> remindersForTask(int taskId) async {
    final rows = await _db.query(
      'reminders',
      where: 'task_id = ?',
      whereArgs: [taskId],
    );
    return rows
        .map(
          (row) => StoredReminder(
            id: (row['id'] as num).toInt(),
            taskId: (row['task_id'] as num).toInt(),
            offsetMinutes: (row['offset_minutes'] as num).toInt(),
            scheduledAt: DateTime.fromMillisecondsSinceEpoch(
              (row['scheduled_at'] as num).toInt(),
            ),
          ),
        )
        .toList();
  }

  Future<List<StoredReminder>> allReminders() async {
    final rows = await _db.query('reminders', where: 'enabled = 1');
    return rows
        .map(
          (row) => StoredReminder(
            id: (row['id'] as num).toInt(),
            taskId: (row['task_id'] as num).toInt(),
            offsetMinutes: (row['offset_minutes'] as num).toInt(),
            scheduledAt: DateTime.fromMillisecondsSinceEpoch(
              (row['scheduled_at'] as num).toInt(),
            ),
          ),
        )
        .toList();
  }

  Future<void> deleteRemindersForTask(int taskId) {
    return _db.delete('reminders', where: 'task_id = ?', whereArgs: [taskId]);
  }

  Future<void> clearReminders() => _db.delete('reminders');

  // ------------------------------------------------------------------ 习惯

  Future<List<Habit>> loadHabits() async {
    final rows = await _db.query(
      'habits',
      where: 'deleted_at IS NULL',
      orderBy: 'archived ASC, sort_order ASC, id ASC',
    );
    return rows.map(Habit.fromMap).toList();
  }

  Future<int> insertHabit(Habit habit) async {
    // 新习惯自动插到末尾：取当前最大 sort_order + 1，保证不会跟老习惯撞序。
    final maxRow = await _db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), -1) AS m FROM habits WHERE deleted_at IS NULL',
    );
    final maxOrder = (maxRow.first['m'] as num?)?.toInt() ?? -1;
    return _db.insert(
      'habits',
      {...habit.toMap(), 'uid': newUid(), 'sort_order': maxOrder + 1},
    );
  }

  Future<void> updateHabit(Habit habit) {
    return _db.update(
      'habits',
      {
        ...habit.copyWith(id: 0).toMap()..remove('id'),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [habit.id],
    );
  }

  Future<void> deleteHabit(int id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      await txn.update(
        'habit_logs',
        {'deleted_at': now, 'updated_at': now},
        where: 'habit_id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'habits',
        {'deleted_at': now, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  /// 撤销删除习惯：连同之前被一并打上墓碑的打卡记录一起恢复。
  Future<void> restoreHabit(int id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      await txn.update(
        'habits',
        {'deleted_at': null, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.update(
        'habit_logs',
        {'deleted_at': null, 'updated_at': now},
        where: 'habit_id = ?',
        whereArgs: [id],
      );
    });
  }

  // ------------------------------------------------------------------ 习惯日志

  Future<List<HabitLog>> loadHabitLogs({
    int? habitId,
    String? dateFrom,
    String? dateTo,
  }) async {
    final where = <String>['deleted_at IS NULL'];
    final args = <Object?>[];
    if (habitId != null) {
      where.add('habit_id = ?');
      args.add(habitId);
    }
    if (dateFrom != null) {
      where.add('log_date >= ?');
      args.add(dateFrom);
    }
    if (dateTo != null) {
      where.add('log_date <= ?');
      args.add(dateTo);
    }
    final rows = await _db.query(
      'habit_logs',
      where: where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'log_date ASC, id ASC',
    );
    return rows.map(HabitLog.fromMap).toList();
  }

  /// upsert：某习惯某日期的打卡记录（UNIQUE 冲突时覆盖）。
  Future<int> upsertHabitLog(HabitLog log) {
    return _db.insert('habit_logs', {
      ...log.toMap(),
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteHabitLog(int id) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _db.update(
      'habit_logs',
      {'deleted_at': now, 'updated_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ------------------------------------------------------------------ 习惯计时会话

  Future<int> insertHabitSession({
    required int habitId,
    required DateTime startAt,
    required DateTime endAt,
    required int durationSec,
  }) {
    return _db.insert('habit_session_logs', {
      'habit_id': habitId,
      'start_at': startAt.millisecondsSinceEpoch,
      'end_at': endAt.millisecondsSinceEpoch,
      'duration_sec': durationSec,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// 某习惯累计计时总时长（秒）。
  Future<int> sumHabitDuration(int habitId) async {
    final rows = await _db.rawQuery(
      'SELECT COALESCE(SUM(duration_sec), 0) AS total FROM habit_session_logs WHERE habit_id = ?',
      [habitId],
    );
    return (rows.first['total'] as num?)?.toInt() ?? 0;
  }

  /// 某时间范围内的累计时长（秒），用于周复盘。
  Future<int> sumHabitDurationInRange(
    int habitId,
    DateTime from,
    DateTime to,
  ) async {
    final rows = await _db.rawQuery(
      'SELECT COALESCE(SUM(duration_sec), 0) AS total FROM habit_session_logs '
      'WHERE habit_id = ? AND start_at >= ? AND start_at <= ?',
      [
        habitId,
        from.millisecondsSinceEpoch,
        to.millisecondsSinceEpoch,
      ],
    );
    return (rows.first['total'] as num?)?.toInt() ?? 0;
  }

  // ------------------------------------------------------------------ 设置

  Future<AppSettings> loadAppSettings() async {
    final rows = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [settingsKey],
    );
    if (rows.isEmpty) return AppSettings();
    return AppSettings.decode(rows.first['value'] as String?);
  }

  Future<void> saveAppSettings(AppSettings settings) async {
    await _db.insert('settings', {
      'key': settingsKey,
      'value': settings.encode(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ------------------------------------------------------------------ 备份

  Future<Map<String, Object?>> dumpAll() async {
    return {
      'projects': await _db.query('projects'),
      'tasks': await _db.query('tasks'),
      'reminders': await _db.query('reminders'),
      'habits': await _db.query('habits'),
      'habit_logs': await _db.query('habit_logs'),
      'habit_session_logs': await _db.query('habit_session_logs'),
      'review_snapshots': await _db.query('review_snapshots'),
      'task_completions': await _db.query('task_completions'),
    };
  }

  /// 覆盖式恢复：仅接受白名单字段，避免异常数据破坏表结构。
  Future<void> replaceAll(Map<String, dynamic> data) async {
    final projects = (data['projects'] as List?) ?? const [];
    final tasks = (data['tasks'] as List?) ?? const [];
    final reminders = (data['reminders'] as List?) ?? const [];
    final habits = (data['habits'] as List?) ?? const [];
    final habitLogs = (data['habit_logs'] as List?) ?? const [];
    final habitSessions = (data['habit_session_logs'] as List?) ?? const [];
    final snapshots = (data['review_snapshots'] as List?) ?? const [];
    final completions = (data['task_completions'] as List?) ?? const [];

    await _db.transaction((txn) async {
      await txn.delete('review_snapshots');
      await txn.delete('habit_session_logs');
      await txn.delete('habit_logs');
      await txn.delete('habits');
      await txn.delete('reminders');
      await txn.delete('task_completions');
      await txn.delete('tasks');
      await txn.delete('projects');

      for (final raw in projects) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        await txn.insert('projects', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'name': (map['name'] as String?)?.toString() ?? '未命名项目',
          'color': (map['color'] as num?)?.toInt() ?? AppColors.accentValue,
          'sort_order': (map['sort_order'] as num?)?.toInt() ?? 0,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'uid': _restoredUid(map['uid']),
          'updated_at': (map['updated_at'] as num?)?.toInt() ?? 0,
          'deleted_at': (map['deleted_at'] as num?)?.toInt(),
        });
      }

      for (final raw in tasks) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final title = (map['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) continue;
        await txn.insert('tasks', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'project_id': (map['project_id'] as num?)?.toInt(),
          'title': title,
          'notes': map['notes'] as String?,
          'status': ((map['status'] as num?)?.toInt() ?? 0).clamp(0, 2),
          'priority': ((map['priority'] as num?)?.toInt() ?? 1).clamp(0, 2),
          'due_at': (map['due_at'] as num?)?.toInt(),
          'completed_at': (map['completed_at'] as num?)?.toInt(),
          'sort_order': (map['sort_order'] as num?)?.toInt() ?? 0,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'updated_at':
              (map['updated_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'timer_direction': map['timer_direction'] as String?,
          'timer_duration_sec': (map['timer_duration_sec'] as num?)?.toInt(),
          'timer_start_at': (map['timer_start_at'] as num?)?.toInt(),
          'repeat_daily': ((map['repeat_daily'] as num?)?.toInt() ?? 0) == 0
              ? 0
              : 1,
          'uid': _restoredUid(map['uid']),
          'deleted_at': (map['deleted_at'] as num?)?.toInt(),
        });
      }

      for (final raw in completions) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final taskId = (map['task_id'] as num?)?.toInt();
        final completedAt = (map['completed_at'] as num?)?.toInt();
        if (taskId == null || completedAt == null) continue;
        await txn.insert('task_completions', {
          'task_id': taskId,
          'task_title': map['task_title'] as String?,
          'project_id': (map['project_id'] as num?)?.toInt(),
          'completed_at': completedAt,
        });
      }
      // 兼容 v2.0.x 的旧备份（那时还没有完成流水表）：用已完成任务回填一次。
      if (completions.isEmpty) {
        await txn.rawInsert(
          'INSERT INTO task_completions(task_id, task_title, project_id, completed_at) '
          'SELECT id, title, project_id, completed_at FROM tasks '
          'WHERE completed_at IS NOT NULL AND deleted_at IS NULL',
        );
      }

      for (final raw in reminders) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final taskId = (map['task_id'] as num?)?.toInt();
        if (taskId == null) continue;
        await txn.insert('reminders', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'task_id': taskId,
          'offset_minutes': (map['offset_minutes'] as num?)?.toInt() ?? 30,
          'scheduled_at':
              (map['scheduled_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'enabled': (map['enabled'] as num?)?.toInt() ?? 1,
        });
      }

      for (final raw in habits) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final title = (map['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) continue;
        await txn.insert('habits', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'title': title,
          'description': map['description'] as String?,
          'project_id': (map['project_id'] as num?)?.toInt(),
          'color': (map['color'] as num?)?.toInt() ?? AppColors.accentValue,
          'frequency': (map['frequency'] as String?) ?? 'daily',
          'target_count': ((map['target_count'] as num?)?.toInt() ?? 1).clamp(
            Habit.minTargetCount,
            Habit.maxTargetCount,
          ),
          'unit': map['unit'] as String?,
          'direction': (map['direction'] as String?) ?? 'positive',
          'negative_target': ((map['negative_target'] as num?)?.toInt())?.clamp(
            0,
            Habit.maxTargetCount,
          ),
          'reminder_times': map['reminder_times'] as String?,
          'start_date': (map['start_date'] as String?) ?? '1970-01-01',
          'archived': (map['archived'] as num?)?.toInt() ?? 0,
          'sort_order': (map['sort_order'] as num?)?.toInt() ?? 0,
          'timer_direction': map['timer_direction'] as String?,
          'timer_duration_sec': (map['timer_duration_sec'] as num?)?.toInt(),
          'timer_start_at': (map['timer_start_at'] as num?)?.toInt(),
          'total_duration_sec':
              (map['total_duration_sec'] as num?)?.toInt() ?? 0,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'updated_at':
              (map['updated_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'uid': _restoredUid(map['uid']),
          'deleted_at': (map['deleted_at'] as num?)?.toInt(),
        });
      }

      for (final raw in habitLogs) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final habitId = (map['habit_id'] as num?)?.toInt();
        final logDate = (map['log_date'] as String?) ?? '';
        if (habitId == null || logDate.isEmpty) continue;
        await txn.insert('habit_logs', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'habit_id': habitId,
          'log_date': logDate,
          'value': (map['value'] as num?)?.toDouble(),
          'note': map['note'] as String?,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'updated_at':
              (map['updated_at'] as num?)?.toInt() ??
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
          'deleted_at': (map['deleted_at'] as num?)?.toInt(),
        });
      }

      for (final raw in snapshots) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        await txn.insert('review_snapshots', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'week_start': (map['week_start'] as String?) ?? '',
          'week_end': (map['week_end'] as String?) ?? '',
          'tasks_done': (map['tasks_done'] as num?)?.toInt() ?? 0,
          'tasks_total': (map['tasks_total'] as num?)?.toInt() ?? 0,
          'tasks_overdue': (map['tasks_overdue'] as num?)?.toInt() ?? 0,
          'habits_streak_avg':
              (map['habits_streak_avg'] as num?)?.toDouble() ?? 0,
          'habits_completion_rate':
              (map['habits_completion_rate'] as num?)?.toDouble() ?? 0,
          'auto_summary': map['auto_summary'] as String?,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        });
      }

      for (final raw in habitSessions) {
        if (raw is! Map) continue;
        final map = Map<String, Object?>.from(raw);
        final habitId = (map['habit_id'] as num?)?.toInt();
        final startAt = (map['start_at'] as num?)?.toInt();
        final endAt = (map['end_at'] as num?)?.toInt();
        final durationSec = (map['duration_sec'] as num?)?.toInt();
        if (habitId == null || startAt == null || endAt == null || durationSec == null) continue;
        await txn.insert('habit_session_logs', {
          if (map['id'] is num) 'id': (map['id'] as num).toInt(),
          'habit_id': habitId,
          'start_at': startAt,
          'end_at': endAt,
          'duration_sec': durationSec,
          'created_at':
              (map['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        });
      }
    });
  }

  // ------------------------------------------------------------------ 跨设备同步

  static List<Map<String, Object?>> _records(Object? raw) {
    if (raw is! List) return const [];
    final result = <Map<String, Object?>>[];
    for (final item in raw) {
      if (item is Map) result.add(Map<String, Object?>.from(item));
    }
    return result;
  }

  static String? _uidOf(Map<String, Object?> record) {
    final uid = record['uid'];
    if (uid is! String || uid.isEmpty) return null;
    return uid;
  }

  static int _intOf(Object? value, [int fallback = 0]) {
    if (value is num) return value.toInt();
    return fallback;
  }

  static String _textOf(Object? value, String fallback) {
    if (value is String && value.trim().isNotEmpty) return value;
    return fallback;
  }

  static int? _nullableIntOf(Object? value) =>
      value is num ? value.toInt() : null;

  static String _restoredUid(Object? raw) {
    if (raw is String && raw.isNotEmpty) return raw;
    return newUid();
  }

  /// 导出可同步的记录：全部以 uid 表示，跨设备不依赖本地自增 id。
  Future<Map<String, List<Map<String, Object?>>>> exportSyncRecords() async {
    final projectUidById = <int, String>{};
    final projects = <Map<String, Object?>>[];
    for (final row in await _db.query('projects')) {
      final uid = row['uid'] as String?;
      if (uid == null || uid.isEmpty) continue;
      projectUidById[(row['id'] as num).toInt()] = uid;
      projects.add({
        'uid': uid,
        'name': row['name'],
        'color': row['color'],
        'sort_order': row['sort_order'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'] ?? row['created_at'],
        'deleted_at': row['deleted_at'],
      });
    }

    final offsets = <int, List<int>>{};
    for (final row in await _db.query(
      'reminders',
      columns: ['task_id', 'offset_minutes'],
    )) {
      final taskId = (row['task_id'] as num).toInt();
      offsets
          .putIfAbsent(taskId, () => [])
          .add((row['offset_minutes'] as num).toInt());
    }

    final tasks = <Map<String, Object?>>[];
    for (final row in await _db.query('tasks')) {
      final uid = row['uid'] as String?;
      if (uid == null || uid.isEmpty) continue;
      final projectId = (row['project_id'] as num?)?.toInt();
      final taskId = (row['id'] as num).toInt();
      tasks.add({
        'uid': uid,
        'project_uid': projectId == null ? null : projectUidById[projectId],
        'title': row['title'],
        'notes': row['notes'],
        'status': row['status'],
        'priority': row['priority'],
        'due_at': row['due_at'],
        'completed_at': row['completed_at'],
        'sort_order': row['sort_order'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'],
        'deleted_at': row['deleted_at'],
        'timer_direction': row['timer_direction'],
        'timer_duration_sec': row['timer_duration_sec'],
        'timer_start_at': row['timer_start_at'],
        'repeat_daily': row['repeat_daily'],
        'reminder_offsets': offsets[taskId] ?? const <int>[],
      });
    }

    final habitUidById = <int, String>{};
    final habits = <Map<String, Object?>>[];
    for (final row in await _db.query('habits')) {
      final uid = row['uid'] as String?;
      if (uid == null || uid.isEmpty) continue;
      habitUidById[(row['id'] as num).toInt()] = uid;
      habits.add({
        'uid': uid,
        'title': row['title'],
        'description': row['description'],
        'project_uid': projectUidById[(row['project_id'] as num?)?.toInt()],
        'color': row['color'],
        'frequency': row['frequency'],
        'target_count': row['target_count'],
        'unit': row['unit'],
        'direction': row['direction'],
        'negative_target': row['negative_target'],
        'reminder_times': row['reminder_times'],
        'start_date': row['start_date'],
        'archived': row['archived'],
        'sort_order': row['sort_order'],
        'timer_direction': row['timer_direction'],
        'timer_duration_sec': row['timer_duration_sec'],
        'timer_start_at': row['timer_start_at'],
        'total_duration_sec': row['total_duration_sec'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'] ?? row['created_at'],
        'deleted_at': row['deleted_at'],
      });
    }

    final habitLogs = <Map<String, Object?>>[];
    for (final row in await _db.query('habit_logs')) {
      final habitUid = habitUidById[(row['habit_id'] as num?)?.toInt()];
      if (habitUid == null) continue;
      habitLogs.add({
        'habit_uid': habitUid,
        'log_date': row['log_date'],
        'value': row['value'],
        'note': row['note'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'] ?? row['created_at'],
        'deleted_at': row['deleted_at'],
      });
    }

    return {
      'projects': projects,
      'tasks': tasks,
      'habits': habits,
      'habit_logs': habitLogs,
    };
  }

  Future<void> _replaceReminders(
    Transaction txn,
    int taskId,
    Map<String, Object?> record,
  ) async {
    await txn.delete('reminders', where: 'task_id = ?', whereArgs: [taskId]);
    if (record['deleted_at'] != null) return;
    final dueAt = record['due_at'];
    if (dueAt is! num || _intOf(record['status']) == 2) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final rawOffsets = record['reminder_offsets'];
    final offsets = <int>{};
    if (rawOffsets is List) {
      for (final value in rawOffsets) {
        if (value is num) offsets.add(value.toInt());
      }
    }
    for (final offset in offsets) {
      if (offset <= 0) continue;
      final at = dueAt.toInt() - offset * 60000;
      if (at <= now) continue;
      await txn.insert('reminders', {
        'task_id': taskId,
        'offset_minutes': offset,
        'scheduled_at': at,
      });
    }
  }

  /// 合并另一台设备的记录：按 uid 匹配，updated_at 新者胜出，相等时保留本地。
  Future<SyncApplyResult> applySyncRecords(Map<String, dynamic> records) async {
    final incomingProjects = _records(records['projects']);
    final incomingTasks = _records(records['tasks']);
    final incomingHabits = _records(records['habits']);
    final incomingLogs = _records(records['habit_logs']);

    var appliedProjects = 0;
    var appliedTasks = 0;
    var appliedHabits = 0;
    var appliedLogs = 0;

    await _db.transaction((txn) async {
      // ---- 项目 ----
      // 预载本地 uid→id 与 id→updated_at，避免逐条记录再查一次数据库。
      final projectIdByUid = <String, int>{};
      final projectUpdatedById = <int, int>{};
      for (final row in await txn.query(
        'projects',
        columns: ['id', 'uid', 'updated_at'],
      )) {
        final id = (row['id'] as num).toInt();
        projectUpdatedById[id] = _intOf(row['updated_at']);
        final uid = row['uid'] as String?;
        if (uid != null && uid.isNotEmpty) projectIdByUid[uid] = id;
      }
      for (final record in incomingProjects) {
        final uid = _uidOf(record);
        if (uid == null) continue;
        final incomingUpdated = _intOf(record['updated_at']);
        final values = {
          'name': _textOf(record['name'], '未命名项目'),
          'color': _intOf(record['color'], AppColors.accentValue),
          'sort_order': _intOf(record['sort_order']),
          'updated_at': incomingUpdated,
          'deleted_at': _nullableIntOf(record['deleted_at']),
        };
        final localId = projectIdByUid[uid];
        if (localId == null) {
          projectIdByUid[uid] = await txn.insert('projects', {
            'uid': uid,
            'created_at': _intOf(
              record['created_at'],
              DateTime.now().millisecondsSinceEpoch,
            ),
            ...values,
          });
          appliedProjects++;
        } else if (incomingUpdated > (projectUpdatedById[localId] ?? 0)) {
          await txn.update(
            'projects',
            values,
            where: 'id = ?',
            whereArgs: [localId],
          );
          appliedProjects++;
        }
      }

      // ---- 任务 ----
      final taskIdByUid = <String, int>{};
      final taskUpdatedById = <int, int>{};
      for (final row in await txn.query(
        'tasks',
        columns: ['id', 'uid', 'updated_at'],
      )) {
        final id = (row['id'] as num).toInt();
        taskUpdatedById[id] = _intOf(row['updated_at']);
        final uid = row['uid'] as String?;
        if (uid != null && uid.isNotEmpty) taskIdByUid[uid] = id;
      }
      for (final record in incomingTasks) {
        final uid = _uidOf(record);
        if (uid == null) continue;
        final title = _textOf(record['title'], '');
        if (title.isEmpty) continue;
        final incomingUpdated = _intOf(record['updated_at']);
        final values = {
          'project_id': projectIdByUid[record['project_uid']],
          'title': title,
          'notes': record['notes'] as String?,
          'status': _intOf(record['status']).clamp(0, 2),
          'priority': _intOf(record['priority'], 1).clamp(0, 2),
          'due_at': _nullableIntOf(record['due_at']),
          'completed_at': _nullableIntOf(record['completed_at']),
          'sort_order': _intOf(record['sort_order']),
          'updated_at': incomingUpdated,
          'deleted_at': _nullableIntOf(record['deleted_at']),
          'timer_direction': record['timer_direction'] as String?,
          'timer_duration_sec': _nullableIntOf(record['timer_duration_sec']),
          'timer_start_at': _nullableIntOf(record['timer_start_at']),
          'repeat_daily': _intOf(record['repeat_daily']) == 0 ? 0 : 1,
        };
        final localId = taskIdByUid[uid];
        if (localId == null) {
          taskIdByUid[uid] = await txn.insert('tasks', {
            'uid': uid,
            'created_at': _intOf(
              record['created_at'],
              DateTime.now().millisecondsSinceEpoch,
            ),
            ...values,
          });
          appliedTasks++;
        } else if (incomingUpdated > (taskUpdatedById[localId] ?? 0)) {
          await txn.update(
            'tasks',
            values,
            where: 'id = ?',
            whereArgs: [localId],
          );
          appliedTasks++;
        } else {
          continue;
        }
        await _replaceReminders(txn, taskIdByUid[uid]!, record);
      }

      // ---- 习惯 ----
      final habitIdByUid = <String, int>{};
      final habitUpdatedById = <int, int>{};
      for (final row in await txn.query(
        'habits',
        columns: ['id', 'uid', 'updated_at'],
      )) {
        final id = (row['id'] as num).toInt();
        habitUpdatedById[id] = _intOf(row['updated_at']);
        final uid = row['uid'] as String?;
        if (uid != null && uid.isNotEmpty) habitIdByUid[uid] = id;
      }
      for (final record in incomingHabits) {
        final uid = _uidOf(record);
        if (uid == null) continue;
        final title = _textOf(record['title'], '');
        if (title.isEmpty) continue;
        final incomingUpdated = _intOf(record['updated_at']);
        final values = {
          'title': title,
          'description': record['description'] as String?,
          'project_id': projectIdByUid[record['project_uid']],
          'color': _intOf(record['color'], AppColors.accentValue),
          'frequency': _textOf(record['frequency'], 'daily'),
          'target_count': _intOf(record['target_count'], 1),
          'unit': record['unit'] as String?,
          'direction': _textOf(record['direction'], 'positive'),
          'negative_target': _nullableIntOf(record['negative_target']),
          'reminder_times': record['reminder_times'] as String?,
          'start_date': _textOf(record['start_date'], '1970-01-01'),
          'archived': _intOf(record['archived']),
          'sort_order': _intOf(record['sort_order']),
          'timer_direction': record['timer_direction'] as String?,
          'timer_duration_sec': _nullableIntOf(record['timer_duration_sec']),
          'timer_start_at': _nullableIntOf(record['timer_start_at']),
          'total_duration_sec': _intOf(record['total_duration_sec']),
          'updated_at': incomingUpdated,
          'deleted_at': _nullableIntOf(record['deleted_at']),
        };
        final localId = habitIdByUid[uid];
        if (localId == null) {
          habitIdByUid[uid] = await txn.insert('habits', {
            'uid': uid,
            'created_at': _intOf(
              record['created_at'],
              DateTime.now().millisecondsSinceEpoch,
            ),
            ...values,
          });
          appliedHabits++;
        } else if (incomingUpdated > (habitUpdatedById[localId] ?? 0)) {
          await txn.update(
            'habits',
            values,
            where: 'id = ?',
            whereArgs: [localId],
          );
          appliedHabits++;
        }
      }

      // ---- 习惯日志：以 (habit_uid, log_date) 为键，updated_at 新者胜出 ----
      final logIdByKey = <String, int>{};
      final logUpdatedByKey = <String, int>{};
      for (final row in await txn.query(
        'habit_logs',
        columns: ['id', 'habit_id', 'log_date', 'updated_at'],
      )) {
        final key = '${(row['habit_id'] as num).toInt()}|${row['log_date']}';
        logIdByKey[key] = (row['id'] as num).toInt();
        logUpdatedByKey[key] = _intOf(row['updated_at']);
      }
      for (final record in incomingLogs) {
        final habitUid = record['habit_uid'];
        final logDate = record['log_date'];
        if (habitUid is! String || logDate is! String || logDate.isEmpty) {
          continue;
        }
        final habitId = habitIdByUid[habitUid];
        if (habitId == null) continue;
        final key = '$habitId|$logDate';
        final incomingUpdated = _intOf(record['updated_at']);
        final values = {
          'habit_id': habitId,
          'log_date': logDate,
          'value': (record['value'] as num?)?.toDouble(),
          'note': record['note'] as String?,
          'updated_at': incomingUpdated,
          'deleted_at': _nullableIntOf(record['deleted_at']),
        };
        final localId = logIdByKey[key];
        if (localId == null) {
          logIdByKey[key] = await txn.insert('habit_logs', {
            'created_at': _intOf(
              record['created_at'],
              DateTime.now().millisecondsSinceEpoch,
            ),
            ...values,
          });
          appliedLogs++;
        } else if (incomingUpdated > (logUpdatedByKey[key] ?? 0)) {
          await txn.update(
            'habit_logs',
            values,
            where: 'id = ?',
            whereArgs: [localId],
          );
          appliedLogs++;
        }
      }
    });

    return SyncApplyResult(
      projects: appliedProjects,
      tasks: appliedTasks,
      habits: appliedHabits,
      habitLogs: appliedLogs,
    );
  }

  /// 清空全部用户数据（包括应用锁设置），不删除数据库文件本身。
  Future<void> clearAllData() async {
    await _db.transaction((txn) async {
      await txn.delete('review_snapshots');
      await txn.delete('habit_session_logs');
      await txn.delete('habit_logs');
      await txn.delete('habits');
      await txn.delete('reminders');
      await txn.delete('task_completions');
      await txn.delete('tasks');
      await txn.delete('projects');
      await txn.delete('settings');
    });
  }

  // ------------------------------------------------------------------ 复盘快照

  Future<int> insertSnapshot(Map<String, Object?> row) {
    return _db.insert(
      'review_snapshots',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 历史周复盘列表：按周倒序（最近的周在最前）。
  Future<List<ReviewSnapshot>> loadSnapshots() async {
    final rows = await _db.query(
      'review_snapshots',
      orderBy: 'week_start DESC',
    );
    return rows.map(ReviewSnapshot.fromMap).toList();
  }
}
