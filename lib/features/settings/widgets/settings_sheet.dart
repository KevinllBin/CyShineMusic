import 'package:flutter/material.dart';

import '../../../core/ui/app_sheet.dart';

// Settings and music screens share the same Prism sheet implementation.
typedef SettingsSheetLayout = AppSheetLayout;

Future<T?> showSettingsSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
  bool showDragHandle = true,
  Color? backgroundColor,
  double heightFraction = 0.5,
  double maxHeight = 480,
  List<double>? detents,
}) => showAppSheet<T>(
  context: context,
  builder: builder,
  useRootNavigator: useRootNavigator,
  showDragHandle: showDragHandle,
  backgroundColor: backgroundColor,
  heightFraction: heightFraction,
  maxHeight: maxHeight,
  detents: detents,
);
