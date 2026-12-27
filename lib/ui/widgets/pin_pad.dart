import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/motion.dart';

/// 6 位数字密码键盘（应用锁 / 修改密码共用）。
///
/// 键盘自己负责「加一位 / 删一位」的字符串运算，调用方只需要接收新值，
/// 不用在每个使用处重复写退格逻辑。
class PinPad extends StatelessWidget {
  const PinPad({
    super.key,
    required this.value,
    required this.onChanged,
    this.error,
    this.bottomAction,
    this.length = 6,
    this.enabled = true,
  });

  final String value;

  /// 输入变化回调，参数是拼接/删除后的新密码串。
  final ValueChanged<String> onChanged;
  final String? error;
  final Widget? bottomAction;
  final int length;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(length, (index) {
            final filled = index < value.length;
            return AnimatedContainer(
              duration: Motion.fade,
              margin: const EdgeInsets.symmetric(horizontal: 7),
              width: filled ? 11 : 9,
              height: filled ? 11 : 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled ? context.accentColor : context.lineColor,
              ),
            );
          }),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 22,
          child: AnimatedOpacity(
            duration: Motion.fade,
            opacity: error == null ? 0 : 1,
            child: Text(
              error ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: AppColors.danger),
            ),
          ),
        ),
        const SizedBox(height: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 292),
          child: Column(
            children: [
              for (var row = 0; row < 4; row++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var col = 0; col < 3; col++)
                        _cell(context, row, col),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (bottomAction != null) ...[const SizedBox(height: 6), bottomAction!],
      ],
    );
  }

  Widget _cell(BuildContext context, int row, int col) {
    final index = row * 3 + col;
    if (index == 9) {
      return const SizedBox(width: 64, height: 64);
    }
    if (index == 11) {
      return _KeypadButton(
        onTap: enabled && value.isNotEmpty
            ? () => onChanged(value.substring(0, value.length - 1))
            : null,
        child: Icon(
          Icons.backspace_outlined,
          size: 20,
          color: context.textSecondary,
        ),
      );
    }
    final number = index == 10 ? 0 : index + 1;
    return _KeypadButton(
      onTap: enabled && value.length < length
          ? () => onChanged('$value$number')
          : null,
      child: Text(
        '$number',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w500,
          color: context.textPrimary,
        ),
      ),
    );
  }
}

class _KeypadButton extends StatelessWidget {
  const _KeypadButton({this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.subtleBg,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(width: 64, height: 64, child: Center(child: child)),
      ),
    );
  }
}
