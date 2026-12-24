import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../../theme/app_motion.dart';
import '../playback_history_entry.dart';
import 'history_artwork.dart';
import 'history_helpers.dart';

const double kHistoryDesktopHorizontalPadding = 28;

List<Widget> buildMobileHistorySongSlivers({
  required List<HistoryDateGroup> groups,
  required String? playingTrackId,
  required String? playingFilePath,
  required ValueChanged<PlaybackHistoryEntry> onPlay,
  required ValueChanged<PlaybackHistoryEntry> onAddNext,
  required ValueChanged<PlaybackHistoryEntry> onAddToPlaylist,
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
          final playing = isHistorySongPlaying(
            entry,
            playingTrackId: playingTrackId,
            playingFilePath: playingFilePath,
          );
          return _MobileHistorySongRow(
            key: ValueKey('history-song-row-${entry.id}'),
            entry: entry,
            playing: playing,
            onPlay: () => onPlay(entry),
            onAddNext: () => onAddNext(entry),
            onAddToPlaylist: () => onAddToPlaylist(entry),
            onRemove: () => onRemove(entry),
          );
        },
      ),
    ],
  ];
}

class HistoryGroupHeader extends StatelessWidget {
  const HistoryGroupHeader({
    super.key,
    required this.label,
    required this.count,
    this.horizontalPadding = 16,
  });

  final String label;
  final int count;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        14,
        horizontalPadding,
        6,
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.1,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileHistorySongRow extends StatelessWidget {
  const _MobileHistorySongRow({
    super.key,
    required this.entry,
    required this.playing,
    required this.onPlay,
    required this.onAddNext,
    required this.onAddToPlaylist,
    required this.onRemove,
  });

  final PlaybackHistoryEntry entry;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onAddNext;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onRemove;

  List<prism.PopupMenuItem> _menuItems() => [
    prism.PopupMenuItem(
      label: '立即播放',
      leading: const Icon(Icons.play_arrow_rounded, size: 18),
      executeImmediately: true,
      onPressed: onPlay,
    ),
    prism.PopupMenuItem(
      label: '下一首播放',
      glyph: MusicActionGlyphs.playNext,
      executeImmediately: true,
      onPressed: onAddNext,
    ),
    prism.PopupMenuItem(
      label: '添加到歌单',
      glyph: MusicActionGlyphs.playlistAdd,
      executeImmediately: true,
      onPressed: onAddToPlaylist,
    ),
    prism.PopupMenuItem(
      label: '移除记录',
      glyph: MusicActionGlyphs.trash,
      section: const prism.PopupMenuSection(),
      executeImmediately: true,
      onPressed: onRemove,
      danger: true,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final artist = entry.artist.trim().isEmpty ? '未知歌手' : entry.artist.trim();
    final album = entry.albumName.trim();
    final sourceLabel = entry.source == MusicSource.all
        ? '本地'
        : entry.source.label;
    final metaText = [
      artist,
      if (album.isNotEmpty) album,
      sourceLabel,
    ].join(' · ');
    final timeLabel = formatHistoryTime(entry.playedAt, compact: true);
    final bgColor = playing
        ? scheme.primaryContainer.withValues(alpha: 0.2)
        : Colors.transparent;
    final titleColor = playing ? scheme.primary : scheme.onSurface;
    final supportingColor = playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (_) => _menuItems(),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.short,
        curve: AppMotion.emphasized,
        constraints: const BoxConstraints(minHeight: 68),
        color: bgColor,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPlay,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  HistoryArtwork(entry: entry, size: 52),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (playing) ...[
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 15,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 5),
                            ],
                            Expanded(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: titleColor,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  height: 1.25,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            if (entry.qualityCode != null &&
                                entry.qualityCode!.trim().isNotEmpty) ...[
                              HistoryQualityBadge(
                                code: entry.qualityCode,
                                source: entry.source,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                metaText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: supportingColor,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  height: 1.2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              timeLabel,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant.withValues(
                                  alpha: 0.72,
                                ),
                                fontSize: 11,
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
                      tooltip: '歌曲操作',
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
      ),
    );
  }
}

class HistoryQualityBadge extends StatelessWidget {
  const HistoryQualityBadge({
    super.key,
    required this.code,
    this.source,
    this.dense = false,
  });

  final String? code;
  final MusicSource? source;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final style = historyQualityStyle(
      Theme.of(context).colorScheme,
      code,
      source: source,
    );
    if (style == null) return const SizedBox.shrink();
    final height = dense ? 14.0 : 15.0;
    final fontSize = dense ? 9.0 : 8.5;
    return Container(
      constraints: BoxConstraints(
        minWidth: dense ? 22 : 24,
        minHeight: height,
        maxHeight: height,
      ),
      padding: EdgeInsets.symmetric(horizontal: dense ? 4.0 : 4.5),
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(dense ? 3 : 6),
      ),
      alignment: Alignment.center,
      child: Text(
        style.label,
        maxLines: 1,
        textAlign: TextAlign.center,
        strutStyle: StrutStyle(
          fontSize: fontSize,
          height: 1.0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        textHeightBehavior: const TextHeightBehavior(
          applyHeightToFirstAscent: false,
          applyHeightToLastDescent: false,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        style: TextStyle(
          color: style.foreground,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          height: 1.0,
          leadingDistribution: TextLeadingDistribution.even,
          letterSpacing: 0.08,
        ),
      ),
    );
  }
}
