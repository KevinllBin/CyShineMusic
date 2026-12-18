import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/music_info.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../shell/shell_bottom_area.dart';
import '../../songs/widgets/song_actions_menu.dart';
import '../search_controller.dart';
import 'desktop_search_catalog_grid.dart';
import 'desktop_search_header.dart';
import 'desktop_search_shared.dart';
import 'platform_identity.dart';

const double _kTableHeaderHeight = 36;
const double _kTableRowHeight = 58;
const double _kCellInset = 8;

/// Resizable multi-column PrismUI desktop song search table:
/// `# | 标题 (+音质) | 歌手 (点击反搜) | 专辑 | 平台 | 时长`.
class DesktopSearchSongTable extends ConsumerStatefulWidget {
  const DesktopSearchSongTable({
    super.key,
    required this.state,
    required this.scrollController,
    required this.playingTrackId,
    required this.batchMode,
    required this.selectedKeys,
    required this.trackKeyOf,
    required this.onToggleSelect,
    required this.onPlayMusic,
    required this.onPlayNextMusic,
    required this.onDownloadMusic,
    required this.onAddToPlaylist,
    required this.onSearchArtist,
    this.batchContextMenuItemsBuilder,
  });

  final SearchState state;
  final ScrollController scrollController;
  final String? playingTrackId;
  final bool batchMode;
  final Set<String> selectedKeys;
  final String Function(MusicInfo) trackKeyOf;
  final ValueChanged<MusicInfo> onToggleSelect;
  final ValueChanged<MusicInfo> onPlayMusic;
  final ValueChanged<MusicInfo> onPlayNextMusic;
  final ValueChanged<MusicInfo> onDownloadMusic;
  final ValueChanged<MusicInfo> onAddToPlaylist;
  final ValueChanged<String> onSearchArtist;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  ConsumerState<DesktopSearchSongTable> createState() =>
      _DesktopSearchSongTableState();
}

class _DesktopSearchSongTableState
    extends ConsumerState<DesktopSearchSongTable> {
  Map<String, double> _columnOverrides = const {};

  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScroll);
    _scheduleFillCheck();
  }

  @override
  void didUpdateWidget(covariant DesktopSearchSongTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScroll);
      widget.scrollController.addListener(_onScroll);
    }
    if (oldWidget.state.response != widget.state.response) {
      _scheduleFillCheck();
    }
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_onScroll);
    super.dispose();
  }

  void _scheduleFillCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  }

  void _onScroll() => _maybeLoadMore();

  void _maybeLoadMore() {
    if (!mounted ||
        !widget.state.canLoadMore ||
        !widget.scrollController.hasClients ||
        widget.scrollController.position.extentAfter > 640) {
      return;
    }
    unawaited(ref.read(searchControllerProvider.notifier).loadMore());
  }

  List<prism.TableColumn> _columnsForWidth(double width) {
    final showArtist = width >= 660;
    final showAlbum = width >= 900;
    return <prism.TableColumn>[
      const prism.TableColumn('rank', '#', width: 46, resizable: false),
      const prism.TableColumn('title', '标题', flex: 28, resizable: true),
      if (showArtist)
        const prism.TableColumn('artist', '歌手', flex: 15, resizable: true),
      if (showAlbum)
        const prism.TableColumn('album', '专辑', flex: 17, resizable: true),
      const prism.TableColumn('platform', '平台', width: 88, resizable: false),
      const prism.TableColumn(
        'duration',
        '时长',
        width: 96,
        end: true,
        resizable: false,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final songs = widget.state.response?.list ?? const <MusicInfo>[];
    final notices = widget.state.response?.notices ?? const <String>[];

    return LayoutBuilder(
      builder: (context, constraints) {
        final innerWidth =
            (constraints.maxWidth - kDesktopSearchHorizontalPadding * 2).clamp(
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

        return prism.Scrollbar(
          controller: widget.scrollController,
          child: CustomScrollView(
            key: const ValueKey('desktop-search-song-table'),
            controller: widget.scrollController,
            physics: const AlwaysScrollableScrollPhysics(
              parent: ClampingScrollPhysics(),
            ),
            slivers: [
              if (notices.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    kDesktopSearchHorizontalPadding,
                    10,
                    kDesktopSearchHorizontalPadding,
                    4,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: DesktopSearchNoticeBanner(
                      notices: notices,
                      onRetry: () =>
                          ref.read(searchControllerProvider.notifier).retry(),
                    ),
                  ),
                ),
              SliverPersistentHeader(
                pinned: true,
                delegate: _StickyTableHeaderDelegate(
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
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  final key = widget.trackKeyOf(song);
                  return _DesktopSearchSongRow(
                    key: ValueKey('desktop-search-song-$key'),
                    rank: index + 1,
                    music: song,
                    columns: columns,
                    widths: widths,
                    showArtistColumn: showArtist,
                    showAlbumColumn: showAlbum,
                    playing: widget.playingTrackId == song.id,
                    batchMode: widget.batchMode,
                    selected: widget.selectedKeys.contains(key),
                    onToggleSelect: () => widget.onToggleSelect(song),
                    onPlay: () => widget.onPlayMusic(song),
                    onPlayNext: () => widget.onPlayNextMusic(song),
                    onDownload: () => widget.onDownloadMusic(song),
                    onAddToPlaylist: () => widget.onAddToPlaylist(song),
                    onSearchArtist: widget.onSearchArtist,
                    batchContextMenuItemsBuilder:
                        widget.batchContextMenuItemsBuilder,
                  );
                },
              ),
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: ShellBottomArea.contentPadding(context, 128),
                ),
                sliver: SliverToBoxAdapter(
                  child: DesktopSearchLoadMoreFooter(state: widget.state),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StickyTableHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _StickyTableHeaderDelegate({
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
          horizontal: kDesktopSearchHorizontalPadding,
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
  bool shouldRebuild(covariant _StickyTableHeaderDelegate oldDelegate) =>
      oldDelegate.columns != columns ||
      oldDelegate.widths != widths ||
      oldDelegate.backgroundColor != backgroundColor;
}

class _DesktopSearchSongRow extends ConsumerStatefulWidget {
  const _DesktopSearchSongRow({
    super.key,
    required this.rank,
    required this.music,
    required this.columns,
    required this.widths,
    required this.showArtistColumn,
    required this.showAlbumColumn,
    required this.playing,
    required this.batchMode,
    required this.selected,
    required this.onToggleSelect,
    required this.onPlay,
    required this.onPlayNext,
    required this.onDownload,
    required this.onAddToPlaylist,
    required this.onSearchArtist,
    this.batchContextMenuItemsBuilder,
  });

  final int rank;
  final MusicInfo music;
  final List<prism.TableColumn> columns;
  final List<double> widths;
  final bool showArtistColumn;
  final bool showAlbumColumn;
  final bool playing;
  final bool batchMode;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onPlay;
  final VoidCallback onPlayNext;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;
  final ValueChanged<String> onSearchArtist;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  ConsumerState<_DesktopSearchSongRow> createState() =>
      _DesktopSearchSongRowState();
}

class _DesktopSearchSongRowState extends ConsumerState<_DesktopSearchSongRow> {
  bool _hovered = false;
  bool _artistHovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final task = ref.watch(
      downloadProgressProvider.select(
        (p) => p.latestTaskForMusic(widget.music.id),
      ),
    );
    final downloading = task?.isBusy == true;
    final done = task?.stage == DownloadStage.done;
    final failed = task?.stage == DownloadStage.failed;

    final Color fill;
    if (widget.batchMode && widget.selected) {
      fill = scheme.primary.withValues(alpha: isDark ? 0.16 : 0.08);
    } else if (widget.playing) {
      fill = scheme.primary.withValues(alpha: isDark ? 0.12 : 0.06);
    } else if (failed) {
      fill = scheme.errorContainer.withValues(alpha: 0.16);
    } else if (done) {
      fill = scheme.primaryContainer.withValues(alpha: 0.14);
    } else {
      fill = Colors.transparent;
    }

    final artist = widget.music.singer.trim().isEmpty
        ? '未知歌手'
        : widget.music.singer.trim();
    final album = widget.music.albumName.trim().isEmpty
        ? '—'
        : widget.music.albumName.trim();
    final duration = (widget.music.interval ?? '').trim();
    final subtleColor = scheme.onSurfaceVariant.withValues(alpha: 0.72);
    final mutedColor = widget.playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;

    final cells = <Widget>[
      Center(
        child: _buildLeadingCell(scheme: scheme, subtleColor: subtleColor),
      ),
      Row(
        children: [
          DesktopSearchTrackCover(
            music: widget.music,
            size: 42,
            showPlayOverlay: _hovered && !widget.batchMode,
            onPlayTap: widget.batchMode ? null : widget.onPlay,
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
                        widget.music.name,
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
                    const SizedBox(width: 6),
                    DesktopQualityChip(
                      quality: widget.music.bestQuality,
                      source: widget.music.source,
                    ),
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
        MouseRegion(
          cursor: !widget.batchMode && widget.music.singer.trim().isNotEmpty
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          onEnter: (_) => setState(() => _artistHovered = true),
          onExit: (_) => setState(() => _artistHovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: !widget.batchMode && widget.music.singer.trim().isNotEmpty
                ? () => widget.onSearchArtist(artist)
                : null,
            child: Text(
              artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: _artistHovered && !widget.batchMode
                    ? scheme.primary
                    : mutedColor,
                decoration: _artistHovered && !widget.batchMode
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationColor: scheme.primary,
              ),
            ),
          ),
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
          SizedBox.square(
            dimension: 15,
            child: FittedBox(
              child: MusicPlatformIcon(source: widget.music.source),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              widget.music.source.shortName,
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
      _buildTrailingCell(
        scheme: scheme,
        subtleColor: subtleColor,
        duration: duration,
        downloading: downloading,
        done: done,
        task: task,
      ),
    ];

    final rowContent = SizedBox(
      height: _kTableRowHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kDesktopSearchHorizontalPadding,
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
              left: kDesktopSearchHorizontalPadding + 46,
              right: kDesktopSearchHorizontalPadding,
            ),
            child: prism.Divider(height: 1),
          ),
        ],
      ),
    );

    final surface = prism.PressSurface(
      fill: fill,
      shape: prism.AppShape.none,
      look: prism.PressLook.tint,
      selected: widget.batchMode && widget.selected,
      showsHover: true,
      onPressed: widget.batchMode ? widget.onToggleSelect : () {},
      child: rowContent,
    );

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (menuContext) {
        if (widget.batchMode && widget.batchContextMenuItemsBuilder != null) {
          return widget.batchContextMenuItemsBuilder!(menuContext);
        }
        return SongActionsMenu.onlineItems(
          onPlay: widget.onPlay,
          onAddNext: widget.onPlayNext,
          onDownload: widget.onDownload,
          onAddToPlaylist: widget.onAddToPlaylist,
          addToPlaylistSubItems: buildAddMusicsToPlaylistSubmenuItems(
            context: menuContext,
            ref: ref,
            musicsBuilder: () => [widget.music],
          ),
          downloadTask: task,
        );
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: widget.batchMode ? null : widget.onPlay,
          child: surface,
        ),
      ),
    );
  }

  Widget _buildLeadingCell({
    required ColorScheme scheme,
    required Color subtleColor,
  }) {
    if (widget.batchMode) {
      return prism.Checkbox(
        value: widget.selected,
        isCircle: true,
        onChanged: (_) => widget.onToggleSelect(),
      );
    }
    if (widget.playing) {
      return Icon(Icons.graphic_eq_rounded, size: 18, color: scheme.primary);
    }
    return Text(
      widget.rank.toString().padLeft(2, '0'),
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: subtleColor,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _buildTrailingCell({
    required ColorScheme scheme,
    required Color subtleColor,
    required String duration,
    required bool downloading,
    required bool done,
    required DownloadTask? task,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (downloading) ...[
          SizedBox(
            width: 36,
            child: prism.LinearProgressIndicator(value: task?.fraction),
          ),
          const SizedBox(width: 8),
        ] else if (done) ...[
          Icon(Icons.download_done_rounded, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
        ],
        Text(
          duration.isEmpty ? '—' : duration,
          maxLines: 1,
          style: TextStyle(
            fontSize: 12,
            color: subtleColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
