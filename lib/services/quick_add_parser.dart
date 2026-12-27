import '../data/models/task_item.dart';

/// 一句话快速录入的解析结果。
///
/// 只负责「预填」：解析器不认识的东西一律留在 [title] 里，
/// 保存仍由用户在编辑器里确认，避免把误解析直接写库。
class QuickAddResult {
  const QuickAddResult({
    required this.title,
    this.dueAt,
    this.durationMinutes,
    this.projectName,
    this.projectMatched = false,
    this.priority,
    this.repeatDaily = false,
    this.unsupported = '',
  });

  final String title;
  final DateTime? dueAt;

  /// 时长（分钟），映射到「正向累计」限时任务。
  final int? durationMinutes;

  /// `#项目名` 里写到的项目名；[projectMatched] 为假时由 UI 提示新建。
  final String? projectName;
  final bool projectMatched;
  final TaskPriority? priority;
  final bool repeatDaily;

  /// 原始输入（解析后标题为空时用它兜底，等价于「当普通标题」）。
  final String unsupported;

  bool get hasHints =>
      dueAt != null ||
      durationMinutes != null ||
      projectName != null ||
      priority != null ||
      repeatDaily;
}

/// 纯函数解析器：不引第三方库、不联网，规则全部写在这里，便于单测。
///
/// 支持的语法：
/// - 日期：今天 / 今天 / 明天 / 后天 / 大后天 / 周一~周日 / 本周三 / 下周一
/// - 时间：8点 / 8:30 / 下午3点 / 晚上8点半 / 今晚 / 明晚
/// - 时长：25分钟 / 1小时 / 1.5h / 半小时
/// - 项目：`#项目名`
/// - 优先级：`!!` 紧急（高）/ `!` 重要（中）
/// - 重复：每天
class QuickAddParser {
  QuickAddParser({this.projectNames = const []});

  final List<String> projectNames;

  static const Map<String, int> _weekdayNumbers = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '日': 7,
    '天': 7,
    '1': 1,
    '2': 2,
    '3': 3,
    '4': 4,
    '5': 5,
    '6': 6,
    '7': 7,
  };

  static final RegExp _durationRe = RegExp(
    r'(\d+(?:\.\d+)?)\s*(小时|个小时|h|H|分钟|分|min)',
  );
  static final RegExp _halfHourRe = RegExp(r'半\s*个?\s*小时');
  static final RegExp _eveningRe = RegExp(r'(今|明|后)晚(?:上)?');
  static final RegExp _dayRe = RegExp(
    r'(大后天|后天|明天|明日|今天|今日|下下周[一二三四五六日天1-7]|下周[一二三四五六日天1-7]|本周[一二三四五六日天1-7]|周[一二三四五六日天1-7]|星期[一二三四五六日天1-7]|礼拜[一二三四五六日天1-7])',
  );
  static final RegExp _timeRe = RegExp(
    r'(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上)?\s*(\d{1,2})\s*[:：点时]\s*(\d{1,2})?\s*(半|一刻|三刻|分)?',
  );
  static final RegExp _projectRe = RegExp(r'#([^\s#]+)');
  static final RegExp _bangRe = RegExp(r'!+');
  static final RegExp _dailyRe = RegExp(r'(每天|每日)');

  QuickAddResult parse(String input, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    var rest = input
        .replaceAll('：', ':')
        .replaceAll('　', ' ')
        .replaceAll('！', '!');
    final original = rest.trim();

    // 1) 项目（没匹配上时也保留名字，交给 UI 提示新建）
    String? projectName;
    var projectMatched = false;
    final projectMatch = _projectRe.firstMatch(rest);
    if (projectMatch != null) {
      projectName = projectMatch.group(1)!.trim();
      rest = rest.replaceFirst(projectMatch.group(0)!, ' ');
      projectMatched = projectNames.any(
        (name) => name.trim().toLowerCase() == projectName!.toLowerCase(),
      );
    }

    // 2) 优先级：两个以上的 `!` = 紧急，一个 = 重要
    TaskPriority? priority;
    final bangCount = _bangRe
        .allMatches(rest)
        .fold<int>(0, (sum, match) => sum + match.group(0)!.length);
    if (bangCount >= 2) {
      priority = TaskPriority.high;
    } else if (bangCount == 1) {
      priority = TaskPriority.medium;
    }
    if (bangCount > 0) rest = rest.replaceAll('!', ' ');

    // 3) 每天重复
    var repeatDaily = false;
    final dailyMatch = _dailyRe.firstMatch(rest);
    if (dailyMatch != null) {
      repeatDaily = true;
      rest = rest.replaceFirst(dailyMatch.group(0)!, ' ');
    }

    // 4) 时长（必须在时间之前抽，避免「45分钟」被当成时间）
    int? durationMinutes;
    final durationMatch = _durationRe.firstMatch(rest);
    if (durationMatch != null) {
      final value = double.tryParse(durationMatch.group(1)!) ?? 0;
      final unit = durationMatch.group(2)!;
      final minutes = unit.contains('时') || unit == 'h' || unit == 'H'
          ? (value * 60).round()
          : value.round();
      if (minutes > 0) {
        durationMinutes = minutes.clamp(1, 600);
        rest = rest.replaceFirst(durationMatch.group(0)!, ' ');
      }
    } else if (_halfHourRe.hasMatch(rest)) {
      durationMinutes = 30;
      rest = rest.replaceFirst(_halfHourRe, ' ');
    }

    // 5) 日期 + 时间
    DateTime? dueAt;
    var datePart = today;
    var hasDate = false;
    var hasTime = false;

    final eveningMatch = _eveningRe.firstMatch(rest);
    if (eveningMatch != null) {
      final offset = switch (eveningMatch.group(1)) {
        '今' => 0,
        '明' => 1,
        _ => 2,
      };
      datePart = today.add(Duration(days: offset));
      hasDate = true;
      hasTime = true;
      rest = rest.replaceFirst(eveningMatch.group(0)!, ' ');
      final hourMatch = _timeRe.firstMatch(rest);
      if (hourMatch != null) {
        // 前面的「今晚」已经吃掉了「晚上」，这里补回下午语义。
        final time = _timeFromMatch(hourMatch, forcePm: true);
        if (time != null) {
          datePart = DateTime(
            datePart.year,
            datePart.month,
            datePart.day,
            time.$1,
            time.$2,
          );
          rest = rest.replaceFirst(hourMatch.group(0)!, ' ');
        } else {
          datePart = DateTime(datePart.year, datePart.month, datePart.day, 20);
        }
      } else {
        datePart = DateTime(datePart.year, datePart.month, datePart.day, 20);
      }
    } else {
      final dayMatch = _dayRe.firstMatch(rest);
      if (dayMatch != null) {
        datePart = _dateFromKeyword(dayMatch.group(1)!, today);
        hasDate = true;
        rest = rest.replaceFirst(dayMatch.group(0)!, ' ');
      }
      final timeMatch = _timeRe.firstMatch(rest);
      if (timeMatch != null) {
        final time = _timeFromMatch(timeMatch);
        if (time != null) {
          hasTime = true;
          rest = rest.replaceFirst(timeMatch.group(0)!, ' ');
          datePart = DateTime(
            datePart.year,
            datePart.month,
            datePart.day,
            time.$1,
            time.$2,
          );
          // 只写时间没写日期：今天已过就顺延到明天。
          if (!hasDate && !datePart.isAfter(clock)) {
            datePart = datePart.add(const Duration(days: 1));
          }
        }
      }
    }

    if (hasDate || hasTime) {
      dueAt = hasTime
          ? datePart
          : DateTime(datePart.year, datePart.month, datePart.day, 23, 59);
    }

    final title = _cleanTitle(rest);
    if (title.isEmpty) {
      // 全是语法符号或没剩下有效文字：退化成普通标题输入。
      return QuickAddResult(title: original, unsupported: original);
    }
    return QuickAddResult(
      title: title,
      dueAt: dueAt,
      durationMinutes: durationMinutes,
      projectName: projectName,
      projectMatched: projectMatched,
      priority: priority,
      repeatDaily: repeatDaily,
    );
  }

  static (int, int)? _timeFromMatch(RegExpMatch match, {bool forcePm = false}) {
    final hour = int.tryParse(match.group(2) ?? '');
    if (hour == null || hour > 24) return null;
    var minute = int.tryParse(match.group(3) ?? '') ?? 0;
    final suffix = match.group(4);
    if (suffix == '半') {
      minute = 30;
    } else if (suffix == '一刻') {
      minute = 15;
    } else if (suffix == '三刻') {
      minute = 45;
    }
    var value = hour % 24;
    final prefix = match.group(1);
    if (prefix == '下午' || prefix == '傍晚' || prefix == '晚上') {
      if (value < 12) value += 12;
    } else if (prefix == '中午') {
      if (value < 11) value += 12;
    } else if (forcePm && value < 12) {
      value += 12;
    }
    if (minute > 59) minute = 59;
    return (value, minute);
  }

  static DateTime _dateFromKeyword(String keyword, DateTime today) {
    final now = DateTime(today.year, today.month, today.day);
    switch (keyword) {
      case '今天':
      case '今日':
        return now;
      case '明天':
      case '明日':
        return now.add(const Duration(days: 1));
      case '后天':
        return now.add(const Duration(days: 2));
      case '大后天':
        return now.add(const Duration(days: 3));
    }
    final weekdayChar = keyword.substring(keyword.length - 1);
    final target = _weekdayNumbers[weekdayChar];
    if (target == null) return now;
    final weekStart = now.subtract(Duration(days: now.weekday - 1));
    if (keyword.startsWith('下周')) {
      return weekStart.add(Duration(days: 7 + target - 1));
    }
    if (keyword.startsWith('下下周')) {
      return weekStart.add(Duration(days: 14 + target - 1));
    }
    if (keyword.startsWith('本周')) {
      return weekStart.add(Duration(days: target - 1));
    }
    // 光说「周五」：取最近一次，含今天。
    final delta = (target - now.weekday) % 7;
    return now.add(Duration(days: delta));
  }

  static String _cleanTitle(String value) {
    return value
        .replaceAll(RegExp(r'[,，、;；:]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }
}
