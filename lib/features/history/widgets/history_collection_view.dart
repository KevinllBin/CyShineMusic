import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../../theme/app_motion.dart';
import '../../search/widgets/platform_identity.dart';
import '../playback_history_entry.dart';
import 'history_artwork.dart';
import 'history_helpers.dart';
import 'history_song_list.dart';

class HistoryCollectionTypeFilter extends StatelessWidget {
  const HistoryCollectionTypeFilter({
    super.key,
    required this.selectedType,
    required this.collections,
    required this.onSelected,
    this.horizontalPadding = 16,
  });

  final PlaybackHistoryType? selectedType;
  final List<PlaybackHistoryEntry> collections;
  final ValueChanged<PlaybackHistoryType?> onSelected;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    const types = [
      (type: null, label: '全部'),
      (type: PlaybackHistoryType.album, label: '专辑'),
      (type: PlaybackHistoryType.playlist, label: '歌单'),
      (type: PlaybackHistoryType.leaderboard, label: '榜单'),
      (type: PlaybackHistoryType.artist, label: '歌手'),
    ];
    final counts = <PlaybackHistoryType, int>{};
    for (final entry in collections) {
      counts[entry.type] = (counts[entry.type] ?? 0) + 1;
    }

    return SizedBox(
      height: 44,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        scrollDirection: Axis.horizontal,
        itemCount: types.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = types[index];
          final count = item.type == null
              ? collections.length
              : (counts[item.type!] ?? 0);
          final label = count > 0 && item.type != null
              ? '${item.label} $count'
              : item.label;
          return Center(
            child: prism.Chip(
              label: label,
              selected: selectedType == item.type,
              onPressed: () => onSelected(item.type),
            ),
          );
        },
      ),
    );
  }
}

List<Widget> buildMobileHistoryCollectionSlivers({
  required List<HistoryDateGroup> groups,
  required ValueChanged<PlaybackHistoryEntry> onOpen,
  required ValueChanged<PlaybackHistoryEntry> onRemove,
}) {
  return [
    for (final group in groups) ...[
      SliverToBoxAdapter(
        child: HistoryGroupHeader(
          label: group.bucket.label,
          count: group.entries.length,
          horizontalPadding: 16,
        ),
      ),
      SliverList.builder(
        itemCount: group.entries.length,
        itemBuilder: (context, index) {
          final entry = group.entries[index];
          return _MobileHistoryCollectionRow(
            key: ValueKey('history-collection-row-${entry.id}'),
            entry: entry,
            onOpen: entry.route == null ? null : () => onOpen(entry),
            onRemove: () => onRemove(entry),
          );
        },
      ),
    ],
  ];
}

class _MobileHistoryCollectionRow extends StatelessWidget {
  const _MobileHistoryCollectionRow({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onRemove,
  });

  final PlaybackHistoryEntry entry;
  final VoidCallback? onOpen;
  final VoidCallback onRemove;

  List<prism.PopupMenuItem> _menuItems() => [
    if (onOpen != null)
      prism.PopupMenuItem(
        label: '打开详情',
        leading: const Icon(Icons.open_in_new_rounded, size: 18),
        executeImmediately: true,
        onPressed: onOpen,
      ),
    prism.PopupMenuItem(
      label: '移除记录',
      glyph: MusicActionGlyphs.trash,
      section: onOpen != null ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: onRemove,
      danger: true,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sourceLabel = entry.source == MusicSource.all
        ? '本地'
        : entry.source.shortName;
    final timeLabel = formatHistoryTime(entry.playedAt, compact: true);

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (_) => _menuItems(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                HistoryArtwork(entry: entry, size: 56),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          _CollectionTypePill(label: entry.type.label),
                          const SizedBox(width: 6),
                          if (entry.source != MusicSource.all) ...[
                            SizedBox.square(
                              dimension: 13,
                              child: FittedBox(
                                child: MusicPlatformIcon(source: entry.source),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              sourceLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            timeLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.72,
                              ),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                prism.PopupAnchor(
                  targetBuilder: (open) => prism.IconButton(
                    tooltip: '更多操作',
                    onPressed: open,
                    icon: const glyph.GlyphIcon(prism_glyphs.AppGlyphs.more),
                  ),
                  popupBuilder: (_) => prism.PopupMenu(items: _menuItems()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

List<Widget> buildDesktopHistoryCollectionSlivers({
  required BuildContext context,
  required List<HistoryDateGroup> groups,
  required ValueChanged<PlaybackHistoryEntry> onOpen,
  required ValueChanged<PlaybackHistoryEntry> onRemove,
}) {
  final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5);
  const gap = 16.0;
  return [
    for (final group in groups) ...[
      SliverToBoxAdapter(
        child: HistoryGroupHeader(
          label: group.bucket.label,
          count: group.entries.length,
          horizontalPadding: kHistoryDesktopHorizontalPadding,
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          kHistoryDesktopHorizontalPadding,
          4,
          kHistoryDesktopHorizontalPadding,
          8,
        ),
        sliver: SliverLayoutBuilder(
          builder: (context, constraints) {
            final available = constraints.crossAxisExtent;
            final columns = (available / 184).floor().clamp(2, 10);
            final cardWidth = (available - gap * (columns - 1)) / columns;
            final mainAxisExtent = cardWidth + 68 * textScale;
            return SliverGrid.builder(
              itemCount: group.entries.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: gap,
                crossAxisSpacing: gap,
                mainAxisExtent: mainAxisExtent,
              ),
              itemBuilder: (context, index) {
                final entry = group.entries[index];
                return _DesktopHistoryCollectionCard(
                  key: ValueKey('desktop-history-collection-${entry.id}'),
                  entry: entry,
                  onOpen: entry.route == null ? null : () => onOpen(entry),
                  onRemove: () => onRemove(entry),
                );
              },
            );
          },
        ),
      ),
    ],
  ];
}

class _DesktopHistoryCollectionCard extends StatefulWidget {
  const _DesktopHistoryCollectionCard({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onRemove,
  });

  final PlaybackHistoryEntry entry;
  final VoidCallback? onOpen;
  final VoidCallback onRemove;

  @override
  State<_DesktopHistoryCollectionCard> createState() =>
      _DesktopHistoryCollectionCardState();
}

class _DesktopHistoryCollectionCardState
    extends State<_DesktopHistoryCollectionCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isArtist = widget.entry.type == PlaybackHistoryType.artist;
    final sourceLabel = widget.entry.source == MusicSource.all
        ? '本地'
        : widget.entry.source.shortName;
    final timeLabel = formatHistoryTime(widget.entry.playedAt, compact: true);

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (_) => [
        if (widget.onOpen != null)
          prism.PopupMenuItem(
            label: '打开详情',
            leading: const Icon(Icons.open_in_new_rounded, size: 18),
            executeImmediately: true,
            onPressed: widget.onOpen,
          ),
        prism.PopupMenuItem(
          label: '移除记录',
          glyph: MusicActionGlyphs.trash,
          section: widget.onOpen != null
              ? const prism.PopupMenuSection()
              : null,
          executeImmediately: true,
          onPressed: widget.onRemove,
          danger: true,
        ),
      ],
      child: MouseRegion(
        cursor: widget.onOpen != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: prism.Card(
          shape: prism.AppShape.md,
          onPressed: widget.onOpen,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: isArtist
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: AnimatedScale(
                            scale: _hovered ? 1.04 : 1.0,
                            duration: AppMotion.medium,
                            curve: AppMotion.emphasized,
                            child: LayoutBuilder(
                              builder: (context, box) => HistoryArtwork(
                                entry: widget.entry,
                                size: box.maxWidth,
                                borderRadius: prism.AppCorner.sm,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: AnimatedOpacity(
                          opacity: _hovered ? 1 : 0,
                          duration: AppMotion.short,
                          child: IgnorePointer(
                            ignoring: !_hovered,
                            child: Material(
                              color: scheme.surface.withValues(alpha: 0.85),
                              shape: const CircleBorder(),
                              child: prism.IconButton(
                                tooltip: '移除记录',
                                onPressed: widget.onRemove,
                                iconSize: 15,
                                padding: EdgeInsets.zero,
                                style: const prism.ButtonStyle(
                                  minimumSize: Size.zero,
                                  fixedSize: Size.square(26),
                                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                                ),
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  widget.entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: isArtist ? TextAlign.center : TextAlign.start,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: isArtist
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    _CollectionTypePill(label: widget.entry.type.label),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$sourceLabel · $timeLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CollectionTypePill extends StatelessWidget {
  const _CollectionTypePill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: scheme.onSecondaryContainer,
          height: 1.2,
        ),
      ),
    );
  }
}
