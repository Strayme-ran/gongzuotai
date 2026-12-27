import 'dart:convert';
import 'dart:typed_data';

import '../data/app_database.dart';
import 'crypto_service.dart';
import 'reminder_service.dart';

class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 加密备份格式：
/// magic(4) | version(1) | saltLen(1) | salt(16) | nonce(12) | AES-256-GCM 密文
class BackupService {
  BackupService(this.db, this.reminderService);

  final AppDatabase db;
  final ReminderService reminderService;

  static const List<int> _magic = [0x47, 0x5A, 0x54, 0x42]; // "GZTB"
  static const int _version = 1;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;

  Future<Uint8List> createEncrypted(String password) async {
    final data = await db.dumpAll();
    final payload = <String, Object?>{
      'format': 'gongzuotai-backup',
      'version': _version,
      'exported_at': DateTime.now().toIso8601String(),
      ...data,
    };
    final plain = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final salt = CryptoService.randomBytes(_saltLength);
    final nonce = CryptoService.randomBytes(_nonceLength);
    final key = await CryptoService.deriveKey(password, salt);
    final cipherText = CryptoService.encryptGcm(key, nonce, plain);

    final builder = BytesBuilder(copy: false)
      ..add(_magic)
      ..addByte(_version)
      ..addByte(salt.length)
      ..add(salt)
      ..add(nonce)
      ..add(cipherText);
    return builder.takeBytes();
  }

  Future<void> restore(Uint8List bytes, String password) async {
    if (bytes.length < 4 + 1 + 1 + _saltLength + _nonceLength + 16) {
      throw const BackupException('备份文件不完整或格式不正确');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) {
        throw const BackupException('这不是「目标工作台」的备份文件');
      }
    }
    final version = bytes[4];
    if (version != _version) {
      throw BackupException('不支持该备份版本（v$version）');
    }
    final saltLength = bytes[5];
    if (saltLength != _saltLength) {
      throw const BackupException('备份文件格式不正确');
    }
    final salt = bytes.sublist(6, 6 + saltLength);
    final nonce = bytes.sublist(6 + saltLength, 6 + saltLength + _nonceLength);
    final cipherText = bytes.sublist(6 + saltLength + _nonceLength);

    Uint8List plain;
    try {
      final key = await CryptoService.deriveKey(password, salt);
      plain = CryptoService.decryptGcm(key, nonce, cipherText);
    } catch (_) {
      throw const BackupException('密码错误，或备份文件已损坏');
    }

    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(utf8.decode(plain));
      payload = Map<String, dynamic>.from(decoded as Map);
    } catch (_) {
      throw const BackupException('备份内容无法解析');
    }
    if (payload['format'] != 'gongzuotai-backup') {
      throw const BackupException('备份内容格式不受支持');
    }
    if (payload['projects'] is! List || payload['tasks'] is! List) {
      throw const BackupException('备份内容缺少任务数据');
    }

    await db.replaceAll({
      'projects': payload['projects'],
      'tasks': payload['tasks'],
      'reminders': payload['reminders'] is List
          ? payload['reminders']
          : const [],
      'habits': payload['habits'] is List ? payload['habits'] : const [],
      'habit_logs': payload['habit_logs'] is List
          ? payload['habit_logs']
          : const [],
      'review_snapshots': payload['review_snapshots'] is List
          ? payload['review_snapshots']
          : const [],
      'task_completions': payload['task_completions'] is List
          ? payload['task_completions']
          : const [],
    });
    await reminderService.resyncAll();
  }
}
