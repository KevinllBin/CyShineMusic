import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => prism.showFloatingDialog<T>(
  context: Navigator.of(context, rootNavigator: true).context,
  dismissible: barrierDismissible,
  child: Builder(builder: builder),
);

Future<bool> showAppConfirmation({
  required BuildContext context,
  required IconData icon,
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = '取消',
  bool destructive = false,
  bool barrierDismissible = true,
}) async {
  final colors = Theme.of(context).colorScheme;
  final result = await showAppDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (context) => AppDialog(
      icon: icon,
      title: title,
      destructive: destructive,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                )
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirmLabel),
        ),
      ],
      child: Text(message),
    ),
  );
  return result ?? false;
}

/// Uses Prism's floating surface and field styling with native Material actions.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    required this.actions,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = destructive ? colors.error : colors.primary;
    return AppDialogLayout(
      heading: Row(
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: accent.withValues(alpha: 0.12),
              shape: prism.AppShape.md,
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(icon, size: 22, color: accent),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              namesRoute: true,
              header: true,
              child: Text(
                title,
                style: prism.AppTextStyle.headline.of(context),
              ),
            ),
          ),
        ],
      ),
      actions: actions,
      child: prism.FilledInputTheme(
        borderRadius: prism.AppRadius.md,
        contentPadding: const EdgeInsets.all(12),
        child: child,
      ),
    );
  }
}

/// A playlist preview can use its cover and metadata as the heading.
class AppDialogLayout extends StatelessWidget {
  const AppDialogLayout({
    super.key,
    required this.heading,
    required this.actions,
    required this.child,
  });

  final Widget heading;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return prism.FloatingDialog(
      insetPadding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 560 &&
              MediaQuery.textScalerOf(context).scale(17) <= 22;
          final padding = wide ? 24.0 : 20.0;
          final width = constraints.constrainWidth(wide ? 616 : 392);
          final innerWidth = width - 2 * padding;
          final headingWidth = wide ? 186.0 : innerWidth;
          final bodyWidth = wide ? innerWidth - headingWidth - 22 : innerWidth;
          final content = Wrap(
            spacing: 22,
            runSpacing: 16,
            children: [
              SizedBox(width: headingWidth, child: heading),
              SizedBox(
                width: bodyWidth,
                child: DefaultTextStyle(
                  style: prism.AppTextStyle.subheadline
                      .of(context)
                      .copyWith(color: colors.onSurfaceVariant, height: 1.45),
                  child: child,
                ),
              ),
            ],
          );

          // Keep actions reachable even with long release notes or a keyboard.
          return Material(
            type: MaterialType.transparency,
            child: Container(
              width: width,
              padding: EdgeInsets.all(padding),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: SingleChildScrollView(child: content)),
                  const SizedBox(height: 20),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.5,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: _actions(context, wide),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _actions(BuildContext context, bool wide) {
    final colors = Theme.of(context).colorScheme;
    final size = Size(80, wide ? 40 : 48);
    return TextButtonTheme(
      data: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: size,
          foregroundColor: colors.onSurface,
          backgroundColor: colors.onSurface.withValues(alpha: 0.07),
        ),
      ),
      child: FilledButtonTheme(
        data: FilledButtonThemeData(
          style: FilledButton.styleFrom(minimumSize: size),
        ),
        child: OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 10,
          overflowSpacing: wide ? 8 : 6,
          children: actions,
        ),
      ),
    );
  }
}
