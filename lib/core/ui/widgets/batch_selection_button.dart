import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:prism_ui/icons/icons.dart' as glyph;

import '../../../theme/app_motion.dart';

/// Matches the Songs header's Prism selection control.
class BatchSelectionButton extends StatelessWidget {
  const BatchSelectionButton({
    super.key,
    required this.onPressed,
    this.allSelected = false,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final bool allSelected;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => prism.TonalButtonTheme(
    size: prism.TonalButtonSize.bar,
    glass: prism.LiquidGlassScope.of(context),
    child: prism.ElasticPress(
      enabled: onPressed != null,
      child: prism.IconButton(
        tooltip: tooltip ?? (allSelected ? '取消全选' : '全选'),
        onPressed: onPressed,
        icon: glyph.GlyphIcon(
          allSelected ? glyph.AppGlyphs.deselect : glyph.AppGlyphs.selectAll,
          size: prism.TonalButtonSize.bar.icon,
        ),
      ),
    ),
  );
}

/// Shared by the song and playlist batch toolbars.
class BatchActionButton extends StatelessWidget {
  const BatchActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.enabledColor,
  });

  final glyph.Glyph icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? enabledColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return prism.TextButton(
      onPressed: onPressed,
      style: prism.ButtonStyle.from(
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        foregroundColor: enabledColor ?? scheme.onSurfaceVariant,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.34),
        textStyle: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500),
      ),
      child: AnimatedOpacity(
        duration: AppMotion.short,
        opacity: onPressed == null ? 0.72 : 1,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            glyph.GlyphIcon(icon, size: 21, fill: 0),
            const SizedBox(height: 3),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}
