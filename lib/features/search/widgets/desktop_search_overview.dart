import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/catalog_result.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/search_category.dart';
import '../../../core/models/search_response.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../shell/shell_bottom_area.dart';
import '../../songs/widgets/song_actions_menu.dart';
import '../search_controller.dart';
import 'desktop_search_cards.dart';
import 'desktop_search_catalog_grid.dart';
import 'desktop_search_header.dart';
import 'desktop_search_shared.dart';
import 'desktop_search_top_match_card.dart';
import 'platform_identity.dart';

/// Search results across songs, artists, albums and playlists.
class DesktopSearchOverview extends ConsumerWidget {
  const DesktopSearchOverview({
    super.key,
    required this.state,
    required this.scrollController,
    required this.playingTrackId,
    required this.onPlayMusic,
    required this.onPlayNextMusic,
    required this.onDownloadMusic,
    required this.onAddToPlaylist,
  });

  final SearchState state;
  final ScrollController scrollController;
  final String? playingTrackId;
  final ValueChanged<MusicInfo> onPlayMusic;
  final ValueChanged<MusicInfo> onPlayNextMusic;
  final ValueChanged<MusicInfo> onDownloadMusic;
  final ValueChanged<MusicInfo> onAddToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final response = state.response;
    if (response == null) return const SizedBox.shrink();

    final songs = response.list.take(6).toList(growable: false);
    final artists =
        response.catalog[SearchCategory.artists] ?? const <CatalogItem>[];
    final albums =
        response.catalog[SearchCategory.albums] ?? const <CatalogItem>[];
    final playlists =
        response.catalog[SearchCategory.playlists] ?? const <CatalogItem>[];
    final topMatch = _resolveTopMatch(state.keyword, response);
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.4);

    return prism.Scrollbar(
      controller: scrollController,
      child: SingleChildScrollView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(
          kDesktopSearchHorizontalPadding,
          16,
          kDesktopSearchHorizontalPadding,
          ShellBottomArea.contentPadding(context, 132),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final splitUpper = width >= 960 * textScale;
            final matchedUpperHeight =
                splitUpper && topMatch != null && songs.length >= 5
                ? 232.0 * textScale
                : null;

            final matchSection = topMatch == null
                ? null
                : DesktopTopMatchSection(
                    match: topMatch,
                    fixedCardHeight: matchedUpperHeight,
                    onPlayMusic: onPlayMusic,
                    onPlayNextMusic: onPlayNextMusic,
                    onDownloadMusic: onDownloadMusic,
                    onAddToPlaylist: onAddToPlaylist,
                  );
            final songsSection = songs.isEmpty
                ? null
                : _OverviewSongsSection(
                    songs: songs,
                    fixedCardHeight: matchedUpperHeight,
                    playingTrackId: playingTrackId,
                    onViewAll: () => ref
                        .read(searchControllerProvider.notifier)
                        .setCategory(SearchCategory.songs),
                    onPlayMusic: onPlayMusic,
                    onPlayNextMusic: onPlayNextMusic,
                    onDownloadMusic: onDownloadMusic,
                    onAddToPlaylist: onAddToPlaylist,
                  );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 24,
              children: [
                if (response.notices.isNotEmpty)
                  DesktopSearchNoticeBanner(
                    notices: response.notices,
                    onRetry: () =>
                        ref.read(searchControllerProvider.notifier).retry(),
                  ),
                if (splitUpper && matchSection != null && songsSection != null)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 16,
                    children: [
                      Expanded(child: matchSection),
                      Expanded(flex: 2, child: songsSection),
                    ],
                  )
                else ...[
                  ?matchSection,
                  ?songsSection,
                ],
                for (final (category, items) in [
                  (SearchCategory.artists, artists),
                  (SearchCategory.albums, albums),
                  (SearchCategory.playlists, playlists),
                ])
                  if (items.isNotEmpty)
                    _HorizontalCatalogShelf(
                      title: category.label,
                      items: items,
                      isArtists: category == SearchCategory.artists,
                      availableWidth: width,
                      textScale: textScale,
                      onMore: () => ref
                          .read(searchControllerProvider.notifier)
                          .setCategory(category),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  DesktopTopMatchTarget? _resolveTopMatch(
    String keyword,
    SearchResponse response,
  ) {
    final clean = keyword.trim().toLowerCase();
    final artists =
        response.catalog[SearchCategory.artists] ?? const <CatalogItem>[];
    for (final artist in artists) {
      final name = artist.summary.name.trim().toLowerCase();
      if (clean.isNotEmpty && (name == clean || name.contains(clean))) {
        return DesktopTopMatchTarget.catalog(artist);
      }
    }
    if (response.list.isNotEmpty) {
      return DesktopTopMatchTarget.song(response.list.first);
    }
    if (artists.isNotEmpty) return DesktopTopMatchTarget.catalog(artists.first);
    final albums =
        response.catalog[SearchCategory.albums] ?? const <CatalogItem>[];
    if (albums.isNotEmpty) return DesktopTopMatchTarget.catalog(albums.first);
    final playlists =
        response.catalog[SearchCategory.playlists] ?? const <CatalogItem>[];
    if (playlists.isNotEmpty) {
      return DesktopTopMatchTarget.catalog(playlists.first);
    }
    return null;
  }
}

class _OverviewSongsSection extends StatelessWidget {
  const _OverviewSongsSection({
    required this.songs,
    this.fixedCardHeight,
    required this.playingTrackId,
    required this.onViewAll,
    required this.onPlayMusic,
    required this.onPlayNextMusic,
    required this.onDownloadMusic,
    required this.onAddToPlaylist,
  });

  final List<MusicInfo> songs;
  final double? fixedCardHeight;
  final String? playingTrackId;
  final VoidCallback onViewAll;
  final ValueChanged<MusicInfo> onPlayMusic;
  final ValueChanged<MusicInfo> onPlayNextMusic;
  final ValueChanged<MusicInfo> onDownloadMusic;
  final ValueChanged<MusicInfo> onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShelfSectionHeader(title: '热门歌曲', onMore: onViewAll),
        const SizedBox(height: 10),
        SizedBox(
          height: fixedCardHeight,
          child: prism.Card(
            inert: true,
            shape: prism.AppShape.lg,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns =
                      constraints.maxWidth >= 580 && songs.length >= 2 ? 2 : 1;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: 4,
                    children: [
                      for (var i = 0; i < songs.length; i += columns)
                        Row(
                          spacing: 16,
                          children: [
                            for (final song in songs.skip(i).take(columns))
                              Expanded(
                                child: _OverviewCompactSongTile(
                                  music: song,
                                  playing: playingTrackId == song.id,
                                  onPlay: () => onPlayMusic(song),
                                  onPlayNext: () => onPlayNextMusic(song),
                                  onDownload: () => onDownloadMusic(song),
                                  onAddToPlaylist: () => onAddToPlaylist(song),
                                ),
                              ),
                            if (columns == 2 && i + 1 == songs.length)
                              const Spacer(),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _OverviewCompactSongTile extends ConsumerStatefulWidget {
  const _OverviewCompactSongTile({
    required this.music,
    required this.playing,
    required this.onPlay,
    required this.onPlayNext,
    required this.onDownload,
    required this.onAddToPlaylist,
  });

  final MusicInfo music;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onPlayNext;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;

  @override
  ConsumerState<_OverviewCompactSongTile> createState() =>
      _OverviewCompactSongTileState();
}

class _OverviewCompactSongTileState
    extends ConsumerState<_OverviewCompactSongTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final task = ref.watch(
      downloadProgressProvider.select(
        (p) => p.latestTaskForMusic(widget.music.id),
      ),
    );
    final artist = widget.music.singer.trim().isEmpty
        ? '未知歌手'
        : widget.music.singer.trim();
    final meta = [
      artist,
      if (widget.music.albumName.trim().isNotEmpty)
        widget.music.albumName.trim(),
    ].join(' · ');

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (menuContext) => SongActionsMenu.onlineItems(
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
      ),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: widget.onPlay,
          child: prism.PressSurface(
            fill: widget.playing
                ? scheme.primary.withValues(alpha: 0.08)
                : Colors.transparent,
            shape: prism.AppShape.md,
            look: prism.PressLook.tint,
            onPressed: () {},
            child: prism.ListRow(
              minHeight: 56,
              minVerticalPadding: 10,
              horizontalTitleGap: 12,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              leading: DesktopSearchTrackCover(
                music: widget.music,
                size: 40,
                showPlayOverlay: _hovered,
                onPlayTap: widget.onPlay,
              ),
              title: Row(
                spacing: 6,
                children: [
                  Flexible(
                    child: Text(
                      widget.music.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: prism.AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(
                            color: widget.playing
                                ? scheme.primary
                                : scheme.onSurface,
                          ),
                    ),
                  ),
                  DesktopQualityChip(
                    quality: widget.music.bestQuality,
                    source: widget.music.source,
                  ),
                ],
              ),
              subtitle: Text(
                '${widget.music.source.shortName} · $meta',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: prism.AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
              trailing: (widget.music.interval ?? '').trim().isEmpty
                  ? null
                  : Text(
                      widget.music.interval!.trim(),
                      style: prism.AppTextStyle.caption1
                          .of(context)
                          .copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HorizontalCatalogShelf extends StatelessWidget {
  const _HorizontalCatalogShelf({
    required this.title,
    required this.items,
    required this.isArtists,
    required this.availableWidth,
    required this.textScale,
    required this.onMore,
  });

  final String title;
  final List<CatalogItem> items;
  final bool isArtists;
  final double availableWidth;
  final double textScale;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    const gap = 16.0;
    final columns = isArtists
        ? DesktopSearchCatalogGrid.artistColumnsForWidth(availableWidth)
        : DesktopSearchCatalogGrid.squareColumnsForWidth(availableWidth);
    final visibleCount = math.min(columns, items.length);
    final cardWidth = (availableWidth - gap * (columns - 1)) / columns;
    final footerHeight = (isArtists ? 68.0 : 74.0) * textScale;
    final cardHeight =
        (isArtists ? cardWidth * 0.82 : cardWidth) + footerHeight;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShelfSectionHeader(title: title, onMore: onMore),
        const SizedBox(height: 10),
        SizedBox(
          height: cardHeight,
          child: Row(
            children: [
              for (var i = 0; i < columns; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                Expanded(
                  child: i < visibleCount
                      ? (isArtists
                            ? DesktopArtistPortraitCard(
                                key: ValueKey(
                                  'overview-artist-${items[i].key}',
                                ),
                                item: items[i],
                              )
                            : DesktopSearchCollectionCard(
                                key: ValueKey(
                                  'overview-catalog-${items[i].key}',
                                ),
                                item: items[i],
                              ))
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ShelfSectionHeader extends StatelessWidget {
  const _ShelfSectionHeader({required this.title, required this.onMore});

  final String title;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Text(
            title,
            style: prism.AppTextStyle.callout
                .of(context, emphasized: true)
                .copyWith(color: scheme.onSurface),
          ),
          const Spacer(),
          prism.TextButton(
            onPressed: onMore,
            style: prism.ButtonStyle.from(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: prism.TapTargetSize.shrinkWrap,
              foregroundColor: scheme.onSurfaceVariant,
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Text('查看全部', style: TextStyle(fontSize: 13)),
                Icon(Icons.chevron_right_rounded, size: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
