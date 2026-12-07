import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/app_toast.dart';
import '../../../theme/app_theme.dart';
import '../../settings/widgets/settings_sheet.dart';
import '../debug_log_entry.dart';
import 'debug_log_item_row.dart';

Future<void> showDebugLogDetailSheet(
  BuildContext context,
  DebugLogEntry entry,
) {
  return showSettingsSheet<void>(
    context: context,
    heightFraction: 0.72,
    maxHeight: 640,
    builder: (_) => _DebugLogDetailSheet(entry: entry),
  );
}

class _DebugLogDetailSheet extends StatefulWidget {
  const _DebugLogDetailSheet({required this.entry});

  final DebugLogEntry entry;

  @override
  State<_DebugLogDetailSheet> createState() => _DebugLogDetailSheetState();
}

class _DebugLogDetailSheetState extends State<_DebugLogDetailSheet> {
  late final String? _formatted = formatDebugLogDetails(widget.entry.message);
  var _showFormatted = true;

  Future<void> _copy(String text, String toastMessage) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppToast(context, toastMessage, type: AppToastType.success);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final scheme = Theme.of(context).colorScheme;
    final prismScheme = prism.Theme.of(context).colorScheme;
    final levelTone = debugLogLevelTone(scheme, entry.level);
    final scopeTone = debugLogScopeTone(scheme, entry);
    final hasFormatted = _formatted != null;
    final displayText = hasFormatted && _showFormatted
        ? _formatted
        : entry.rawLine;

    return SettingsSheetLayout(
      key: const ValueKey('debug-log-detail-sheet'),
      title: '日志详情',
      subtitle: entry.fullTimestampLabel.isNotEmpty
          ? entry.fullTimestampLabel
          : '行 #${entry.id}',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              prism.TonalChip(
                label: entry.scope,
                color: scopeTone.background,
                foregroundColor: scopeTone.foreground,
              ),
              prism.TonalChip(
                label: entry.category.label,
                color: scheme.surfaceContainerHigh,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              prism.TonalChip(
                label: entry.level.label,
                color: levelTone.background,
                foregroundColor: levelTone.foreground,
              ),
            ],
          ),
          if (hasFormatted) ...[
            const SizedBox(height: 14),
            prism.SegmentedControl<bool>(
              key: const ValueKey('debug-log-detail-mode'),
              segments: const [(true, '格式化'), (false, '原始行')],
              value: _showFormatted,
              onChanged: (value) => setState(() => _showFormatted = value),
            ),
          ],
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: prism.SurfaceLevel.card.colorOf(prismScheme),
              shape: prism.AppShape.lg,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: prism.SelectableText(
                displayText,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontFamily: 'monospace',
                  fontFamilyFallback: AppTheme.fontFallback,
                  fontSize: 12.5,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        prism.OutlinedButton.icon(
          key: const ValueKey('debug-log-detail-copy-message'),
          onPressed: () => _copy(entry.message, '已复制日志内容'),
          icon: const glyph.GlyphIcon(prism_glyphs.AppGlyphs.copy, size: 18),
          label: const Text('复制消息'),
        ),
        prism.FilledButton.icon(
          key: const ValueKey('debug-log-detail-copy-raw'),
          onPressed: () => _copy(entry.rawLine, '已复制原始日志行'),
          icon: const glyph.GlyphIcon(prism_glyphs.AppGlyphs.logs, size: 18),
          label: const Text('复制原始行'),
        ),
      ],
    );
  }
}
