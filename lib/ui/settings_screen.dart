import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_theme.dart';
import '../core/haptics.dart';
import '../data/models/dashboard_layout.dart';
import '../services/backup_service.dart';
import '../state/app_state.dart';
import 'dialogs.dart';
import 'sync_screen.dart';
import 'widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _notificationGranted;
  bool? _batteryWhitelisted;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refreshNotification();
    _refreshBattery();
  }

  Future<void> _refreshNotification() async {
    final granted = await context.read<AppState>().notificationPermission();
    if (!mounted) return;
    setState(() => _notificationGranted = granted);
  }

  Future<void> _refreshBattery() async {
    final ok = await context.read<AppState>().batteryWhitelist();
    if (!mounted) return;
    setState(() => _batteryWhitelisted = ok);
  }

  Future<void> _toggleLock(bool enabled) async {
    final state = context.read<AppState>();
    if (enabled) {
      if (state.settings.lockEnabled) return;
      final pin = await showPinSetupDialog(context);
      if (pin == null || !mounted) return;
      await state.enableLock(pin);
      if (!mounted) return;
      showToast(context, '应用锁已开启');
    } else {
      final verified = await showPinVerifyDialog(context, title: '关闭应用锁');
      if (!verified || !mounted) return;
      await state.disableLock();
      if (!mounted) return;
      showToast(context, '应用锁已关闭');
    }
    if (mounted) setState(() {});
  }

  /// 早间摘要开关：开启时如果通知权限没给，顺手引导用户授权，
  /// 否则摘要排了也弹不出来。
  Future<void> _toggleDigest(bool enabled) async {
    Haptics.soft();
    final state = context.read<AppState>();
    await state.setMorningDigest(enabled);
    if (!mounted) return;
    if (enabled && _notificationGranted == false) {
      await _requestNotification();
      if (!mounted) return;
    }
    showToast(context, enabled ? '早间摘要已开启' : '已关闭早间摘要');
    setState(() {});
  }

  Future<void> _toggleEveningReview(bool enabled) async {
    Haptics.soft();
    final state = context.read<AppState>();
    await state.setEveningReview(enabled);
    if (!mounted) return;
    showToast(context, enabled ? '晚间回顾已开启' : '已关闭晚间回顾');
    setState(() {});
  }

  Future<void> _toggleDayPlanner(bool enabled) async {
    Haptics.soft();
    final state = context.read<AppState>();
    await state.setDayPlanner(enabled);
    if (!mounted) return;
    showToast(context, enabled ? '排期建议已开启' : '已关闭排期建议');
    setState(() {});
  }

  Future<void> _toggleBiometric(bool enabled) async {
    final state = context.read<AppState>();
    final ok = await state.setBiometricEnabled(enabled);
    if (!mounted) return;
    showToast(
      context,
      ok ? (enabled ? '已开启指纹 / 面容解锁' : '已关闭指纹 / 面容解锁') : '当前设备未录入指纹或面容',
    );
    setState(() {});
  }

  Future<void> _changePin() async {
    final verified = await showPinVerifyDialog(context, title: '验证当前密码');
    if (!verified || !mounted) return;
    final pin = await showPinSetupDialog(context);
    if (pin == null || !mounted) return;
    await context.read<AppState>().changePin(pin);
    if (mounted) showToast(context, '密码已更新');
  }

  Future<void> _exportBackup() async {
    final password = await showBackupPasswordDialog(
      context,
      title: '导出加密备份',
      actionLabel: '导出',
      requireConfirm: true,
      hint: '备份文件使用你设置的密码加密（AES-256-GCM），密码不会保存在任何地方。请务必牢记，忘记后无法恢复。',
    );
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final info = await context.read<AppState>().exportBackup(password);
      if (mounted) showToast(context, '备份已导出：$info');
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          error is BackupException ? error.message : '导出失败，请重试',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final proceed = await showConfirmDialog(
      context,
      title: '恢复备份',
      message: '恢复会用备份文件中的内容覆盖当前全部本地项目、任务与提醒，此操作无法撤销。',
      confirmText: '继续',
      danger: true,
    );
    if (!proceed || !mounted) return;

    final password = await showBackupPasswordDialog(
      context,
      title: '输入备份密码',
      actionLabel: '选择备份文件',
      hint: '请先输入导出备份时设置的密码，然后选择备份文件。',
    );
    if (password == null || !mounted) return;

    final state = context.read<AppState>();
    final bytes = await state.native.importFile();
    if (bytes == null || !mounted) return;

    final again = await showConfirmDialog(
      context,
      title: '再次确认恢复',
      message: '即将覆盖本机全部数据，并重新登记任务提醒。确定继续？',
      confirmText: '覆盖并恢复',
      danger: true,
    );
    if (!again || !mounted) return;

    setState(() => _busy = true);
    try {
      await state.restoreBackup(bytes, password);
      if (mounted) {
        showToast(context, '备份已恢复，提醒已重新登记');
        setState(() => _notificationGranted = null);
        _refreshNotification();
      }
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          error is BackupException ? error.message : '恢复失败，备份文件可能已损坏',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAllData() async {
    final first = await showConfirmDialog(
      context,
      title: '清空全部数据',
      message: '将删除本机所有项目、任务、提醒与应用锁设置。已导出到手机存储的备份文件不受影响。此操作无法撤销。',
      confirmText: '继续',
      danger: true,
    );
    if (!first || !mounted) return;
    final second = await showConfirmDialog(
      context,
      title: '再次确认',
      message: '确定要永久删除本机的全部数据吗？删除后无法找回。',
      confirmText: '永久删除',
      danger: true,
    );
    if (!second || !mounted) return;
    await context.read<AppState>().clearAllData();
    if (!mounted) return;
    showToast(context, '本机数据已全部清空');
    setState(() {});
  }

  Future<void> _requestNotification() async {
    final granted = await context
        .read<AppState>()
        .requestNotificationPermission();
    if (!mounted) return;
    setState(() => _notificationGranted = granted);
    showToast(context, granted ? '通知权限已开启' : '未获得通知权限，可在系统设置中手动开启');
  }

  Future<void> _openBatterySettings() async {
    final ok = await context.read<AppState>().openBatterySettings();
    if (!mounted) return;
    if (ok) {
      showToast(context, '请在系统设置中把「目标工作台」加入白名单');
      // 用户回来后再刷一次状态（不一定能拿到最新值，但至少不会卡着旧数据）
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted) _refreshBattery();
    } else {
      showToast(context, '无法打开系统设置页，请手动搜索「电池优化」');
    }
  }

  void _showPrivacy() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          '隐私说明',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Text(
              '目标工作台不接入任何云端服务，也不含统计 SDK 或广告。\n\n'
              '• 项目、任务、提醒与设置全部保存在本机 SQLite 数据库（应用私有目录）。\n'
              '• 备份文件只在你主动导出时写入你选择的位置，并使用你设置的密码加密。\n'
              '• 跨设备同步仅在同一 Wi-Fi / 热点内点对点直连：内容用本次 PIN 派生的密钥'
              '加密（AES-256-GCM），不会上传服务器，也不会离开当前局域网。\n'
              '• 卸载应用会随私有目录一并删除全部数据；你主动导出的备份文件不会被删除。\n'
              '• 应用锁密码只保存加盐哈希，指纹 / 面容验证由系统 BiometricPrompt 完成，应用无法读取生物特征。\n\n'
              '网络权限仅用于局域网同步，应用不会主动访问互联网；'
              '通知权限仅用于任务截止提醒，由本机 WorkManager 在本地生成。',
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: ctx.textSecondary,
              ),
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final settings = state.settings;
    final lockEnabled = settings.lockEnabled;

    return Scaffold(
      backgroundColor: context.appBg,
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                _SectionTitle(title: '安全与隐私', subtitle: '数据只留在你的设备上'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingTile(
                        icon: Icons.lock_outline_rounded,
                        title: '应用锁',
                        subtitle: lockEnabled
                            ? '已开启，冷启动或离开 30 秒后需要解锁'
                            : '使用 6 位密码保护任务',
                        trailing: Switch(
                          value: lockEnabled,
                          onChanged: _busy ? null : _toggleLock,
                        ),
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.fingerprint_rounded,
                        title: '指纹 / 面容解锁',
                        subtitle: lockEnabled
                            ? (state.biometricAvailable
                                  ? '优先使用系统生物识别验证'
                                  : '当前设备未录入指纹或面容')
                            : '开启应用锁后可用',
                        trailing: Switch(
                          value: settings.biometricEnabled && lockEnabled,
                          onChanged: lockEnabled ? _toggleBiometric : null,
                        ),
                      ),
                      if (lockEnabled) ...[
                        const _TileDivider(),
                        _SettingTile(
                          icon: Icons.password_rounded,
                          title: '修改应用锁密码',
                          subtitle: '需要先验证当前密码',
                          onTap: _changePin,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '提醒', subtitle: '由本机 WorkManager 定时，不联网'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingTile(
                        icon: Icons.notifications_none_rounded,
                        title: '通知权限',
                        subtitle: _notificationGranted == null
                            ? '正在检查…'
                            : (_notificationGranted!
                                  ? '已允许，任务提醒可正常弹出'
                                  : '未允许，任务提醒不会显示'),
                        trailing: _notificationGranted == false
                            ? TextButton(
                                onPressed: _requestNotification,
                                child: const Text('开启'),
                              )
                            : TagPill(
                                text: _notificationGranted == null
                                    ? '检查中'
                                    : (_notificationGranted! ? '已开启' : '未开启'),
                                color: _notificationGranted == true
                                    ? AppColors.success
                                    : AppColors.warning,
                                dense: true,
                              ),
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.battery_saver_outlined,
                        title: '电池优化白名单',
                        subtitle: _batteryWhitelisted == null
                            ? '正在检查…'
                            : (_batteryWhitelisted!
                                  ? '已加入，后台提醒与小组件可正常工作'
                                  : '未加入，国产 ROM 可能阻止后台运行'),
                        trailing: _batteryWhitelisted == false
                            ? TextButton(
                                onPressed: _openBatterySettings,
                                child: const Text('去设置'),
                              )
                            : TagPill(
                                text: _batteryWhitelisted == null
                                    ? '检查中'
                                    : (_batteryWhitelisted! ? '已加入' : '未加入'),
                                color: _batteryWhitelisted == true
                                    ? AppColors.success
                                    : AppColors.danger,
                                dense: true,
                              ),
                        danger: _batteryWhitelisted == false,
                        onTap: _batteryWhitelisted == false ? _openBatterySettings : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '功能开关', subtitle: '可一键关闭的智能辅助'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingTile(
                        icon: Icons.wb_sunny_outlined,
                        title: '早间今日摘要',
                        subtitle: !settings.morningDigest
                            ? '已关闭，不会推送每日摘要'
                            : (_notificationGranted == false
                                  ? '每天 08:00 推送，需先开启通知权限'
                                  : '每天 08:00 推送今日任务与待打卡习惯'),
                        trailing: Switch(
                          value: settings.morningDigest,
                          onChanged: _busy ? null : _toggleDigest,
                        ),
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.bedtime_outlined,
                        title: '晚间回顾提醒',
                        subtitle: !settings.eveningReview
                            ? '已关闭，不会推送复盘提醒'
                            : '每天 23:00 提醒复盘今日完成与未完成',
                        trailing: Switch(
                          value: settings.eveningReview,
                          onChanged: _busy ? null : _toggleEveningReview,
                        ),
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.tips_and_updates_outlined,
                        title: '今日排期建议',
                        subtitle: !settings.dayPlanner
                            ? '已关闭，今日视图不展示建议卡'
                            : '今日视图顶部展示 3 件优先建议的事',
                        trailing: Switch(
                          value: settings.dayPlanner,
                          onChanged: _busy ? null : _toggleDayPlanner,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '工作台排版', subtitle: '首页模块长按拖动排序 · 按需显隐'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final section in DashboardLayout.all) ...[
                        if (section != DashboardLayout.all.first)
                          const _TileDivider(),
                        _SettingTile(
                          icon: section.icon,
                          title: section.title,
                          subtitle: switch (section.id) {
                            'overview' => '今日完成率、到期数与逾期提醒',
                            'planner' => '按紧迫度给出最该先做的 3 件事',
                            'today_tasks' => '今日到期任务，可直接勾选完成',
                            'habits' => '今日待打卡习惯，点一下完成打卡',
                            'kanban' => '待开始 / 进行中 / 已完成速览',
                            'projects' => '各项目推进进度条',
                            'status' => '任务状态分布统计',
                            'review' => '本周任务 / 习惯完成情况',
                            _ => '首页模块',
                          },
                          trailing: Switch(
                            value: state.isDashboardSectionVisible(section.id),
                            onChanged: _busy
                                ? null
                                : (v) => state.setDashboardSectionVisible(
                                      section.id,
                                      v,
                                    ),
                          ),
                        ),
                      ],
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.restart_alt_rounded,
                        title: '恢复默认排版',
                        subtitle: '所有模块按默认顺序重新显示',
                        onTap: _busy
                            ? null
                            : () async {
                                await state.resetDashboardLayout();
                                if (context.mounted) {
                                  Haptics.soft();
                                  showToast(context, '已恢复默认排版');
                                }
                              },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '数据与备份', subtitle: '导出、恢复或彻底删除本机数据'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingTile(
                        icon: Icons.file_upload_outlined,
                        title: '导出加密备份',
                        subtitle: '生成 .gzb 文件，需设置密码',
                        onTap: _busy ? null : _exportBackup,
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.settings_backup_restore_rounded,
                        title: '恢复备份',
                        subtitle: '会覆盖当前全部本地数据',
                        onTap: _busy ? null : _restoreBackup,
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.delete_sweep_outlined,
                        title: '清空全部数据',
                        subtitle: '永久删除项目、任务、提醒与密码',
                        danger: true,
                        onTap: _busy ? null : _clearAllData,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '跨设备同步', subtitle: '同一 Wi-Fi 内直连，不经过服务器'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: _SettingTile(
                    icon: Icons.devices_rounded,
                    title: '手机与平板同步',
                    subtitle: '输入主机显示的 6 位 PIN，双向合并项目、任务与习惯',
                    onTap: _busy
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const SyncScreen(),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 22),
                _SectionTitle(title: '关于'),
                SectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      _SettingTile(
                        icon: Icons.info_outline_rounded,
                        title: '版本',
                        subtitle: '4.4.0 · 复盘新卡默认隐藏 · 编辑弹层自行开启 · 热力图/周对比',
                        trailing: Text(
                          'Android',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondary,
                          ),
                        ),
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.privacy_tip_outlined,
                        title: '隐私说明',
                        subtitle: '无云端同步 · 无广告 · 局域网直连',
                        onTap: _showPrivacy,
                      ),
                      const _TileDivider(),
                      _SettingTile(
                        icon: Icons.description_outlined,
                        title: '开源许可',
                        subtitle: '查看第三方组件许可',
                        onTap: () => showLicensePage(
                          context: context,
                          applicationName: '目标工作台',
                          applicationVersion: '1.1.0',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '目标工作台 · 所有数据仅保存在本机',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.textSecondary,
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: 14),
                  const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: context.textPrimary,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: context.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.danger : context.textPrimary;
    return InkWell(
      onTap: onTap == null
          ? null
          : () {
              Haptics.soft();
              onTap!();
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: danger
                    ? AppColors.danger.withValues(
                        alpha: context.isDark ? 0.18 : 0.09,
                      )
                    : context.subtleBg,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                icon,
                size: 17,
                color: danger ? AppColors.danger : context.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.3,
                        color: context.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
            if (trailing == null && onTap != null) ...[
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: context.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TileDivider extends StatelessWidget {
  const _TileDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 60),
      child: Container(height: 1, color: context.lineColor),
    );
  }
}
