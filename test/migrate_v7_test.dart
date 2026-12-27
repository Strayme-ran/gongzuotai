import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 测试 v6 → v7 迁移：habits 表新增 sort_order 列（用户自定义排序优先级）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    // AppDatabase.open 用的是全局 databaseFactory，需要指向 ffi 版本。
    databaseFactory = databaseFactoryFfi;
  });

  late String dbPath;

  setUp(() async {
    final dir = await databaseFactoryFfi.getDatabasesPath();
    dbPath = '$dir/migrate_v7_test_${DateTime.now().millisecondsSinceEpoch}.db';
  });

  tearDown(() async {
    try {
      await databaseFactoryFfi.deleteDatabase(dbPath);
    } catch (_) {}
  });

  Future<Database> openV6() async {
    return databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, version) async => await _createV6Schema(db),
      ),
    );
  }

  Future<Database> openV7({int existingVersion = 6}) async {
    return databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 7,
        onCreate: (db, version) async {
          await _createV6Schema(db);
          await AppDatabase.migrateToV7(db);
        },
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 7) await AppDatabase.migrateToV7(db);
        },
      ),
    );
  }

  test('v6 → v7：老习惯加载正常，sort_order 默认值为 0', () async {
    final v6db = await openV6();
    await v6db.insert('habits', {
      'title': '每日阅读',
      'color': 0xFF3155D8,
      'frequency': 'daily',
      'target_count': 1,
      'direction': 'positive',
      'reminder_times': '[]',
      'start_date': '2026-10-01',
      'archived': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      // v6 计时字段
      'timer_direction': null,
      'timer_duration_sec': null,
      'timer_start_at': null,
      'total_duration_sec': 0,
    });
    await v6db.close();

    final db = await openV7();
    final rows = await db.query('habits');
    expect(rows.length, 1);
    final row = rows.single;

    // 老字段完好
    expect(row['title'], '每日阅读');
    expect(row['timer_direction'], isNull);

    // v7 新列有合理默认值
    expect(row['sort_order'], 0);

    await db.close();
  });

  test('v6 → v7：迁移幂等，重复执行不报错', () async {
    final v6db = await openV6();
    await v6db.close();

    final db = await openV7();
    // 手动再调用一次 migrateToV7（模拟用户已升级到 v7 又触发迁移）
    await AppDatabase.migrateToV7(db);

    final rows = await db.query('habits');
    expect(rows.length, 0); // 空库也能成功重复迁移

    await db.close();
  });

  test('v7 applyHabitOrder：批量重排后 sort_order 正确写入', () async {
    final v6db = await openV6();
    await v6db.insert('habits', {
      'title': 'A',
      'color': 0xFF3155D8,
      'frequency': 'daily',
      'target_count': 1,
      'direction': 'positive',
      'reminder_times': '[]',
      'start_date': '2026-10-01',
      'archived': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
    await v6db.insert('habits', {
      'title': 'B',
      'color': 0xFFE53935,
      'frequency': 'daily',
      'target_count': 1,
      'direction': 'positive',
      'reminder_times': '[]',
      'start_date': '2026-10-01',
      'archived': 0,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    });
    await v6db.close();

    final appDb = await AppDatabase.open(path: dbPath);

    // 手动 flip 顺序：B 放前面，A 放后面
    final habits = await appDb.loadHabits();
    expect(habits.length, 2);
    final ordered = [habits[1].copyWith(sortOrder: 0), habits[0].copyWith(sortOrder: 1)];
    await appDb.applyHabitOrder(ordered);

    final reloaded = await appDb.loadHabits();
    expect(reloaded.length, 2);
    // loadHabits 按 sort_order ASC 排序
    expect(reloaded[0].title, 'B');
    expect(reloaded[0].sortOrder, 0);
    expect(reloaded[1].title, 'A');
    expect(reloaded[1].sortOrder, 1);

    await appDb.close();
  });
}

/// ---- V6 schema（含 v6 计时字段 + habit_session_logs，不含 v7 sort_order） ----
Future<void> _createV6Schema(Database db) async {
  // 直接用 AppDatabase 的公开入口从 v1 一步步建到 v6
  // 但测试里用的是纯 sqlflite，不走 AppDatabase.open 的 onCreate 链路
  // 所以手动建 v6 schema（基于 V5 + v6 迁移）
  await db.execute('''
    CREATE TABLE habits(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      description TEXT,
      project_id INTEGER,
      color INTEGER NOT NULL,
      frequency TEXT NOT NULL DEFAULT 'daily',
      target_count INTEGER NOT NULL DEFAULT 1,
      unit TEXT,
      direction TEXT NOT NULL DEFAULT 'positive',
      negative_target INTEGER,
      reminder_times TEXT NOT NULL DEFAULT '[]',
      start_date TEXT NOT NULL,
      archived INTEGER NOT NULL DEFAULT 0,
      deleted_at INTEGER,
      uid TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      timer_direction TEXT,
      timer_duration_sec INTEGER,
      timer_start_at INTEGER,
      total_duration_sec INTEGER NOT NULL DEFAULT 0
    )
  ''');
}
