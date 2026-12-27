import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/data/app_database.dart';
import 'package:gongzuotai/data/models/project.dart';
import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/services/backup_service.dart';
import 'package:gongzuotai/services/native_bridge.dart';
import 'package:gongzuotai/services/reminder_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  Future<AppDatabase> openDb() =>
      AppDatabase.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);

  test('加密备份导出后可恢复，密码错误与损坏文件被拒绝', () async {
    final source = await openDb();
    addTearDown(source.close);

    final now = DateTime.now();
    final projectId = await source.insertProject(
      Project(
        id: 0,
        name: '产品迭代',
        colorValue: 0xFF3155D8,
        sortOrder: 0,
        createdAt: now,
      ),
    );
    final taskId = await source.insertTask(
      TaskItem(
        id: 0,
        title: '导出备份',
        projectId: projectId,
        status: TaskStatus.todo,
        dueAt: now.add(const Duration(days: 2)),
        reminderOffsets: const [30],
        createdAt: now,
        updatedAt: now,
      ),
    );
    await source.insertReminder(
      taskId,
      30,
      now.add(const Duration(days: 2) - const Duration(minutes: 30)),
    );
    await source.saveAppSettings(
      (await source.loadAppSettings())..seeded = true,
    );

    final backup = BackupService(
      source,
      ReminderService(source, NativeBridge.instance),
    );
    final bytes = await backup.createEncrypted('secret-123');
    expect(bytes.sublist(0, 4), [0x47, 0x5A, 0x54, 0x42]); // GZTB

    final target = await openDb();
    addTearDown(target.close);
    final restore = BackupService(
      target,
      ReminderService(target, NativeBridge.instance),
    );
    await restore.restore(bytes, 'secret-123');

    final projects = await target.loadProjects();
    final tasks = await target.loadTasks();
    expect(projects.single.name, '产品迭代');
    expect(tasks.single.title, '导出备份');
    expect(tasks.single.projectId, projects.single.id);
    expect(tasks.single.reminderOffsets, [30]);

    expect(
      () => restore.restore(bytes, 'wrong-password'),
      throwsA(isA<BackupException>()),
    );

    final corrupted = Uint8List.fromList(bytes);
    corrupted[10] ^= 0xFF;
    expect(
      () => restore.restore(corrupted, 'secret-123'),
      throwsA(isA<BackupException>()),
    );
  });
}
