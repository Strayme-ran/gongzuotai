import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/habit.dart';
import 'package:gongzuotai/data/models/habit_log.dart';
import 'package:gongzuotai/data/models/project.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/services/sync/sync_protocol.dart';
import 'package:gongzuotai/services/sync/sync_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('gongzuotai_sync');
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败。
    }
  });

  Future<AppDatabase> openDb(String name) async {
    final db = await AppDatabase.open(
      path: '${tempDir.path}/$name.db',
      factory: databaseFactoryFfi,
    );
    addTearDown(db.close);
    return db;
  }

  /// 一台作为主机，另一台连 127.0.0.1，完成一次双向同步。
  Future<SyncSessionResult> syncPair(
    AppDatabase host,
    AppDatabase client,
  ) async {
    final hostSync = SyncService(host, deviceName: '主机');
    final clientSync = SyncService(client, deviceName: '平板');
    final session = await hostSync.startHost(port: 0);
    try {
      final results = await Future.wait<SyncSessionResult>([
        session.result,
        clientSync.join(
          address: '127.0.0.1',
          port: session.port,
          pin: session.pin,
        ),
      ]);
      return results.last;
    } finally {
      session.stop();
    }
  }

  final now = DateTime(2026, 10, 25, 9);

  Future<({int projectId, int taskId, int habitId})> seed(
    AppDatabase db,
  ) async {
    final projectId = await db.insertProject(
      Project(
        id: 0,
        name: '产品迭代',
        colorValue: 0xFF3155D8,
        sortOrder: 0,
        createdAt: now,
      ),
    );
    final taskId = await db.insertTask(
      TaskItem(
        id: 0,
        title: '梳理需求',
        projectId: projectId,
        status: TaskStatus.doing,
        priority: TaskPriority.high,
        dueAt: now.add(const Duration(days: 3)),
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.insertReminder(
      taskId,
      30,
      now.add(const Duration(days: 3)).subtract(const Duration(minutes: 30)),
    );
    final habitId = await db.insertHabit(
      Habit(
        id: 0,
        title: '阅读 30 分钟',
        colorValue: 0xFF2E9468,
        startDate: '2026-10-01',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await db.upsertHabitLog(
      HabitLog(
        id: 0,
        habitId: habitId,
        logDate: '2026-10-25',
        value: 2,
        createdAt: now,
      ),
    );
    return (projectId: projectId, taskId: taskId, habitId: habitId);
  }

  test('首次同步把项目、任务、习惯与打卡复制到另一台设备', () async {
    final host = await openDb('host');
    final client = await openDb('client');
    await seed(host);

    final result = await syncPair(host, client);

    expect(result.peerName, '主机');
    expect(result.applied.projects, 1);
    expect(result.applied.tasks, 1);
    expect(result.applied.habits, 1);
    expect(result.applied.habitLogs, 1);
    expect(result.received, greaterThan(0));

    final projects = await client.loadProjects();
    expect(projects.single.name, '产品迭代');

    final tasks = await client.loadTasks();
    expect(tasks.single.title, '梳理需求');
    expect(tasks.single.projectId, projects.single.id);
    expect(tasks.single.reminderOffsets, contains(30));

    final habits = await client.loadHabits();
    expect(habits.single.title, '阅读 30 分钟');

    final logs = await client.loadHabitLogs();
    expect(logs.single.logDate, '2026-10-25');
    expect(logs.single.value, 2);
    expect(logs.single.habitId, habits.single.id);

    // 第二次同步应没有新变更（幂等）。
    final again = await syncPair(host, client);
    expect(again.received, 0);
    expect(again.sent, 0);
  });

  test('双向增量：双方新增都会同步，冲突以更新时间较新者为准', () async {
    final host = await openDb('host');
    final client = await openDb('client');
    await seed(host);
    await syncPair(host, client);

    // 主机新增任务。
    await host.insertTask(
      TaskItem(
        id: 0,
        title: '主机新增',
        createdAt: now,
        updatedAt: now.add(const Duration(minutes: 5)),
      ),
    );

    // 平板修改同一任务，时间更新更晚，应当胜出。
    final clientTask = (await client.loadTasks()).single;
    await client.updateTask(
      clientTask.copyWith(
        title: '平板修改后的标题',
        updatedAt: now.add(const Duration(minutes: 10)),
      ),
    );

    await syncPair(host, client);

    final hostTasks = await host.loadTasks();
    final clientTasks = await client.loadTasks();
    expect(hostTasks.map((task) => task.title), contains('主机新增'));
    expect(clientTasks.map((task) => task.title), contains('主机新增'));
    expect(hostTasks.map((task) => task.title), contains('平板修改后的标题'));
    expect(clientTasks.map((task) => task.title), contains('平板修改后的标题'));
    expect(clientTasks.any((task) => task.title == '梳理需求'), isFalse);
  });

  test('删除会以墓碑形式同步到另一台设备', () async {
    final host = await openDb('host');
    final client = await openDb('client');
    final ids = await seed(host);
    await syncPair(host, client);
    expect((await client.loadTasks()).single.title, '梳理需求');

    await host.deleteTask(ids.taskId);
    expect(await host.loadTasks(), isEmpty);

    await syncPair(host, client);
    expect(await client.loadTasks(), isEmpty);
    expect(await client.allReminders(), isEmpty);
  });

  test('PIN 不正确时主机拒绝，且不写入任何数据', () async {
    final host = await openDb('host');
    final client = await openDb('client');
    await seed(host);

    final session = await SyncService(
      host,
      deviceName: '主机',
    ).startHost(port: 0);
    final wrongPin = session.pin == '000000' ? '111111' : '000000';
    await expectLater(
      SyncService(client)
          .join(address: '127.0.0.1', port: session.port, pin: wrongPin),
      throwsA(isA<SyncPinException>()),
    );
    session.stop();
    await expectLater(session.result, throwsA(isA<SyncException>()));

    expect(await client.loadProjects(), isEmpty);
    expect(await client.loadTasks(), isEmpty);
  });
}
