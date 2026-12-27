import 'package:flutter_test/flutter_test.dart';

import 'package:gongzuotai/data/models/task_item.dart';
import 'package:gongzuotai/services/quick_add_parser.dart';

/// F9 自然语言快速录入：纯函数解析器的语法组合与边界。
void main() {
  // 固定基准时间：2026-10-27（周二）9:00，避免测试随运行日期漂移。
  final now = DateTime(2026, 10, 27, 9, 0);

  QuickAddParser parser({List<String> projects = const ['工作', '生活']}) =>
      QuickAddParser(projectNames: projects);

  test('日期 + 时间 + 时长 + 项目 + 优先级', () {
    final result = parser().parse('明天下午3点 写周报 45分钟 #工作 !!', now: now);
    expect(result.title, '写周报');
    expect(result.dueAt, DateTime(2026, 10, 28, 15, 0));
    expect(result.durationMinutes, 45);
    expect(result.projectName, '工作');
    expect(result.projectMatched, isTrue);
    expect(result.priority, TaskPriority.high);
  });

  test('周几 + 具体时刻与半小时单位', () {
    final friday = parser().parse('周五 10:30 交报表', now: now);
    expect(friday.title, '交报表');
    expect(friday.dueAt, DateTime(2026, 10, 30, 10, 30));

    final tonight = parser().parse('今晚8点 跑步 半小时', now: now);
    expect(tonight.title, '跑步');
    expect(tonight.dueAt, DateTime(2026, 10, 27, 20, 0));
    expect(tonight.durationMinutes, 30);
  });

  test('只写时间且今天已过，顺延到明天', () {
    final result = parser().parse('8:00 喝水', now: now);
    expect(result.title, '喝水');
    expect(result.dueAt, DateTime(2026, 10, 28, 8, 0));
  });

  test('每天重复关键词', () {
    final result = parser().parse('每天 21点 复盘', now: now);
    expect(result.title, '复盘');
    expect(result.repeatDaily, isTrue);
    expect(result.dueAt, DateTime(2026, 10, 27, 21, 0));
  });

  test('相对日与大后天、下周一', () {
    expect(
      parser().parse('大后天 交材料', now: now).dueAt,
      DateTime(2026, 10, 30, 23, 59),
    );
    expect(
      parser().parse('下周一 开周会', now: now).dueAt,
      DateTime(2026, 11, 2, 23, 59),
    );
    expect(
      parser().parse('本周三 体检', now: now).dueAt,
      DateTime(2026, 10, 28, 23, 59),
    );
  });

  test('小时与小数时长', () {
    expect(parser().parse('1.5h 整理资料', now: now).durationMinutes, 90);
    expect(parser().parse('2小时 装修', now: now).durationMinutes, 120);
    expect(parser().parse('90分钟 复盘', now: now).durationMinutes, 90);
  });

  test('未匹配的项目保留名字交给 UI 提示新建', () {
    final result = parser().parse('#设计 出图', now: now);
    expect(result.title, '出图');
    expect(result.projectName, '设计');
    expect(result.projectMatched, isFalse);
  });

  test('没有语法时原样作为标题', () {
    final result = parser().parse('整理书桌', now: now);
    expect(result.title, '整理书桌');
    expect(result.hasHints, isFalse);
    expect(result.dueAt, isNull);
  });

  test('只有符号时退化为普通标题输入', () {
    final result = parser().parse('!!', now: now);
    expect(result.title, '!!');
    expect(result.hasHints, isFalse);

    final onlyTime = parser().parse('8点', now: now);
    expect(onlyTime.title, '8点');
  });
}
