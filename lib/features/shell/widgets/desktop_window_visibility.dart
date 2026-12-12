import 'package:flutter/widgets.dart';

/// Publishes whether the hosting desktop window is currently visible and
/// un-minimized so descendants can pause live position-driven rebuilds and
/// offscreen glass captures while hidden in the system tray or minimized.
class DesktopWindowVisibility extends InheritedWidget {
  const DesktopWindowVisibility({
    super.key,
    required this.visible,
    required super.child,
  });

  final bool visible;

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<DesktopWindowVisibility>()
            ?.visible ??
        true;
  }

  @override
  bool updateShouldNotify(DesktopWindowVisibility oldWidget) =>
      visible != oldWidget.visible;
}
