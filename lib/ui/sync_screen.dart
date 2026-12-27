import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../services/sync/sync_protocol.dart';
import '../services/sync/sync_service.dart';
import '../state/app_state.dart';
import 'widgets/common.dart';

/// 跨设备同步：同一 Wi-Fi 下手机与平板点对点直连，数据不经过任何服务器。
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  int _mode = 0; // 0 = 本机作为主机，1 = 连接主机

  // 主机侧
  SyncDiscovery? _discovery;
  SyncHostSession? _host;
  StreamSubscription<String>? _hostMessages;
  final List<String> _hostLog = [];
  bool _startingHost = false;
  bool _hostCancelled = false;
  SyncSessionResult? _hostResult;

  // 连接侧
  final _ipController = TextEditingController();
  final _portController = TextEditingController(
    text: '${SyncService.defaultPort}',
  );
  final _pinController = TextEditingController();
  bool _scanning = false;
  bool _joining = false;
  List<DiscoveredHost> _foundHosts = const [];
  DiscoveredHost? _picked;
  SyncSessionResult? _joinResult;

  @override
  void dispose() {
    _hostMessages?.cancel();
    _host?.stop();
    unawaited(_discovery?.stopResponder());
    _ipController.dispose();
    _portController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _startHost() async {
    final state = context.read<AppState>();
    Haptics.soft();
    setState(() {
      _startingHost = true;
      _hostCancelled = false;
      _hostResult = null;
      _hostLog.clear();
    });
    try {
      final session = await state.sync.startHost();
      final discovery = SyncDiscovery();
      unawaited(
        discovery.startResponder(
          tcpPort: session.port,
          deviceName: state.settings.deviceName ?? 'Android 设备',
        ),
      );
      if (!mounted) {
        session.stop();
        await discovery.stopResponder();
        return;
      }
      final subscription = session.messages.listen((message) {
        if (mounted) setState(() => _hostLog.insert(0, message));
      });
      setState(() {
        _host = session;
        _discovery = discovery;
        _hostMessages = subscription;
        _startingHost = false;
      });

      final result = await session.result;
      if (!mounted || _hostCancelled) return;
      await state.refreshAfterSync();
      await _discovery?.stopResponder();
      if (!mounted) return;
      setState(() => _hostResult = result);
    } catch (error) {
      if (!mounted || _hostCancelled) return;
      setState(() => _startingHost = false);
      showToast(
        context,
        error is SyncException ? error.message : '无法开启等待，请检查网络后重试',
      );
    }
  }

  Future<void> _stopHost() async {
    setState(() => _hostCancelled = true);
    _hostMessages?.cancel();
    _hostMessages = null;
    _host?.stop();
    await _discovery?.stopResponder();
    if (!mounted) return;
    setState(() {
      _host = null;
      _discovery = null;
      _hostLog.clear();
    });
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _foundHosts = const [];
    });
    final hosts = await SyncDiscovery().scan();
    if (!mounted) return;
    setState(() {
      _foundHosts = hosts;
      _scanning = false;
      if (hosts.length == 1) _picked = hosts.first;
    });
    if (hosts.isEmpty) {
      showToast(context, '没有发现设备，可手动输入主机 IP');
    }
  }

  Future<void> _join() async {
    final address = _picked?.address ?? _ipController.text.trim();
    // 端口是 1~65535 的 16 位无符号范围；越界或解析失败回落到默认端口，
    // 避免把 70000 这类非法值直接丢给 Socket 报错。
    final rawPort = _picked?.port ?? int.tryParse(_portController.text.trim());
    final port = rawPort == null
        ? SyncService.defaultPort
        : rawPort.clamp(1, 65535);
    final pin = _pinController.text.trim();
    if (address.isEmpty) {
      showToast(context, '请输入主机的 IP 地址');
      return;
    }
    if (pin.length != 6) {
      showToast(context, '请输入主机上显示的 6 位 PIN');
      return;
    }
    final state = context.read<AppState>();
    Haptics.soft();
    setState(() {
      _joining = true;
      _joinResult = null;
    });
    try {
      final result = await state.sync.join(
        address: address,
        port: port,
        pin: pin,
      );
      await state.refreshAfterSync();
      if (!mounted) return;
      setState(() => _joinResult = result);
    } catch (error) {
      if (!mounted) return;
      showToast(context, error is SyncException ? error.message : '同步失败，请重试');
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(title: const Text('跨设备同步')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                _SyncIntroCard(mode: _mode),
                const SizedBox(height: 16),
                _ModeSwitch(
                  mode: _mode,
                  onChanged: (value) {
                    if (_mode == value) return;
                    if (_mode == 0 && _host != null) _stopHost();
                    setState(() => _mode = value);
                  },
                ),
                const SizedBox(height: 16),
                if (_mode == 0) _buildHost(context) else _buildJoin(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHost(BuildContext context) {
    final host = _host;
    if (_hostResult != null) {
      return _ResultCard(
        title: '同步完成',
        result: _hostResult!,
        onAgain: () async {
          await _stopHost();
          if (mounted) unawaited(_startHost());
        },
      );
    }
    if (host == null) {
      return SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '在这台设备上开启等待，然后到另一台设备输入 PIN。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.6,
                color: context.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _startingHost ? null : _startHost,
              icon: _startingHost
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering_rounded, size: 19),
              label: Text(_startingHost ? '正在开启…' : '开启等待'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
            ),
          ],
        ),
      );
    }

    final deviceName =
        context.watch<AppState>().settings.deviceName ?? 'Android 设备';
    return Column(
      children: [
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PIN 码',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                host.pin.split('').join(' '),
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '在另一台设备上输入这 6 位数字，PIN 仅本次有效',
                style: TextStyle(fontSize: 11.5, color: context.textSecondary),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.subtleBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$deviceName · 端口 ${host.port}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (host.addresses.isEmpty)
                      Text(
                        '未取到本机 IP，请在另一台设备扫描或手动输入',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.textSecondary,
                        ),
                      )
                    else
                      for (final address in host.addresses)
                        Text(
                          '$address:${host.port}',
                          style: TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                            color: context.textSecondary,
                          ),
                        ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '等待另一台设备连接…',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              if (_hostLog.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final message in _hostLog)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '· $message',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.textSecondary,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _stopHost,
          child: Text(
            '取消等待',
            style: TextStyle(fontSize: 12.5, color: context.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildJoin(BuildContext context) {
    if (_joinResult != null) {
      return _ResultCard(
        title: '同步完成',
        result: _joinResult!,
        onAgain: () => setState(() => _joinResult = null),
      );
    }
    final canJoin = !_joining;
    return Column(
      children: [
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '自动发现',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _scanning ? null : _scan,
                    child: Text(_scanning ? '扫描中…' : '扫描局域网'),
                  ),
                ],
              ),
              if (_foundHosts.isEmpty)
                Text(
                  _scanning ? '正在广播查找同一 Wi-Fi 下的设备…' : '没找到时可手动填写下方 IP 与 PIN',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.textSecondary,
                  ),
                )
              else
                for (final host in _foundHosts)
                  _FoundHostTile(
                    host: host,
                    selected: _picked?.address == host.address,
                    onTap: () => setState(() {
                      _picked = host;
                      _ipController.text = host.address;
                      _portController.text = '${host.port}';
                    }),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '手动连接',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: _SyncField(
                      controller: _ipController,
                      label: '主机 IP',
                      hint: '192.168.1.5',
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() => _picked = null),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: _SyncField(
                      controller: _portController,
                      label: '端口',
                      hint: '${SyncService.defaultPort}',
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5),
                      ],
                      onChanged: (_) => setState(() => _picked = null),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _SyncField(
                controller: _pinController,
                label: 'PIN 码',
                hint: '主机上显示的 6 位数字',
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: canJoin && _pinController.text.trim().length == 6
                    ? _join
                    : null,
                icon: _joining
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: 19),
                label: Text(_joining ? '正在同步…' : '连接并同步'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SyncIntroCard extends StatelessWidget {
  const _SyncIntroCard({required this.mode});

  final int mode;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: context.accentSurface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.devices_rounded,
                  size: 18,
                  color: context.accentColor,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '同一 Wi-Fi / 热点直连',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '手机与平板连接同一个网络，由一台设备开启等待，另一台输入 PIN 即可双向合并数据：'
            '项目、任务、习惯与打卡记录。内容用 PIN 派生的密钥加密（AES-256-GCM），'
            '不经过任何服务器，也不上传云端。',
            style: TextStyle(
              fontSize: 12,
              height: 1.65,
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            mode == 0
                ? '当前步骤：在本机开启等待，把 PIN 告诉另一台设备。'
                : '当前步骤：选择或输入主机地址，填入 PIN 后连接。',
            style: TextStyle(fontSize: 11.5, color: context.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final int mode;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ModeButton(
            icon: Icons.wifi_tethering_rounded,
            label: '本机作为主机',
            selected: mode == 0,
            onTap: () => onChanged(0),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ModeButton(
            icon: Icons.link_rounded,
            label: '连接另一台设备',
            selected: mode == 1,
            onTap: () => onChanged(1),
          ),
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? context.accentSurface : context.cardBg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? Colors.transparent : context.lineColor,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? context.accentColor : context.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? context.accentColor : context.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncField extends StatelessWidget {
  const _SyncField({
    required this.controller,
    required this.label,
    this.hint,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        labelStyle: TextStyle(fontSize: 12.5, color: context.textSecondary),
        hintStyle: TextStyle(fontSize: 12.5, color: context.textSecondary),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.lineColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: context.lineColor),
        ),
      ),
    );
  }
}

class _FoundHostTile extends StatelessWidget {
  const _FoundHostTile({
    required this.host,
    required this.selected,
    required this.onTap,
  });

  final DiscoveredHost host;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: selected ? context.accentSurface : context.subtleBg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.laptop_mac_rounded,
                  size: 17,
                  color: selected ? context.accentColor : context.textSecondary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        host.name,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: context.textPrimary,
                        ),
                      ),
                      Text(
                        '${host.address}:${host.port}',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.title,
    required this.result,
    required this.onAgain,
  });

  final String title;
  final SyncSessionResult result;
  final VoidCallback onAgain;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                size: 20,
                color: AppColors.success,
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '与「${result.peerName}」完成同步：应用 ${result.applied.total} 条变更，'
            '收到 ${result.received} 条，发出 ${result.sent} 条。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: context.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onAgain,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                  ),
                  child: const Text('再次同步'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                  ),
                  child: const Text('完成'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
