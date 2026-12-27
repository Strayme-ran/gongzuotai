import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 测试 v5 → v6 迁移：老用户升级后 habits 表新增计时列 + 新建 habit_session_logs 表。
void main() {
  setUpAll(sqfliteFfiInit);

  late String dbPath;

  setUp(() async {
    // sqflite_ffi 内存模式不支持关闭后重开，用临时文件。
    final dir = await databaseFactoryFfi.getDatabasesPath();
    dbPath = '$dir/migrate_v6_test_${DateTime.now().millisecondsSinceEpoch}.db';
  });

  tearDown(() async {
    try {
      await databaseFactoryFfi.deleteDatabase(dbPath);
    } catch (_) {}
  });

  Future<Database> openV5() async {
    return databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: (db, version) async => await _createV5Schema(db),
      ),
    );
  }

  Future<Database> openV6({int existingVersion = 5}) async {
    return databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, version) async {
          await _createV5Schema(db);
          await AppDatabase.migrateToV6(db);
        },
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 6) await AppDatabase.migrateToV6(db);
        },
      ),
    );
  }

  test('v5 → v6：习惯加载正常，计时字段默认值正确', () async {
    final v5db = await openV5();
    await v5db.insert('habits', {
      'id': 1,
      'title': '每日阅读',
      'description': '读完一章',
      'project_id': null,
      'color_value': 0xFF3155D8,
      'frequency': 'daily',
      'target_count': 1,
      'unit': null,
      'direction': 'positive',
      'negative_target': null,
      'reminder_times': '["09:00"]',
      'start_date': '2026-10-01',
      'archived': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
    await v5db.close();

    final db = await openV6();
    final rows = await db.query('habits');
    expect(rows.length, 1);
    final row = rows.single;

    // 老字段完好
    expect(row['title'], '每日阅读');
    expect(row['frequency'], 'daily');

    // v6 新列有合理默认值
    expect(row['timer_direction'], isNull);
    expect(row['timer_duration_sec'], isNull);
    expect(row['timer_start_at'], isNull);
    expect(row['total_duration_sec'], 0);

    await db.close();
  });

  test('v5 → v6：habit_session_logs 表已创建且可用', () async {
    final v5db = await openV5();
    await v5db.close();

    final db = await openV6();

    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='habit_session_logs'",
    );
    expect(tables.length, 1);

    // 插一条会话
    await db.insert('habits', {
      'title': '学习',
      'color_value': 0xFF3155D8,
      'frequency': 'daily',
      'target_count': 1,
      'direction': 'positive',
      'reminder_times': '[]',
      'start_date': '2026-10-25',
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
    final habitRows = await db.query('habits');
    final habitId = habitRows.first['id'] as int;

    await db.insert('habit_session_logs', {
      'habit_id': habitId,
      'start_at': DateTime(2026, 10, 25, 9).millisecondsSinceEpoch,
      'end_at': DateTime(2026, 10, 25, 9, 25).millisecondsSinceEpoch,
      'duration_sec': 25 * 60,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    await db.insert('habit_session_logs', {
      'habit_id': habitId,
      'start_at': DateTime(2026, 10, 26, 9).millisecondsSinceEpoch,
      'end_at': DateTime(2026, 10, 26, 9, 30).millisecondsSinceEpoch,
      'duration_sec': 30 * 60,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });

    final sum = await db.rawQuery(
      'SELECT COALESCE(SUM(duration_sec), 0) AS total FROM habit_session_logs WHERE habit_id = ?',
      [habitId],
    );
    expect(sum.first['total'], 55 * 60);

    await db.close();
  });

  test('v6 新建习惯带计时器字段正常读写', () async {
    final db = await openV6();

    await db.insert('habits', {
      'title': '番茄钟',
      'color_value': 0xFFE53935,
      'frequency': 'daily',
      'target_count': 1,
      'direction': 'positive',
      'reminder_times': '[]',
      'start_date': '2026-10-25',
      'timer_direction': 'reverse',
      'timer_duration_sec': 25 * 60,
      'total_duration_sec': 120,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });

    final rows = await db.query('habits');
    expect(rows.length, 1);
    final row = rows.single;
    expect(row['title'], '番茄钟');
    expect(row['timer_direction'], 'reverse');
    expect(row['timer_duration_sec'], 25 * 60);
    expect(row['total_duration_sec'], 120);

    await db.close();
  });
}

/// ---- V5 schema ----
Future<void> _createV5Schema(Database db) async {
  await db.execute('''
    CREATE TABLE projects(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      color_value INTEGER NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE tasks(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      description TEXT,
      project_id INTEGER,
      status TEXT NOT NULL,
      priority TEXT NOT NULL,
      due_at INTEGER,
      sort_order INTEGER NOT NULL DEFAULT 0,
      completed_at INTEGER,
      timer_direction TEXT,
      timer_duration_sec INTEGER,
      timer_start_at INTEGER,
      deleted_at INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE habits(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      description TEXT,
      project_id INTEGER,
      color_value INTEGER NOT NULL,
      frequency TEXT NOT NULL,
      target_count INTEGER NOT NULL DEFAULT 1,
      unit TEXT,
      direction TEXT NOT NULL DEFAULT 'positive',
      negative_target INTEGER,
      reminder_times TEXT NOT NULL DEFAULT '[]',
      start_date TEXT NOT NULL,
      archived INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE habit_logs(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      habit_id INTEGER NOT NULL,
      log_date TEXT NOT NULL,
      value REAL NOT NULL DEFAULT 1,
      note TEXT,
      deleted_at INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY(habit_id) REFERENCES habits(id) ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE TABLE task_completions(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      task_id INTEGER NOT NULL,
      task_title TEXT NOT NULL,
      project_id INTEGER,
      completed_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE reminders(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      task_id INTEGER NOT NULL,
      offset_min INTEGER NOT NULL,
      remind_at INTEGER NOT NULL,
      FOREIGN KEY(task_id) REFERENCES tasks(id) ON DELETE CASCADE
    )
  ''');
  await db.execute('''
    CREATE TABLE review_snapshots(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      snapshot_date TEXT NOT NULL,
      json TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE sync_records(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entity TEXT NOT NULL,
      operation TEXT NOT NULL,
      entity_id INTEGER NOT NULL,
      payload TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE app_settings(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      key TEXT NOT NULL UNIQUE,
      value TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )
  ''');
}
