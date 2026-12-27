import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;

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
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip ?? (allSelected ? '取消全选' : '全选'),
    onPressed: onPressed,
    icon: glyph.GlyphIcon(
      allSelected ? glyph.AppGlyphs.deselect : glyph.AppGlyphs.selectAll,
      size: 20,
    ),
  );
}
