import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'widgets/common.dart';
import 'widgets/pin_pad.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _value = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  Future<void> _tryBiometric() async {
    final state = context.read<AppState>();
    if (!state.settings.biometricEnabled) return;
    await state.unlockWithBiometric();
  }

  void _onChanged(String next) {
    if (_busy) return;
    setState(() {
      _value = next;
      _error = null;
    });
    if (next.length == 6) _submit();
  }

  Future<void> _submit() async {
    final pin = _value;
    setState(() => _busy = true);
    final ok = await context.read<AppState>().verifyPin(pin);
    if (!mounted) return;
    if (ok) {
      context.read<AppState>().unlock();
    } else {
      setState(() {
        _value = '';
        _busy = false;
        _error = '密码错误，请重试';
      });
    }
  }

  Future<void> _forgot() async {
    final confirmed = await showConfirmDialog(
      context,
      title: '忘记密码',
      message: '密码无法找回。继续操作会清空本机全部任务与项目数据，且无法恢复。建议先回忆密码或使用指纹/面容解锁。',
      confirmText: '清空并重置',
      danger: true,
    );
    if (!confirmed || !mounted) return;
    await context.read<AppState>().clearAllData();
    if (mounted) showToast(context, '已清空本地数据');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: context.accentColor,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 30,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  '目标工作台',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  '输入密码以查看你的任务',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: context.textSecondary,
                  ),
                ),
                const SizedBox(height: 30),
                PinPad(
                  value: _value,
                  error: _error,
                  enabled: !_busy,
                  onChanged: _onChanged,
                  bottomAction: state.settings.biometricEnabled
                      ? TextButton.icon(
                          onPressed: _busy ? null : _tryBiometric,
                          icon: const Icon(Icons.fingerprint_rounded, size: 20),
                          label: const Text('使用指纹 / 面容解锁'),
                        )
                      : null,
                ),
                const SizedBox(height: 18),
                TextButton(
                  onPressed: _forgot,
                  style: TextButton.styleFrom(
                    foregroundColor: context.textSecondary,
                  ),
                  child: const Text('忘记密码？'),
                ),
                const SizedBox(height: 12),
                Text(
                  '数据仅保存在本机 · 局域网直连',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.textSecondary,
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
