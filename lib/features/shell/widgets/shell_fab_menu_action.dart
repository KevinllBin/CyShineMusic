import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../theme/app_motion.dart';

/// The page button opens the menu. Its actions live in the overlay below.
class ShellFab extends StatelessWidget {
  const ShellFab({
    super.key,
    required this.heroTag,
    required this.tooltip,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final String heroTag;
  final String tooltip;
  final Color backgroundColor;
  final Color foregroundColor;
  final Widget icon;
  final Widget label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Hero(
    tag: heroTag,
    child: prism.Tooltip(
      message: tooltip,
      child: prism.Surface(
        shape: prism.AppShape.lg,
        elevation: 3,
        color: backgroundColor,
        child: prism.FilledButton.icon(
          onPressed: onPressed,
          style: prism.ButtonStyle.from(
            shape: prism.AppShape.lg,
            minimumSize: const Size(0, 56),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            backgroundColor: backgroundColor,
            foregroundColor: foregroundColor,
            iconSize: 24,
          ),
          icon: icon,
          label: label,
        ),
      ),
    ),
  );
}

class ShellFabMenuAction extends StatelessWidget {
  const ShellFabMenuAction({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = enabled || selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant.withValues(alpha: 0.38);
    final surface = prism.TextButton.icon(
      onPressed: enabled ? onPressed : null,
      style: prism.ButtonStyle.from(
        foregroundColor: foreground,
        disabledForegroundColor: foreground,
        minimumSize: const Size(124, 48),
        visualDensity: prism.VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
      icon: Icon(icon, size: 22),
      label: Text(label),
    );
    final glass = prism.LiquidGlassScope.of(context);
    final content = glass
        ? ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: prism.LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              style: prism.LiquidGlassStyle.pill(
                prism.Theme.of(context).colorScheme,
              ),
              child: surface,
            ),
          )
        : Material(
            color: enabled || selected
                ? scheme.secondaryContainer
                : scheme.surfaceContainerHighest,
            elevation: selected ? 0 : 3,
            shadowColor: scheme.shadow.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            child: surface,
          );
    return AnimatedOpacity(
      duration: AppMotion.short,
      opacity: enabled || selected ? 1 : 0.62,
      child: content,
    );
  }
}
