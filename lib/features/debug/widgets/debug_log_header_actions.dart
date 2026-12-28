import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

@immutable
class DebugLogHeaderState {
  const DebugLogHeaderState({
    this.owner,
    this.followTail = true,
    this.hasLogs = false,
    this.loading = false,
    this.exporting = false,
    this.onToggleFollow,
    this.onRefresh,
    this.onCopyAll,
    this.onExport,
    this.onClear,
  });

  final Object? owner;
  final bool followTail;
  final bool hasLogs;
  final bool loading;
  final bool exporting;
  final VoidCallback? onToggleFollow;
  final VoidCallback? onRefresh;
  final VoidCallback? onCopyAll;
  final VoidCallback? onExport;
  final VoidCallback? onClear;

  bool get attached => owner != null;

  bool matchesView({
    required Object owner,
    required bool followTail,
    required bool hasLogs,
    required bool loading,
    required bool exporting,
  }) =>
      identical(this.owner, owner) &&
      this.followTail == followTail &&
      this.hasLogs == hasLogs &&
      this.loading == loading &&
      this.exporting == exporting;
}

final debugLogHeaderStateProvider = StateProvider<DebugLogHeaderState>(
  (ref) => const DebugLogHeaderState(),
);

class DebugLogHeaderActions extends ConsumerWidget {
  const DebugLogHeaderActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(debugLogHeaderStateProvider);
    final glass = prism.LiquidGlassScope.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: prism.barButtonGap,
      children: [
        prism.TonalButtonGroup(
          size: prism.TonalButtonSize.bar,
          children: [
            prism.IconButton(
              key: const ValueKey('debug-log-follow-button'),
              tooltip: state.followTail ? '暂停尾随' : '自动尾随',
              isSelected: state.followTail,
              onPressed: state.onToggleFollow,
              style: prism.ButtonStyle.from(
                foregroundColor: state.followTail
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              icon: const glyph.GlyphIcon(prism_glyphs.AppGlyphs.arrowDown),
            ),
            prism.IconButton(
              key: const ValueKey('debug-log-refresh-button'),
              tooltip: '刷新日志',
              onPressed: state.loading ? null : state.onRefresh,
              icon: state.loading
                  ? const prism.ActivityIndicator(size: 18)
                  : const glyph.GlyphIcon(prism_glyphs.AppGlyphs.refresh),
            ),
          ],
        ),
        prism.PopupAnchor(
          key: const ValueKey('debug-log-more-menu'),
          targetBuilder: (open) => prism.TonalButtonTheme(
            size: prism.TonalButtonSize.bar,
            glass: glass,
            child: prism.ElasticPress(
              enabled: state.attached,
              child: prism.IconButton(
                tooltip: '更多日志操作',
                style: const prism.ButtonStyle(
                  shape: CircleBorder(),
                  tapTargetSize: prism.TapTargetSize.padded,
                ),
                onPressed: state.attached ? open : null,
                icon: const glyph.GlyphIcon(glyph.Glyphs.more),
              ),
            ),
          ),
          popupBuilder: (_) => prism.PopupMenu(
            items: [
              prism.PopupMenuItem(
                label: '复制日志',
                glyph: prism_glyphs.AppGlyphs.copy,
                executeImmediately: true,
                onPressed: state.hasLogs ? state.onCopyAll : null,
              ),
              prism.PopupMenuItem(
                label: state.exporting ? '正在导出…' : '导出完整日志文件',
                glyph: prism_glyphs.AppGlyphs.export,
                executeImmediately: true,
                onPressed: state.exporting ? null : state.onExport,
              ),
              prism.PopupMenuItem(
                label: '清空日志',
                glyph: prism_glyphs.AppGlyphs.clearAll,
                danger: true,
                section: const prism.PopupMenuSection(),
                executeImmediately: true,
                onPressed: state.hasLogs ? state.onClear : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
