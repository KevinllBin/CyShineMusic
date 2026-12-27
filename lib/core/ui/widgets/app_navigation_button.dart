import 'package:flutter/material.dart';

/// Shared page/sheet navigation using Flutter's native icon button.
class AppNavigationButton extends StatelessWidget {
  const AppNavigationButton.back({
    super.key,
    required this.onPressed,
    this.tooltip = '返回上一页',
    this.foregroundColor,
    this.size = 48,
  }) : _close = false;

  const AppNavigationButton.close({
    super.key,
    required this.onPressed,
    this.tooltip = '关闭',
    this.foregroundColor,
    this.size = 48,
  }) : _close = true;

  final VoidCallback? onPressed;
  final String tooltip;
  final Color? foregroundColor;
  final double size;
  final bool _close;

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    heightFactor: 1,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: foregroundColor,
        minimumSize: Size.square(size),
        fixedSize: Size.square(size),
        padding: EdgeInsets.zero,
      ),
      icon: _close
          ? const Icon(Icons.close_rounded, size: 20)
          : const Icon(Icons.arrow_back_rounded, size: 20),
    ),
  );
}
