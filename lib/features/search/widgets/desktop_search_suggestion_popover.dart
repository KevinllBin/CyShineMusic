import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../downloads/download_history_entry.dart';

enum DesktopSuggestionKind { history, localSong, onlineTip }

class DesktopSearchSuggestionEntry {
  const DesktopSearchSuggestionEntry.history(this.keyword)
    : kind = DesktopSuggestionKind.history,
      localSong = null;

  const DesktopSearchSuggestionEntry.onlineTip(this.keyword)
    : kind = DesktopSuggestionKind.onlineTip,
      localSong = null;

  DesktopSearchSuggestionEntry.localSong(DownloadHistoryEntry song)
    : kind = DesktopSuggestionKind.localSong,
      keyword = song.name,
      localSong = song;

  final DesktopSuggestionKind kind;
  final String keyword;
  final DownloadHistoryEntry? localSong;
}

/// Non-modal PrismUI floating suggestion popover anchored directly below the
/// desktop search field without stealing keyboard focus.
class DesktopSearchSuggestionPopover extends StatelessWidget {
  const DesktopSearchSuggestionPopover({
    super.key,
    required this.query,
    required this.entries,
    required this.highlightedIndex,
    required this.loadingTips,
    required this.onSelectEntry,
    required this.onCompleteTip,
    required this.onDeleteHistory,
    required this.onClearHistory,
  });

  final String query;
  final List<DesktopSearchSuggestionEntry> entries;
  final int highlightedIndex;
  final bool loadingTips;
  final ValueChanged<DesktopSearchSuggestionEntry> onSelectEntry;
  final ValueChanged<String> onCompleteTip;
  final ValueChanged<String> onDeleteHistory;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    final prismScheme = prism.Theme.of(context).colorScheme;
    final hasTips =
        entries.isNotEmpty &&
        entries.last.kind == DesktopSuggestionKind.onlineTip;
    return Material(
      type: MaterialType.transparency,
      child: prism.PopupGlassCard(
        key: const ValueKey('desktop-search-suggestion-popover'),
        child: prism.SurfaceScope(
          level: prism.SurfaceLevel.floatingOf(prismScheme),
          child: ExcludeFocus(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, entry) in entries.indexed) ...[
                    if (index == 0 ||
                        entries[index - 1].kind != entry.kind) ...[
                      if (index > 0) const prism.Divider(height: 12),
                      _sectionHeader(context, entry.kind),
                    ],
                    _SuggestionRow(
                      entry: entry,
                      query: query,
                      highlighted: index == highlightedIndex,
                      onTap: () => onSelectEntry(entry),
                      onDeleteHistory: onDeleteHistory,
                      onCompleteTip: onCompleteTip,
                    ),
                  ],
                  if (loadingTips && !hasTips) ...[
                    if (entries.isNotEmpty) const prism.Divider(height: 12),
                    _sectionHeader(context, DesktopSuggestionKind.onlineTip),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, DesktopSuggestionKind kind) {
    final scheme = Theme.of(context).colorScheme;
    final title = switch (kind) {
      DesktopSuggestionKind.history => '最近搜索',
      DesktopSuggestionKind.localSong => '本地曲库',
      DesktopSuggestionKind.onlineTip => '建议',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: prism.AppTextStyle.caption1
                    .of(context, emphasized: true)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (kind == DesktopSuggestionKind.history && query.trim().isEmpty)
              prism.TextButton(
                onPressed: onClearHistory,
                style: const prism.ButtonStyle(
                  minimumSize: Size(0, 28),
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                ),
                child: const Text('清空'),
              ),
            if (kind == DesktopSuggestionKind.onlineTip && loadingTips)
              const prism.ActivityIndicator(size: 14),
          ],
        ),
      ),
    );
  }
}

class _SuggestionRow extends StatefulWidget {
  const _SuggestionRow({
    required this.entry,
    required this.query,
    required this.highlighted,
    required this.onTap,
    required this.onDeleteHistory,
    required this.onCompleteTip,
  });

  final DesktopSearchSuggestionEntry entry;
  final String query;
  final bool highlighted;
  final VoidCallback onTap;
  final ValueChanged<String> onDeleteHistory;
  final ValueChanged<String> onCompleteTip;

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow> {
  @override
  void didUpdateWidget(covariant _SuggestionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.highlighted) return;
        Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = widget.entry;
    final local = entry.localSong;
    final history = entry.kind == DesktopSuggestionKind.history;
    final format =
        local?.qualityCode.replaceAll('.', '').trim().toUpperCase() ?? '';
    final leading = switch (entry.kind) {
      DesktopSuggestionKind.history => glyph.AppGlyphs.clock,
      DesktopSuggestionKind.localSong => glyph.AppGlyphs.playPause(0),
      DesktopSuggestionKind.onlineTip => glyph.Glyphs.search,
    };

    return prism.PressSurface(
      fill: widget.highlighted
          ? scheme.primary.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.18 : 0.10,
            )
          : Colors.transparent,
      shape: prism.AppShape.sm,
      look: prism.PressLook.tint,
      selected: widget.highlighted,
      onPressed: widget.onTap,
      child: prism.ListRow(
        minHeight: local == null ? 36 : 52,
        minVerticalPadding: local == null ? 6 : 9,
        horizontalTitleGap: 10,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        leading: glyph.GlyphIcon(
          leading,
          size: 16,
          color: local == null ? scheme.onSurfaceVariant : scheme.primary,
        ),
        title: _HighlightedText(text: entry.keyword, query: widget.query),
        subtitle: local == null
            ? null
            : Text(
                [
                  local.singer.trim().isEmpty ? '未知歌手' : local.singer.trim(),
                  if (local.albumName.trim().isNotEmpty) local.albumName.trim(),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: prism.AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
        trailing: local != null
            ? (format.isEmpty ? null : prism.MetaChip(label: format))
            : prism.IconButton(
                tooltip: history ? '删除记录' : '补全 (Tab)',
                onPressed: () => history
                    ? widget.onDeleteHistory(entry.keyword)
                    : widget.onCompleteTip(entry.keyword),
                style: prism.ButtonStyle.from(
                  fixedSize: const Size.square(28),
                  minimumSize: Size.zero,
                  padding: EdgeInsets.zero,
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
                icon: history
                    ? const glyph.GlyphIcon(glyph.Glyphs.close, size: 14)
                    : const Icon(Icons.north_west_rounded, size: 16),
              ),
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({required this.text, required this.query});

  final String text;
  final String query;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cleanQuery = query.trim();
    final baseStyle = prism.AppTextStyle.footnote
        .of(context)
        .copyWith(color: scheme.onSurface);
    if (cleanQuery.isEmpty) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }
    final index = text.toLowerCase().indexOf(cleanQuery.toLowerCase());
    if (index < 0) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }
    final end = index + cleanQuery.length;
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (index > 0) TextSpan(text: text.substring(0, index)),
          TextSpan(
            text: text.substring(index, end),
            style: baseStyle.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (end < text.length) TextSpan(text: text.substring(end)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
