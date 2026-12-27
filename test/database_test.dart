import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/project.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  Future<AppDatabase> openDb() =>
      AppDatabase.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);

  final now = DateTime(2026, 10, 25, 9);

  test('项目与任务 CRUD、排序、提醒聚合', () async {
    final db = await openDb();
    addTearDown(db.close);

    final projectId = await db.insertProject(
      Project(
        id: 0,
        name: '产品迭代',
        colorValue: 0xFF3155D8,
        sortOrder: 0,
        createdAt: now,
      ),
    );
    expect(projectId, greaterThan(0));

    final projects = await db.loadProjects();
    expect(projects.single.name, '产品迭代');
    expect(projects.single.colorValue, 0xFF3155D8);

    final taskId = await db.insertTask(
      TaskItem(
        id: 0,
        title: '梳理需求',
        projectId: projectId,
        status: TaskStatus.doing,
        priority: TaskPriority.high,
        dueAt: now.add(const Duration(days: 1)),
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.insertReminder(taskId, 30, now.add(const Duration(hours: 20)));
    await db.insertReminder(taskId, 60, now.add(const Duration(hours: 19)));

    final tasks = await db.loadTasks();
    expect(tasks.single.title, '梳理需求');
    expect(tasks.single.status, TaskStatus.doing);
    expect(tasks.single.priority, TaskPriority.high);
    expect(tasks.single.projectId, projectId);
    expect(tasks.single.reminderOffsets.toSet(), {30, 60});

    await db.updateTask(
      tasks.single.copyWith(status: TaskStatus.done, completedAt: now),
    );
    final updated = (await db.loadTasks()).single;
    expect(updated.status, TaskStatus.done);
    expect(updated.completedAt, isNotNull);

    await db.deleteProject(projectId);
    expect(await db.loadProjects(), isEmpty);
    expect((await db.loadTasks()).single.projectId, isNull);

    await db.deleteTask(taskId);
    expect(await db.loadTasks(), isEmpty);
    expect(await db.allReminders(), isEmpty);
  });

  test('应用设置与清空数据', () async {
    final db = await openDb();
    addTearDown(db.close);

    expect((await db.loadAppSettings()).seeded, isFalse);
    final settings = await db.loadAppSettings()
      ..seeded = true
      ..lockEnabled = true
      ..pinSalt = 'salt'
      ..pinHash = 'hash';
    await db.saveAppSettings(settings);

    final loaded = await db.loadAppSettings();
    expect(loaded.seeded, isTrue);
    expect(loaded.lockEnabled, isTrue);
    expect(loaded.pinHash, 'hash');

    await db.insertProject(
      Project(
        id: 0,
        name: '个人成长',
        colorValue: 0xFF2E9468,
        sortOrder: 0,
        createdAt: now,
      ),
    );

    await db.clearAllData();
    expect(await db.loadProjects(), isEmpty);
    expect(await db.loadTasks(), isEmpty);
    expect((await db.loadAppSettings()).seeded, isFalse);
  });
}
