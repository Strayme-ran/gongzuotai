import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../data/app_database.dart';
import '../crypto_service.dart';
import '../native_bridge.dart';
import 'sync_protocol.dart';

/// 一次同步的结果（以本机视角）。
class SyncSessionResult {
  const SyncSessionResult({
    required this.peerName,
    required this.applied,
    required this.received,
    required this.sent,
  });

  final String peerName;

  /// 本机实际写入的记录数。
  final SyncApplyResult applied;

  /// 从对方收到的记录数。
  final int received;

  /// 发给对方的记录数。
  final int sent;
}

/// 局域网中发现到的主机。
class DiscoveredHost {
  const DiscoveredHost({
    required this.name,
    required this.address,
    required this.port,
  });

  final String name;
  final String address;
  final int port;
}

/// 主机侧会话：显示 PIN 与地址，等待一台设备接入并完成一次同步。
class SyncHostSession {
  SyncHostSession._({
    required this.service,
    required this.server,
    required this.pin,
    required this.salt,
    required this.deviceName,
    required this.addresses,
  });

  final SyncService service;
  final ServerSocket server;
  final String pin;
  final Uint8List salt;
  final String deviceName;
  final List<String> addresses;

  final Completer<SyncSessionResult> _done = Completer<SyncSessionResult>();
  final StreamController<String> _messages =
      StreamController<String>.broadcast();

  StreamIterator<Socket>? _clients;
  bool _stopped = false;

  int get port => server.port;

  Future<SyncSessionResult> get result => _done.future;

  /// 状态提示（等待中 / PIN 错误 / 连接中断），供界面展示。
  Stream<String> get messages => _messages.stream;

  void start() {
    _emit('已开启等待，请让另一台设备连接');
    unawaited(_acceptLoop());
  }

  void _closeServer() {
    unawaited(server.close());
    unawaited(_clients?.cancel() ?? Future<void>.value());
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _closeServer();
    _messages.close();
    if (!_done.isCompleted) {
      _done.completeError(const SyncException('已取消等待'));
    }
  }

  void _emit(String message) {
    if (!_messages.isClosed) _messages.add(message);
  }

  Future<void> _acceptLoop() async {
    final clients = _clients ??= StreamIterator<Socket>(server);
    while (!_stopped) {
      Socket socket;
      try {
        final hasNext = await clients.moveNext();
        if (!hasNext) return;
        socket = clients.current;
      } catch (_) {
        return;
      }
      try {
        final result = await service._serve(
          socket,
          pin: pin,
          salt: salt,
          deviceName: deviceName,
        );
        if (!_done.isCompleted) _done.complete(result);
        // 一次成功后关闭监听，避免占用端口；再次同步时重新开启。
        _closeServer();
        return;
      } on SyncPinException {
        _emit('有一台设备的 PIN 不正确，已拒绝，继续等待…');
      } on SyncException catch (error) {
        _emit('${error.message}，继续等待…');
      } catch (_) {
        _emit('连接异常，继续等待…');
      } finally {
        socket.destroy();
      }
    }
  }
}

/// 局域网直连同步：同一 Wi-Fi / 热点内点对点传输，不经过任何服务器。
class SyncService {
  SyncService(this.db, {this.deviceName = 'Android 设备'});

  final AppDatabase db;
  final String deviceName;

  static const int defaultPort = 45679;
  static const int discoveryPort = 45678;

  static final Random _random = Random.secure();

  static String newPin() {
    final buffer = StringBuffer();
    for (var i = 0; i < 6; i++) {
      buffer.write(_random.nextInt(10));
    }
    return buffer.toString();
  }

  /// 本机所有可用于连接的 IPv4 地址（同一局域网内对方可访问的地址）。
  static Future<List<String>> localAddresses() async {
    final result = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (address.isLoopback) continue;
          if (address.address.startsWith('169.254.')) continue;
          result.add(address.address);
        }
      }
    } catch (_) {
      // 取不到地址时由用户手动输入对方 IP。
    }
    return result;
  }

  /// 作为主机等待另一台设备接入。
  Future<SyncHostSession> startHost({int port = defaultPort}) async {
    final salt = CryptoService.randomBytes(16);
    final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    final session = SyncHostSession._(
      service: this,
      server: server,
      pin: newPin(),
      salt: salt,
      deviceName: deviceName,
      addresses: await localAddresses(),
    );
    session.start();
    return session;
  }

  /// 作为客户端连接主机并完成一次双向同步。
  Future<SyncSessionResult> join({
    required String address,
    required int port,
    required String pin,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    Socket socket;
    try {
      socket = await Socket.connect(address, port, timeout: timeout);
    } on SocketException {
      throw const SyncException('无法连接到主机，请确认两台设备在同一 Wi-Fi，并核对 IP 与端口');
    }
    try {
      final channel = SyncFrameChannel(socket);
      final helloFrame = await channel.readFrame();
      if (helloFrame.flag != 0) throw const SyncException('对方不是可识别的主机');
      final hello = decodeJsonMap(helloFrame.payload);
      final saltRaw = hello['salt'];
      if (saltRaw is! String) throw const SyncException('主机握手信息不完整');
      final key = await CryptoService.deriveKey(
        pin,
        Uint8List.fromList(base64Decode(saltRaw)),
      );
      final cipher = SyncCipher(key);

      final local = await db.exportSyncRecords();
      channel.sendSealed(cipher, {
        't': 'auth',
        'device': deviceName,
        'manifest': buildManifest(local),
      });

      // 只有主机明确回 reject 帧才算 PIN 错误；读帧失败/超时按连接中断处理，
      // 避免把息屏、走出 Wi-Fi 范围等断线情况误报成 PIN 不正确。
      final hostFrame = await channel.readFrame();
      if (hostFrame.flag == 0) {
        final reject = decodeJsonMap(hostFrame.payload);
        if (reject['t'] == 'reject') throw const SyncPinException();
      }
      if (hostFrame.flag != 1) throw const SyncException('主机返回了异常数据');
      final hostData = cipher.open(hostFrame.payload);
      final hostManifest = decodeManifest(hostData['manifest']);
      final incoming = decodeRecords(hostData['records']);
      final applied = await db.applySyncRecords(incoming);

      final toHost = diffRecords(local, hostManifest);
      channel.sendSealed(cipher, {
        't': 'data',
        'device': deviceName,
        'records': toHost,
      });
      try {
        await channel.readFrame(); // done（主机可能已收尾断开，忽略）
      } on SyncException {
        // 数据已双向落库，缺少收尾帧不影响结果。
      }

      return SyncSessionResult(
        peerName: (hello['device'] as String?) ?? '另一台设备',
        applied: applied,
        received: countRecords(incoming),
        sent: countRecords(toHost),
      );
    } on SyncPinException {
      rethrow;
    } on SyncException {
      rethrow;
    } on SocketException {
      throw const SyncException('连接中断，请重试');
    } finally {
      socket.destroy();
    }
  }

  /// 主机侧协议处理。PIN 错误时抛 [SyncPinException]。
  Future<SyncSessionResult> _serve(
    Socket socket, {
    required String pin,
    required Uint8List salt,
    required String deviceName,
  }) async {
    final channel = SyncFrameChannel(socket);
    channel.sendPlain({
      't': 'hello',
      'v': 1,
      'salt': base64Encode(salt),
      'device': deviceName,
    });

    final authFrame = await channel.readFrame();
    if (authFrame.flag != 1) throw const SyncException('协议不匹配');
    final key = await CryptoService.deriveKey(pin, salt);
    final cipher = SyncCipher(key);
    Map<String, Object?> auth;
    try {
      auth = cipher.open(authFrame.payload);
    } on SyncPinException {
      // 明确告知对方 PIN 不匹配，便于立即改输入而不是一直等待超时。
      channel.sendPlain({'t': 'reject', 'reason': 'pin'});
      try {
        await socket.flush();
      } catch (_) {
        // 忽略刷新失败。
      }
      rethrow;
    }
    final clientManifest = decodeManifest(auth['manifest']);
    final peerName = (auth['device'] as String?) ?? '另一台设备';

    final local = await db.exportSyncRecords();
    final toClient = diffRecords(local, clientManifest);
    channel.sendSealed(cipher, {
      't': 'data',
      'device': deviceName,
      'manifest': buildManifest(local),
      'records': toClient,
    });

    final dataFrame = await channel.readFrame();
    if (dataFrame.flag != 1) throw const SyncException('协议不匹配');
    final incoming = decodeRecords(cipher.open(dataFrame.payload)['records']);
    final applied = await db.applySyncRecords(incoming);
    channel.sendSealed(cipher, {'t': 'done'});
    try {
      await socket.flush();
    } catch (_) {
      // 忽略收尾刷新失败。
    }

    return SyncSessionResult(
      peerName: peerName,
      applied: applied,
      received: countRecords(incoming),
      sent: countRecords(toClient),
    );
  }
}

/// UDP 广播发现：主机应答，客户端扫描，避免手动抄 IP。
/// 若路由器屏蔽广播，仍可在界面手动输入 IP。
class SyncDiscovery {
  static const String _probe = 'GZTB_DISCOVER_V1';
  static const String _replyTag = 'GZTB_HOST_V1';

  RawDatagramSocket? _responder;

  /// 主机侧：在后台应答扫描请求。
  Future<void> startResponder({
    required int tcpPort,
    required String deviceName,
  }) async {
    if (_responder != null) return;
    // 国产 ROM 默认丢弃组播包：持锁后本机的应答广播才能被对端收到。
    await NativeBridge.instance.acquireWifiMulticastLock();
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        SyncService.discoveryPort,
      );
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final text = utf8.decode(datagram.data, allowMalformed: true);
        if (text != _probe) return;
        socket.send(
          utf8.encode(
            jsonEncode({'m': _replyTag, 'name': deviceName, 'port': tcpPort}),
          ),
          datagram.address,
          datagram.port,
        );
      });
      _responder = socket;
    } catch (_) {
      // 端口被占用或系统限制时，静默降级为手动输入 IP。
    }
  }

  Future<void> stopResponder() async {
    _responder?.close();
    _responder = null;
    await NativeBridge.instance.releaseWifiMulticastLock();
  }

  /// 客户端侧：广播扫描当前局域网内的主机。
  Future<List<DiscoveredHost>> scan({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final found = <String, DiscoveredHost>{};
    RawDatagramSocket? socket;
    await NativeBridge.instance.acquireWifiMulticastLock();
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket?.receive();
        if (datagram == null) return;
        final text = utf8.decode(datagram.data, allowMalformed: true);
        Object? decoded;
        try {
          decoded = jsonDecode(text);
        } catch (_) {
          return;
        }
        if (decoded is! Map) return;
        if (decoded['m'] != _replyTag) return;
        final port = decoded['port'];
        if (port is! num) return;
        final address = datagram.address.address;
        found[address] = DiscoveredHost(
          name: (decoded['name'] as String?) ?? '另一台设备',
          address: address,
          port: port.toInt(),
        );
      });
      // 同时向受限广播地址与子网定向广播地址发探测：
      // 不少家用路由器/ROM 对 255.255.255.255 处理不稳定，定向广播更可靠。
      final targets = await _broadcastTargets();
      for (final target in targets) {
        socket.send(
          utf8.encode(_probe),
          target,
          SyncService.discoveryPort,
        );
      }
      await Future<void>.delayed(timeout);
    } catch (_) {
      // 扫描失败时由界面引导手动输入。
    } finally {
      socket?.close();
      await NativeBridge.instance.releaseWifiMulticastLock();
    }
    return found.values.toList();
  }

  /// 收集本次扫描要发送的广播地址：
  /// 受限广播 255.255.255.255 + 各活跃 IPv4 接口的子网定向广播（网络号.255）。
  static Future<List<InternetAddress>> _broadcastTargets() async {
    final targets = <InternetAddress>{
      InternetAddress('255.255.255.255'),
    };
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final prefix = addr.prefixLength;
          if (prefix < 1 || prefix > 31) continue;
          // addr.address 是点分 IPv4 字符串（如 192.168.1.23），自行解析成整数。
          final parts = addr.address.split('.');
          if (parts.length != 4) continue;
          var ip = 0;
          var valid = true;
          for (final part in parts) {
            final v = int.tryParse(part);
            if (v == null || v < 0 || v > 255) {
              valid = false;
              break;
            }
            ip = (ip << 8) | v;
          }
          if (!valid) continue;
          final mask = (0xFFFFFFFF.toUnsigned(32) << (32 - prefix)) & 0xFFFFFFFF;
          final broadcast = (ip & mask) | (0xFFFFFFFF ^ mask);
          targets.add(
            InternetAddress(
              '${(broadcast >> 24) & 0xFF}.${(broadcast >> 16) & 0xFF}'
              '.${(broadcast >> 8) & 0xFF}.${broadcast & 0xFF}',
            ),
          );
        }
      }
    } catch (_) {
      // 拿不到接口信息时只发受限广播。
    }
    return targets.toList();
  }
}
