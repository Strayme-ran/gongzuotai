import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto_service.dart';

/// 同步过程中的可读错误。
class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// PIN 不匹配（解密失败）时抛出，主机据此继续等待其他设备。
class SyncPinException extends SyncException {
  const SyncPinException([super.message = 'PIN 不正确，或对方拒绝连接']);
}

/// 待同步记录：表名 → 记录列表，全部以 uid 表示。
typedef SyncRecords = Map<String, List<Map<String, Object?>>>;

/// 清单：表名 → (key → updated_at)，只传时间戳，用于计算增量。
typedef SyncManifest = Map<String, Map<String, int>>;

const List<String> syncTables = ['projects', 'tasks', 'habits', 'habit_logs'];

/// 帧格式：1 字节是否加密 + 4 字节大端长度 + 载荷。
/// flag=0 明文（仅握手），flag=1 AES-256-GCM 密文。
class SyncFrameChannel {
  SyncFrameChannel(this._socket);

  final Socket _socket;
  final List<int> _pending = <int>[];
  StreamIterator<Uint8List>? _iterator;

  static const int _maxFrame = 32 * 1024 * 1024;

  StreamIterator<Uint8List> get _stream =>
      _iterator ??= StreamIterator<Uint8List>(_socket);

  Future<Uint8List> _take(int count) async {
    final iterator = _stream;
    while (_pending.length < count) {
      bool hasNext;
      try {
        hasNext = await iterator.moveNext().timeout(
          const Duration(seconds: 20),
        );
      } on TimeoutException {
        throw const SyncException('连接超时，请重试');
      } on SocketException {
        throw const SyncException('连接已断开');
      }
      if (!hasNext) throw const SyncException('对方已断开连接');
      _pending.addAll(iterator.current);
    }
    final out = Uint8List.fromList(_pending.sublist(0, count));
    _pending.removeRange(0, count);
    return out;
  }

  Future<({int flag, Uint8List payload})> readFrame() async {
    final header = await _take(5);
    final flag = header[0];
    final length =
        (header[1] << 24) | (header[2] << 16) | (header[3] << 8) | header[4];
    if (length <= 0 || length > _maxFrame) {
      throw const SyncException('收到异常数据，已中断');
    }
    return (flag: flag, payload: await _take(length));
  }

  void sendPlain(Map<String, Object?> message) {
    _send(0, Uint8List.fromList(utf8.encode(jsonEncode(message))));
  }

  void sendSealed(SyncCipher cipher, Map<String, Object?> message) {
    _send(1, cipher.seal(message));
  }

  void _send(int flag, Uint8List payload) {
    final header = Uint8List(5);
    header[0] = flag;
    header[1] = (payload.length >> 24) & 0xFF;
    header[2] = (payload.length >> 16) & 0xFF;
    header[3] = (payload.length >> 8) & 0xFF;
    header[4] = payload.length & 0xFF;
    _socket.add(header);
    _socket.add(payload);
  }
}

/// 会话密钥封装：每条消息使用独立随机 nonce。
class SyncCipher {
  SyncCipher(this.key);

  final Uint8List key;

  static const int nonceLength = 12;

  Uint8List seal(Map<String, Object?> message) {
    final plain = Uint8List.fromList(utf8.encode(jsonEncode(message)));
    final nonce = CryptoService.randomBytes(nonceLength);
    final sealed = CryptoService.encryptGcm(key, nonce, plain);
    return Uint8List.fromList([...nonce, ...sealed]);
  }

  Map<String, Object?> open(Uint8List data) {
    if (data.length <= nonceLength + 16) throw const SyncPinException();
    try {
      final plain = CryptoService.decryptGcm(
        key,
        data.sublist(0, nonceLength),
        data.sublist(nonceLength),
      );
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (_) {
      // 落到下面统一抛 PIN 错误。
    }
    throw const SyncPinException();
  }
}

Map<String, Object?> decodeJsonMap(Uint8List payload) {
  try {
    final decoded = jsonDecode(utf8.decode(payload));
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } catch (_) {
    // 交由调用方按协议错误处理。
  }
  throw const SyncException('数据格式无法解析');
}

Map<String, Object?> decodeJsonMapOrEmpty(Object? raw) {
  if (raw is Map) return Map<String, Object?>.from(raw);
  return const {};
}

String? _recordKey(String table, Map<String, Object?> record) {
  if (table == 'habit_logs') {
    final habitUid = record['habit_uid'];
    final logDate = record['log_date'];
    if (habitUid is! String || habitUid.isEmpty) return null;
    if (logDate is! String || logDate.isEmpty) return null;
    return '$habitUid|$logDate';
  }
  final uid = record['uid'];
  if (uid is! String || uid.isEmpty) return null;
  return uid;
}

int _updatedAt(Map<String, Object?> record) {
  final value = record['updated_at'];
  return value is num ? value.toInt() : 0;
}

SyncManifest buildManifest(SyncRecords records) {
  final manifest = <String, Map<String, int>>{};
  for (final table in syncTables) {
    final entries = <String, int>{};
    for (final record in records[table] ?? const []) {
      final key = _recordKey(table, record);
      if (key == null) continue;
      entries[key] = _updatedAt(record);
    }
    manifest[table] = entries;
  }
  return manifest;
}

SyncManifest decodeManifest(Object? raw) {
  final manifest = <String, Map<String, int>>{};
  for (final table in syncTables) {
    final entries = <String, int>{};
    final source = raw is Map ? raw[table] : null;
    if (source is Map) {
      source.forEach((key, value) {
        if (key is String && value is num) entries[key] = value.toInt();
      });
    }
    manifest[table] = entries;
  }
  return manifest;
}

SyncRecords decodeRecords(Object? raw) {
  final records = <String, List<Map<String, Object?>>>{};
  for (final table in syncTables) {
    final list = <Map<String, Object?>>[];
    final source = raw is Map ? raw[table] : null;
    if (source is List) {
      for (final item in source) {
        if (item is Map) list.add(Map<String, Object?>.from(item));
      }
    }
    records[table] = list;
  }
  return records;
}

int countRecords(SyncRecords records) {
  var total = 0;
  for (final table in syncTables) {
    total += (records[table] ?? const []).length;
  }
  return total;
}

/// 只发送对方没有、或本机更新的记录。
SyncRecords diffRecords(SyncRecords local, SyncManifest remote) {
  final result = <String, List<Map<String, Object?>>>{};
  for (final table in syncTables) {
    final remoteEntries = remote[table] ?? const <String, int>{};
    final outgoing = <Map<String, Object?>>[];
    for (final record in local[table] ?? const []) {
      final key = _recordKey(table, record);
      if (key == null) continue;
      final remoteUpdated = remoteEntries[key];
      if (remoteUpdated == null || _updatedAt(record) > remoteUpdated) {
        outgoing.add(record);
      }
    }
    result[table] = outgoing;
  }
  return result;
}
