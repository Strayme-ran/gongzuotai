/// 日期与文案格式化（不依赖网络与 locale 数据）。
String two(int value) => value.toString().padLeft(2, '0');

DateTime startOfDay(DateTime d) => DateTime(d.year, d.month, d.day);

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool isToday(DateTime d) => sameDay(d, DateTime.now());

/// 返回 'YYYY-MM-DD' 字符串，用于 habit_log 索引。
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';

/// 该日期所在周的周一。
DateTime startOfWeek(DateTime d) {
  final start = startOfDay(d);
  // weekday: Mon=1 ... Sun=7。差 1 天就是周一。
  return start.subtract(Duration(days: start.weekday - 1));
}

/// 该日期所在周的周一到周日。
({DateTime start, DateTime end}) weekRange(DateTime d) {
  final start = startOfWeek(d);
  return (start: start, end: start.add(const Duration(days: 6)));
}

String weekdayZh(DateTime d) =>
    const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][d.weekday - 1];

String monthDay(DateTime d) => '${d.month}月${d.day}日';

String fullDate(DateTime d) => '${d.year}年${d.month}月${d.day}日 ${weekdayZh(d)}';

String timeHm(DateTime d) => '${two(d.hour)}:${two(d.minute)}';

/// 截止时间的展示：今天/明天/月日/年月日 + 时间。
String dueLabel(DateTime? due) {
  if (due == null) return '无截止时间';
  final now = DateTime.now();
  final today = startOfDay(now);
  final target = startOfDay(due);
  final diff = target.difference(today).inDays;
  if (diff == 0) return '今天 ${timeHm(due)}';
  if (diff == 1) return '明天 ${timeHm(due)}';
  if (diff == -1) return '昨天 ${timeHm(due)}';
  if (due.year == now.year) return '${monthDay(due)} ${timeHm(due)}';
  return '${due.year}年${monthDay(due)}';
}

String dueLabelShort(DateTime? due) {
  if (due == null) return '';
  final now = DateTime.now();
  final target = startOfDay(due);
  final diff = target.difference(startOfDay(now)).inDays;
  if (diff == 0) return '今天 ${timeHm(due)}';
  if (diff == 1) return '明天';
  if (due.year == now.year) return monthDay(due);
  return '${due.year}/${two(due.month)}/${two(due.day)}';
}

String reminderOffsetLabel(int minutes) {
  if (minutes >= 1440 && minutes % 1440 == 0) return '提前${minutes ~/ 1440}天';
  if (minutes >= 60 && minutes % 60 == 0) return '提前${minutes ~/ 60}小时';
  return '提前$minutes分钟';
}

String greeting(DateTime now) {
  final h = now.hour;
  if (h < 6) return '夜深了';
  if (h < 11) return '早上好';
  if (h < 14) return '中午好';
  if (h < 18) return '下午好';
  return '晚上好';
}

String backupStamp(DateTime now) =>
    '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}';

String fileSizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}
