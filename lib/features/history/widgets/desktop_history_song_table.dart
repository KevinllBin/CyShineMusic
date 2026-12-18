import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/ui/cover_radius.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../search/widgets/platform_identity.dart';
import '../playback_history_entry.dart';
import 'history_artwork.dart';
import 'history_helpers.dart';
import 'history_song_list.dart';

const double _kTableHeaderHeight = 36;
const double _kTableRowHeight = 58;
const double _kCellInset = 8;

class DesktopHistorySongTable extends StatefulWidget {
  const DesktopHistorySongTable({
    super.key,
    required this.groups,
    required this.scrollController,
    required this.playingTrackId,
    required this.playingFilePath,
    required this.bottomPadding,
    required this.onPlay,
    required this.onAddNext,
    required this.onAddToPlaylist,
    required this.onRemove,
  });

  final List<HistoryDateGroup> groups;
  final ScrollController scrollController;
  final String? playingTrackId;
  final String? playingFilePath;
  final double bottomPadding;
  final ValueChanged<PlaybackHistoryEntry> onPlay;
  final ValueChanged<PlaybackHistoryEntry> onAddNext;
  final ValueChanged<PlaybackHistoryEntry> onAddToPlaylist;
  final ValueChanged<PlaybackHistoryEntry> onRemove;

  @override
  State<DesktopHistorySongTable> createState() =>
      _DesktopHistorySongTableState();
}

class _DesktopHistorySongTableState extends State<DesktopHistorySongTable> {
  Map<String, double> _columnOverrides = const {};

  List<prism.TableColumn> _columnsForWidth(double width) {
    final showArtist = width >= 660;
    final showAlbum = width >= 920;
    return <prism.TableColumn>[
      const prism.TableColumn('rank', '#', width: 46, resizable: false),
      const prism.TableColumn('title', '标题', flex: 28, resizable: true),
      if (showArtist)
        const prism.TableColumn('artist', '歌手', flex: 15, resizable: true),
      if (showAlbum)
        const prism.TableColumn('album', '专辑', flex: 17, resizable: true),
      const prism.TableColumn('source', '来源', width: 92, resizable: false),
      const prism.TableColumn(
        'time',
        '播放时间',
        width: 108,
        end: true,
        resizable: false,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final innerWidth =
            (constraints.maxWidth - kHistoryDesktopHorizontalPadding * 2).clamp(
              320.0,
              double.infinity,
            );
        final columns = _columnsForWidth(innerWidth);
        final widths = prism.tableColumnWidths(
          columns,
          innerWidth,
          _columnOverrides,
        );
        final showArtist = columns.any((c) => c.id == 'artist');
        final showAlbum = columns.any((c) => c.id == 'album');

        var runningRank = 0;
        final groupStartRanks = <int>[];
        for (final group in widget.groups) {
          groupStartRanks.add(runningRank);
          runningRank += group.entries.length;
        }

        return prism.Scrollbar(
          controller: widget.scrollController,
          child: CustomScrollView(
            key: const ValueKey('desktop-history-song-table'),
            controller: widget.scrollController,
            physics: const AlwaysScrollableScrollPhysics(
              parent: ClampingScrollPhysics(),
            ),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _HistoryTableHeaderDelegate(
                  columns: columns,
                  widths: widths,
                  backgroundColor: scheme.surface,
                  onResize: (boundary, delta) {
                    setState(() {
                      _columnOverrides = prism.resizedTableColumns(
                        columns,
                        widths,
                        _columnOverrides,
                        boundary,
                        delta,
                      );
                    });
                  },
                  onReset: () => setState(() => _columnOverrides = const {}),
                ),
              ),
              for (final (groupIndex, group) in widget.groups.indexed) ...[
                SliverToBoxAdapter(
                  child: HistoryGroupHeader(
                    label: group.bucket.label,
                    count: group.entries.length,
                    horizontalPadding: kHistoryDesktopHorizontalPadding,
                  ),
                ),
                SliverList.builder(
                  itemCount: group.entries.length,
                  itemBuilder: (context, index) {
                    final entry = group.entries[index];
                    final rank = groupStartRanks[groupIndex] + index + 1;
                    return _DesktopHistorySongRow(
                      key: ValueKey('desktop-history-song-${entry.id}'),
                      rank: rank,
                      entry: entry,
                      columns: columns,
                      widths: widths,
                      showArtistColumn: showArtist,
                      showAlbumColumn: showAlbum,
                      playing: isHistorySongPlaying(
                        entry,
                        playingTrackId: widget.playingTrackId,
                        playingFilePath: widget.playingFilePath,
                      ),
                      onPlay: () => widget.onPlay(entry),
                      onAddNext: () => widget.onAddNext(entry),
                      onAddToPlaylist: () => widget.onAddToPlaylist(entry),
                      onRemove: () => widget.onRemove(entry),
                    );
                  },
                ),
              ],
              SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
            ],
          ),
        );
      },
    );
  }
}

class _HistoryTableHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _HistoryTableHeaderDelegate({
    required this.columns,
    required this.widths,
    required this.backgroundColor,
    required this.onResize,
    required this.onReset,
  });

  final List<prism.TableColumn> columns;
  final List<double> widths;
  final Color backgroundColor;
  final void Function(int boundary, double delta) onResize;
  final VoidCallback onReset;

  @override
  double get minExtent => _kTableHeaderHeight;

  @override
  double get maxExtent => _kTableHeaderHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: scheme.onSurfaceVariant.withValues(alpha: 0.76),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.28),
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: kHistoryDesktopHorizontalPadding,
        ),
        child: prism.TableColumnResizer(
          columns: columns,
          widths: widths,
          onResize: onResize,
          onResizeEnd: () {},
          onReset: onReset,
          child: prism.TableCells(
            columns: columns,
            widths: widths,
            height: _kTableHeaderHeight,
            inset: _kCellInset,
            cells: [
              for (final col in columns)
                col.id == 'rank'
                    ? Center(child: Text(col.label, style: labelStyle))
                    : Text(
                        col.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle,
                      ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _HistoryTableHeaderDelegate oldDelegate) =>
      oldDelegate.columns != columns ||
      oldDelegate.widths != widths ||
      oldDelegate.backgroundColor != backgroundColor;
}

class _DesktopHistorySongRow extends ConsumerStatefulWidget {
  const _DesktopHistorySongRow({
    super.key,
    required this.rank,
    required this.entry,
    required this.columns,
    required this.widths,
    required this.showArtistColumn,
    required this.showAlbumColumn,
    required this.playing,
    required this.onPlay,
    required this.onAddNext,
    required this.onAddToPlaylist,
    required this.onRemove,
  });

  final int rank;
  final PlaybackHistoryEntry entry;
  final List<prism.TableColumn> columns;
  final List<double> widths;
  final bool showArtistColumn;
  final bool showAlbumColumn;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onAddNext;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onRemove;

  @override
  ConsumerState<_DesktopHistorySongRow> createState() =>
      _DesktopHistorySongRowState();
}

class _DesktopHistorySongRowState
    extends ConsumerState<_DesktopHistorySongRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final artist = widget.entry.artist.trim().isEmpty
        ? '未知歌手'
        : widget.entry.artist.trim();
    final album = widget.entry.albumName.trim().isEmpty
        ? '—'
        : widget.entry.albumName.trim();
    final mutedColor = widget.playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;
    final subtleColor = scheme.onSurfaceVariant.withValues(alpha: 0.72);
    final fill = widget.playing
        ? scheme.primary.withValues(alpha: isDark ? 0.12 : 0.06)
        : Colors.transparent;

    final cells = <Widget>[
      Center(
        child: widget.playing
            ? Icon(Icons.graphic_eq_rounded, size: 18, color: scheme.primary)
            : Text(
                widget.rank.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: 12.5,
                  color: subtleColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
      ),
      Row(
        children: [
          HistoryArtwork(
            entry: widget.entry,
            size: 42,
            borderRadius: CoverRadius.desktopCompact,
            showPlayOverlay: _hovered,
            onPlayTap: widget.onPlay,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: widget.playing
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: widget.playing
                              ? scheme.primary
                              : scheme.onSurface,
                        ),
                      ),
                    ),
                    if (widget.entry.qualityCode != null &&
                        widget.entry.qualityCode!.trim().isNotEmpty) ...[
                      const SizedBox(width: 6),
                      HistoryQualityBadge(
                        code: widget.entry.qualityCode,
                        dense: true,
                      ),
                    ],
                  ],
                ),
                if (!widget.showArtistColumn) ...[
                  const SizedBox(height: 2),
                  Text(
                    artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: mutedColor),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      if (widget.showArtistColumn)
        Text(
          artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: mutedColor),
        ),
      if (widget.showAlbumColumn)
        Text(
          album,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: mutedColor),
        ),
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.entry.source == MusicSource.all)
            Icon(Icons.folder_outlined, size: 15, color: scheme.onSurfaceVariant)
          else
            SizedBox.square(
              dimension: 15,
              child: FittedBox(
                child: MusicPlatformIcon(source: widget.entry.source),
              ),
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              widget.entry.source == MusicSource.all
                  ? '本地'
                  : widget.entry.source.shortName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      Align(
        alignment: Alignment.centerRight,
        child: _hovered
            ? IconButton(
                tooltip: '移除记录',
                onPressed: widget.onRemove,
                visualDensity: VisualDensity.compact,
                iconSize: 17,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                color: scheme.onSurfaceVariant,
                icon: const Icon(Icons.close_rounded),
              )
            : Text(
                formatHistoryTime(widget.entry.playedAt, compact: true),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: subtleColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
      ),
    ];

    final rowContent = SizedBox(
      height: _kTableRowHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kHistoryDesktopHorizontalPadding,
              ),
              child: prism.TableCells(
                columns: widget.columns,
                widths: widget.widths,
                height: _kTableRowHeight - 1,
                inset: _kCellInset,
                cells: cells,
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(
              left: kHistoryDesktopHorizontalPadding + 46,
              right: kHistoryDesktopHorizontalPadding,
            ),
            child: prism.Divider(height: 1),
          ),
        ],
      ),
    );

    final downloadEntry = historyEntryToDownloadEntry(widget.entry);

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (menuContext) => [
        prism.PopupMenuItem(
          label: '立即播放',
          leading: const Icon(Icons.play_arrow_rounded, size: 18),
          executeImmediately: true,
          onPressed: widget.onPlay,
        ),
        prism.PopupMenuItem(
          label: '下一首播放',
          glyph: MusicActionGlyphs.playNext,
          executeImmediately: true,
          onPressed: widget.onAddNext,
        ),
        prism.PopupMenuItem(
          label: '添加到歌单',
          glyph: MusicActionGlyphs.playlistAdd,
          executeImmediately: false,
          onPressed: widget.onAddToPlaylist,
          subItems: buildAddEntriesToPlaylistSubmenuItems(
            context: menuContext,
            ref: ref,
            entriesBuilder: () => [downloadEntry],
          ),
        ),
        prism.PopupMenuItem(
          label: '移除记录',
          glyph: MusicActionGlyphs.trash,
          section: const prism.PopupMenuSection(),
          executeImmediately: true,
          onPressed: widget.onRemove,
          danger: true,
        ),
      ],
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: widget.onPlay,
          child: prism.PressSurface(
            fill: fill,
            shape: prism.AppShape.none,
            look: prism.PressLook.tint,
            showsHover: true,
            onPressed: () {},
            child: rowContent,
          ),
        ),
      ),
    );
  }
}
