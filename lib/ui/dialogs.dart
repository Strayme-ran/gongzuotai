import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/motion.dart';
import '../data/models/project.dart';
import '../state/app_state.dart';
import 'widgets/pin_pad.dart';

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String cancelText = '取消',
  String confirmText = '确定',
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      content: Text(
        message,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.55,
          color: ctx.textSecondary,
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(cancelText),
        ),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmText),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// 新建 / 编辑项目，编辑时可删除。
Future<Project?> showProjectEditor(BuildContext context, {Project? project}) {
  return showDialog<Project>(
    context: context,
    builder: (_) => _ProjectDialog(project: project),
  );
}

class _ProjectDialog extends StatefulWidget {
  const _ProjectDialog({this.project});

  final Project? project;

  @override
  State<_ProjectDialog> createState() => _ProjectDialogState();
}

class _ProjectDialogState extends State<_ProjectDialog> {
  late final TextEditingController _name;
  late int _color;
  bool _busy = false;
  String? _error;

  bool get _editing => widget.project != null;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.project?.name ?? '');
    _color = widget.project?.colorValue ?? AppColors.projectPalette.first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入项目名称');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    final state = context.read<AppState>();
    Project result;
    if (_editing) {
      result = widget.project!.copyWith(name: name, colorValue: _color);
      await state.updateProject(result);
    } else {
      result = await state.createProject(name, _color);
    }
    if (!mounted) return;
    Navigator.pop(context, result);
  }

  Future<void> _delete() async {
    final confirmed = await showConfirmDialog(
      context,
      title: '删除项目',
      message: '项目内的任务不会被删除，会移动到「未归类」。',
      confirmText: '删除',
      danger: true,
    );
    if (!confirmed || !mounted) return;
    await context.read<AppState>().deleteProject(widget.project!.id);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _editing ? '编辑项目' : '新建项目',
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: !_editing,
              maxLength: 24,
              style: const TextStyle(fontSize: 14.5),
              decoration: const InputDecoration(
                hintText: '例如：产品迭代 / 个人成长',
                counterText: '',
              ),
              onSubmitted: (_) => _save(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.danger,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Text(
              '标识颜色',
              style: TextStyle(fontSize: 12, color: context.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final value in AppColors.projectPalette)
                  GestureDetector(
                    onTap: () => setState(() => _color = value),
                    child: AnimatedContainer(
                      duration: Motion.fade,
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Color(value),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _color == value
                              ? context.textPrimary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: _color == value
                          ? const Icon(
                              Icons.check_rounded,
                              size: 15,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      actions: [
        if (_editing)
          TextButton(
            onPressed: _busy ? null : _delete,
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_editing ? '保存' : '创建'),
        ),
      ],
    );
  }
}

/// 备份密码输入。导出时需要二次确认，导入时只需要输入一次。
Future<String?> showBackupPasswordDialog(
  BuildContext context, {
  required String title,
  required String actionLabel,
  bool requireConfirm = false,
  String? hint,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(
      title: title,
      actionLabel: actionLabel,
      requireConfirm: requireConfirm,
      hint: hint,
    ),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.title,
    required this.actionLabel,
    required this.requireConfirm,
    this.hint,
  });

  final String title;
  final String actionLabel;
  final bool requireConfirm;
  final String? hint;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _password.text;
    if (value.length < 6) {
      setState(() => _error = '密码至少 6 位');
      return;
    }
    if (widget.requireConfirm && value != _confirm.text) {
      setState(() => _error = '两次输入的密码不一致');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.hint != null) ...[
              Text(
                widget.hint!,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: context.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: _password,
              obscureText: _obscure,
              autofocus: true,
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                hintText: '备份密码（至少 6 位）',
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 19,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              onSubmitted: (_) {
                if (!widget.requireConfirm) _submit();
              },
            ),
            if (widget.requireConfirm) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _confirm,
                obscureText: _obscure,
                style: const TextStyle(fontSize: 15),
                decoration: const InputDecoration(hintText: '再次输入密码'),
                onSubmitted: (_) => _submit(),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: AppColors.danger),
              ),
            ],
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.actionLabel)),
      ],
    );
  }
}

/// 设置应用锁密码：输入两次，返回最终密码。
Future<String?> showPinSetupDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _PinSetupDialog(),
  );
}

class _PinSetupDialog extends StatefulWidget {
  const _PinSetupDialog();

  @override
  State<_PinSetupDialog> createState() => _PinSetupDialogState();
}

/// PIN 输入弹窗外壳：标题 + 可选副标题 + 密码键盘 + 取消按钮。
/// 设置密码与验证密码共用，差异部分由参数传入。
class _PinDialogFrame extends StatelessWidget {
  const _PinDialogFrame({
    required this.title,
    required this.value,
    required this.onChanged,
    required this.onCancel,
    this.subtitle,
    this.error,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final String value;
  final String? error;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(20, 22, 20, 10),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                style: TextStyle(fontSize: 12.5, color: context.textSecondary),
              ),
            ],
            const SizedBox(height: 22),
            PinPad(
              value: value,
              error: error,
              enabled: enabled,
              onChanged: onChanged,
              bottomAction: TextButton(
                onPressed: onCancel,
                child: const Text('取消'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PinSetupDialogState extends State<_PinSetupDialog> {
  String _value = '';
  String? _first;
  String? _error;

  void _onChanged(String next) {
    setState(() {
      _value = next;
      _error = null;
    });
    if (next.length == 6) _complete();
  }

  void _complete() {
    if (_first == null) {
      setState(() {
        _first = _value;
        _value = '';
      });
      return;
    }
    if (_first == _value) {
      Navigator.pop(context, _value);
    } else {
      setState(() {
        _first = null;
        _value = '';
        _error = '两次输入不一致，请重新设置';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _first != null;
    return _PinDialogFrame(
      title: confirming ? '再次输入密码' : '设置应用锁密码',
      subtitle: confirming ? '确认两次输入一致' : '6 位数字，仅保存在本机',
      value: _value,
      error: _error,
      onChanged: _onChanged,
      onCancel: () => Navigator.pop(context),
    );
  }
}

/// 验证当前应用锁密码。
Future<bool> showPinVerifyDialog(
  BuildContext context, {
  String title = '验证密码',
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PinVerifyDialog(title: title),
  );
  return result ?? false;
}

class _PinVerifyDialog extends StatefulWidget {
  const _PinVerifyDialog({required this.title});

  final String title;

  @override
  State<_PinVerifyDialog> createState() => _PinVerifyDialogState();
}

class _PinVerifyDialogState extends State<_PinVerifyDialog> {
  String _value = '';
  String? _error;
  bool _busy = false;

  void _onChanged(String next) {
    setState(() {
      _value = next;
      _error = null;
    });
    if (_busy || next.length < 6) return;
    setState(() => _busy = true);
    _verify();
  }

  Future<void> _verify() async {
    final ok = await context.read<AppState>().verifyPin(_value);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _value = '';
        _busy = false;
        _error = '密码错误，请重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PinDialogFrame(
      title: widget.title,
      value: _value,
      error: _error,
      enabled: !_busy,
      onChanged: _onChanged,
      onCancel: () => Navigator.pop(context, false),
    );
  }
}

/// 首次设置提醒时，说明用途后再向系统申请通知权限。
Future<void> maybeRequestNotificationPermission(BuildContext context) async {
  final state = context.read<AppState>();
  final granted = await state.notificationPermission();
  if (granted || !context.mounted) return;
  final proceed = await showConfirmDialog(
    context,
    title: '开启任务提醒',
    message: '通知权限仅用于在任务截止前提醒你。提醒由本机 WorkManager 生成，不联网、不上传任何数据。',
    confirmText: '开启通知',
  );
  if (!proceed) return;
  await state.requestNotificationPermission();
}
