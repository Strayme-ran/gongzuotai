import '../data/models/app_settings.dart';

/// 功能开关层：AppSettings 的薄包装，提供类型安全的只读 getter。
///
/// 所有开关底层都是 [AppSettings] 的 bool 字段，fromJson 用
/// `map['key'] != false` 模式，保证老用户升级后默认开启。
/// 不在本类里持久化、不 notify — 那是 AppState 的事。
class FeatureFlags {
  const FeatureFlags(this.settings);

  final AppSettings settings;

  /// 每天 08:00 今日摘要（已有，集中管理避免平行维护）。
  bool get morningDigest => settings.morningDigest;

  /// 每天 23:00 晚间回顾提醒：三档文案「今日完成几件事 / 未完成几件 / 明日重点」。
  bool get eveningReview => settings.eveningReview;

  /// 今日视图顶部的排期建议小卡：基于截止时间和优先级打分推荐 3 件事。
  bool get dayPlanner => settings.dayPlanner;
}

/// 开关元信息：给设置页渲染用，一处定义一处展示。
class FeatureFlagMeta {
  const FeatureFlagMeta({
    required this.key,
    required this.title,
    required this.subtitle,
  });

  /// 对应 AppSettings 字段名。
  final String key;

  /// 设置页展示标题。
  final String title;

  /// 设置页展示副标题，一句话说明。
  final String subtitle;
}

const List<FeatureFlagMeta> featureFlagMetas = [
  FeatureFlagMeta(
    key: 'morningDigest',
    title: '早间今日摘要',
    subtitle: '每天 08:00 推送今日任务与待打卡习惯',
  ),
  FeatureFlagMeta(
    key: 'eveningReview',
    title: '晚间回顾提醒',
    subtitle: '每天 23:00 提醒复盘今日完成与未完成',
  ),
  FeatureFlagMeta(
    key: 'dayPlanner',
    title: '今日排期建议',
    subtitle: '今日视图顶部展示 3 件优先建议的事',
  ),
];
