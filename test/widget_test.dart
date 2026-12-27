import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gongzuotai/core/app_theme.dart';
import 'package:gongzuotai/ui/widgets/done_toggle.dart';
import 'package:gongzuotai/ui/widgets/pin_pad.dart';

void main() {
  testWidgets('密码键盘可输入数字并回删', (tester) async {
    final changes = <String>[];
    var value = '';

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => PinPad(
              value: value,
              onChanged: (next) {
                changes.add(next);
                setState(() => value = next);
              },
            ),
          ),
        ),
      ),
    );

    // 每次输入后都要过一帧，键盘才会拿到最新的密码串再算下一次拼接
    // （与真实交互一致：两次点击之间必然有帧渲染）。
    await tester.tap(find.text('1'));
    await tester.pump();
    await tester.tap(find.text('0'));
    await tester.pump();
    // 依次：'1' → '10'
    expect(changes, ['1', '10']);

    await tester.tap(find.byIcon(Icons.backspace_outlined));
    await tester.pump();
    expect(changes, ['1', '10', '1']);
  });

  testWidgets('完成按钮触发回调', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Center(child: DoneToggle(done: false, onTap: () => taps++)),
        ),
      ),
    );

    await tester.tap(find.byType(DoneToggle));
    await tester.pumpAndSettle();

    expect(taps, 1);
  });
}
