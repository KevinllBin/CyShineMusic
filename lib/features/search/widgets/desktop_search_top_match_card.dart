import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/catalog_result.dart';
import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../../core/models/search_category.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../discovery/discovery_controller.dart';
import '../../discovery/widgets/discovery_quick_play.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../shell/shell_bottom_area.dart';
import '../../songs/widgets/song_actions_menu.dart';
import 'desktop_search_shared.dart';
import 'platform_identity.dart';

class DesktopTopMatchTarget {
  const DesktopTopMatchTarget.song(MusicInfo this.song) : catalog = null;
  const DesktopTopMatchTarget.catalog(CatalogItem this.catalog) : song = null;

  final MusicInfo? song;
  final CatalogItem? catalog;
}

class DesktopTopMatchSection extends ConsumerStatefulWidget {
  const DesktopTopMatchSection({
    super.key,
    required this.match,
    this.fixedCardHeight,
    required this.onPlayMusic,
    required this.onPlayNextMusic,
    required this.onDownloadMusic,
    required this.onAddToPlaylist,
  });

  final DesktopTopMatchTarget match;
  final double? fixedCardHeight;
  final ValueChanged<MusicInfo> onPlayMusic;
  final ValueChanged<MusicInfo> onPlayNextMusic;
  final ValueChanged<MusicInfo> onDownloadMusic;
  final ValueChanged<MusicInfo> onAddToPlaylist;

  @override
  ConsumerState<DesktopTopMatchSection> createState() =>
      _DesktopTopMatchSectionState();
}

class _DesktopTopMatchSectionState
    extends ConsumerState<DesktopTopMatchSection> {
  bool _playingCollection = false;

  Future<void> _playCatalogCollection(CatalogItem item) async {
    if (_playingCollection) return;
    final kind = switch (item.category) {
      SearchCategory.artists => OnlineCollectionKind.artist,
      SearchCategory.albums => OnlineCollectionKind.album,
      _ => OnlineCollectionKind.playlist,
    };
    setState(() => _playingCollection = true);
    try {
      await playOnlineCollectionFromDiscovery(
        context,
        ref,
        source: item.summary.source,
        id: item.summary.id,
        kind: kind,
      );
    } finally {
      if (mounted) setState(() => _playingCollection = false);
    }
  }

  void _openCatalogDetail(CatalogItem item, Color surfaceColor) {
    final summary = item.summary;
    final segment = switch (item.category) {
      SearchCategory.artists => 'artists',
      SearchCategory.albums => 'albums',
      _ => 'playlists',
    };
    context.push(
      '/discover/$segment/${summary.source.code}/${Uri.encodeComponent(summary.id)}',
      extra: ContainerTransformExtra(
        summary,
        origin: ContainerTransformOrigin.capture(
          context,
          borderRadius: prism.AppRadius.lg,
          color: surfaceColor,
          revealPadding: ShellBottomArea.revealPaddingOf(context),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final song = widget.match.song;
    final catalog = widget.match.catalog;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 28,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '最佳匹配',
              style: prism.AppTextStyle.callout
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.onSurface),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: widget.fixedCardHeight,
          child: song != null
              ? _buildSongHero(context, song, scheme)
              : _buildCatalogHero(context, catalog!, scheme),
        ),
      ],
    );
  }

  Widget _buildSongHero(
    BuildContext context,
    MusicInfo song,
    ColorScheme scheme,
  ) {
    final subtitle = [
      song.singer.trim().isEmpty ? '未知歌手' : song.singer.trim(),
      if (song.albumName.trim().isNotEmpty) song.albumName.trim(),
      if ((song.interval ?? '').trim().isNotEmpty) song.interval!.trim(),
    ].join(' · ');

    final task = ref.watch(
      downloadProgressProvider.select((p) => p.latestTaskForMusic(song.id)),
    );

    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: (menuContext) => SongActionsMenu.onlineItems(
        onPlay: () => widget.onPlayMusic(song),
        onAddNext: () => widget.onPlayNextMusic(song),
        onDownload: () => widget.onDownloadMusic(song),
        onAddToPlaylist: () => widget.onAddToPlaylist(song),
        addToPlaylistSubItems: buildAddMusicsToPlaylistSubmenuItems(
          context: menuContext,
          ref: ref,
          musicsBuilder: () => [song],
        ),
        downloadTask: task,
      ),
      child: prism.Card(
        key: const ValueKey('desktop-search-top-match-card'),
        shape: prism.AppShape.lg,
        inert: true,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DesktopSearchTrackCover(
                        music: song,
                        size: 80,
                        borderRadius: 14,
                        onPlayTap: () => widget.onPlayMusic(song),
                      ),
                      const Spacer(),
                      _TopMatchSourcePill(
                        label: '歌曲 · ${song.source.shortName}',
                        source: song.source,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          song.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DesktopQualityChip(
                        quality: song.bestQuality,
                        source: song.source,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              prism.FilledButton.icon(
                onPressed: () => widget.onPlayMusic(song),
                style: prism.ButtonStyle.from(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('立即播放', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCatalogHero(
    BuildContext context,
    CatalogItem item,
    ColorScheme scheme,
  ) {
    final summary = item.summary;
    final isArtist = item.category == SearchCategory.artists;
    final kind = switch (item.category) {
      SearchCategory.artists => OnlineCollectionKind.artist,
      SearchCategory.albums => OnlineCollectionKind.album,
      _ => OnlineCollectionKind.playlist,
    };
    final imageUrl = CoverImageSource.normalizeUrl(summary.coverUrl, size: 260);
    final radius = BorderRadius.circular(isArtist ? 999 : 14);
    final fallback = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Icon(
        isArtist ? Icons.person_rounded : Icons.album_rounded,
        size: 32,
        color: scheme.onSurfaceVariant,
      ),
    );

    final cardColor = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );
    return prism.Card(
      key: const ValueKey('desktop-search-top-match-card'),
      shape: prism.AppShape.lg,
      onPressed: () => _openCatalogDetail(item, cardColor),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox.square(
                      dimension: 80,
                      child: SpringArtworkHero(
                        tag: onlinePlaylistArtworkHeroTag(
                          summary.source,
                          summary.id,
                          kind: kind,
                        ),
                        child: HeroArtworkShape(
                          borderRadius: radius,
                          child: imageUrl == null || imageUrl.isEmpty
                              ? fallback
                              : CachedNetworkImage(
                                  imageUrl: imageUrl,
                                  httpHeaders: CoverImageSource.headersFor(
                                    imageUrl,
                                  ),
                                  fit: BoxFit.cover,
                                  memCacheWidth: 260,
                                  placeholder: (_, _) => fallback,
                                  errorWidget: (_, _, _) => fallback,
                                ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    _TopMatchSourcePill(
                      label:
                          '${item.category.label} · ${summary.source.shortName}',
                      source: summary.source,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  summary.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: scheme.onSurface,
                  ),
                ),
                if (item.subtitle.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.subtitle.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: prism.AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                prism.FilledButton.icon(
                  onPressed: _playingCollection
                      ? null
                      : () => unawaited(_playCatalogCollection(item)),
                  style: prism.ButtonStyle.from(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    tapTargetSize: prism.TapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                  ),
                  icon: _playingCollection
                      ? prism.ActivityIndicator(
                          size: 16,
                          color: scheme.onPrimary,
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    isArtist ? '播放热门单曲' : '立即播放',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                prism.FilledButton(
                  onPressed: () => _openCatalogDetail(item, cardColor),
                  style: prism.ButtonStyle.from(
                    foregroundColor: scheme.onSecondaryContainer,
                    backgroundColor: scheme.secondaryContainer,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: prism.TapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('查看详情', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TopMatchSourcePill extends StatelessWidget {
  const _TopMatchSourcePill({required this.label, required this.source});

  final String label;
  final MusicSource source;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return prism.Surface(
      color: prism.SurfaceLevel.block.colorOf(
        prism.Theme.of(context).colorScheme,
      ),
      shape: prism.AppShape.full,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 13,
              child: FittedBox(child: MusicPlatformIcon(source: source)),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
