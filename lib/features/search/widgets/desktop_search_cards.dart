import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/catalog_result.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../../core/models/search_category.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../../theme/app_motion.dart';
import '../../discovery/discovery_controller.dart';
import '../../discovery/widgets/discovery_playlist_cover.dart';
import '../../discovery/widgets/discovery_quick_play.dart';
import '../../discovery/widgets/playlist_preview_dialog.dart';
import '../../shell/shell_bottom_area.dart';

/// Circular portrait card for an artist result on Windows desktop.
class DesktopArtistPortraitCard extends StatefulWidget {
  const DesktopArtistPortraitCard({super.key, required this.item});

  final CatalogItem item;

  @override
  State<DesktopArtistPortraitCard> createState() =>
      _DesktopArtistPortraitCardState();
}

class _DesktopArtistPortraitCardState extends State<DesktopArtistPortraitCard> {
  bool _hovered = false;

  void _openArtist(Color surfaceColor) {
    final summary = widget.item.summary;
    context.push(
      '/discover/artists/${summary.source.code}/${Uri.encodeComponent(summary.id)}',
      extra: ContainerTransformExtra(
        summary,
        origin: ContainerTransformOrigin.capture(
          context,
          borderRadius: prism.AppRadius.md,
          color: surfaceColor,
          revealPadding: ShellBottomArea.revealPaddingOf(context),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.item.summary;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final cardBg = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );
    final imageUrl = CoverImageSource.normalizeUrl(summary.coverUrl, size: 280);
    final fallback = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.person_rounded,
          size: 34,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: prism.Card(
        shape: prism.AppShape.md,
        onPressed: () => _openArtist(cardBg),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: AnimatedScale(
                      scale: _hovered ? 1.045 : 1.0,
                      duration: AppMotion.medium,
                      curve: AppMotion.emphasized,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: isDark ? 0.34 : 0.10,
                              ),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: SpringArtworkHero(
                          tag: onlinePlaylistArtworkHeroTag(
                            summary.source,
                            summary.id,
                            kind: OnlineCollectionKind.artist,
                          ),
                          child: HeroArtworkShape(
                            borderRadius: BorderRadius.circular(999),
                            child: imageUrl == null || imageUrl.isEmpty
                                ? fallback
                                : CachedNetworkImage(
                                    imageUrl: imageUrl,
                                    httpHeaders: CoverImageSource.headersFor(
                                      imageUrl,
                                    ),
                                    fit: BoxFit.cover,
                                    memCacheWidth: 280,
                                    placeholder: (_, _) => fallback,
                                    errorWidget: (_, _, _) => fallback,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                summary.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                [
                  summary.source.label,
                  widget.item.subtitle,
                ].where((s) => s.trim().isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Uniform 1:1 square desktop card for Album and Playlist search results,
/// supporting hover quick-play, platform badge, and right-click track preview.
class DesktopSearchCollectionCard extends ConsumerStatefulWidget {
  const DesktopSearchCollectionCard({super.key, required this.item});

  final CatalogItem item;

  @override
  ConsumerState<DesktopSearchCollectionCard> createState() =>
      _DesktopSearchCollectionCardState();
}

class _DesktopSearchCollectionCardState
    extends ConsumerState<DesktopSearchCollectionCard> {
  bool _hovered = false;
  bool _playing = false;

  OnlineCollectionKind get _kind =>
      widget.item.category == SearchCategory.albums
      ? OnlineCollectionKind.album
      : OnlineCollectionKind.playlist;

  ContainerTransformOrigin? _captureOrigin(Color surfaceColor) =>
      ContainerTransformOrigin.capture(
        context,
        borderRadius: prism.AppRadius.md,
        color: surfaceColor,
        revealPadding: ShellBottomArea.revealPaddingOf(context),
      );

  void _openDetail(Color surfaceColor) {
    final summary = widget.item.summary;
    final segment = _kind == OnlineCollectionKind.album
        ? 'albums'
        : 'playlists';
    context.push(
      '/discover/$segment/${summary.source.code}/${Uri.encodeComponent(summary.id)}',
      extra: ContainerTransformExtra(
        summary,
        origin: _captureOrigin(surfaceColor),
      ),
    );
  }

  void _openPreview(Color surfaceColor) {
    if (_kind != OnlineCollectionKind.playlist) return;
    final origin = _captureOrigin(surfaceColor);
    showAppDialog<void>(
      context: context,
      builder: (_) =>
          PlaylistPreviewDialog(summary: widget.item.summary, origin: origin),
    );
  }

  Future<void> _handleQuickPlay() async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      await playOnlineCollectionFromDiscovery(
        context,
        ref,
        source: widget.item.summary.source,
        id: widget.item.summary.id,
        kind: _kind,
      );
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.item.summary;
    final scheme = Theme.of(context).colorScheme;
    const topCoverRadius = BorderRadius.vertical(
      top: Radius.circular(prism.AppCorner.md),
    );
    final cardBg = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );
    final showOverlay = _hovered || _playing;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTap: _kind == OnlineCollectionKind.playlist
            ? () => _openPreview(cardBg)
            : null,
        child: prism.Card(
          shape: prism.AppShape.md,
          onPressed: () => _openDetail(cardBg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: topCoverRadius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: _hovered ? 1.045 : 1.0,
                        duration: AppMotion.medium,
                        curve: AppMotion.emphasized,
                        child: SpringArtworkHero(
                          tag: onlinePlaylistArtworkHeroTag(
                            summary.source,
                            summary.id,
                            kind: _kind,
                          ),
                          child: HeroArtworkShape(
                            borderRadius: topCoverRadius,
                            child: DiscoveryPlaylistCover(
                              url: summary.coverUrl,
                              size: 36,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: IgnorePointer(
                          child: prism.TonalChip(
                            label: summary.source.label,
                            color: Colors.black.withValues(alpha: 0.54),
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: AnimatedOpacity(
                          opacity: showOverlay ? 1 : 0,
                          duration: AppMotion.short,
                          child: IgnorePointer(
                            ignoring: !showOverlay,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  stops: const [0.5, 1.0],
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.46),
                                  ],
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(9),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (_kind == OnlineCollectionKind.playlist)
                                      prism.IconButton.filled(
                                        tooltip: '预览曲目',
                                        onPressed: () => _openPreview(cardBg),
                                        style: prism.ButtonStyle.from(
                                          backgroundColor: Colors.black
                                              .withValues(alpha: 0.56),
                                          foregroundColor: Colors.white,
                                          fixedSize: const Size.square(32),
                                          minimumSize: Size.zero,
                                          padding: EdgeInsets.zero,
                                          tapTargetSize:
                                              prism.TapTargetSize.shrinkWrap,
                                        ),
                                        icon: const Icon(
                                          Icons.format_list_bulleted_rounded,
                                          size: 16,
                                        ),
                                      ),
                                    const Spacer(),
                                    prism.IconButton.filled(
                                      tooltip:
                                          _kind == OnlineCollectionKind.album
                                          ? '播放专辑'
                                          : '播放歌单',
                                      onPressed: () =>
                                          unawaited(_handleQuickPlay()),
                                      style: prism.ButtonStyle.from(
                                        backgroundColor: scheme.primary,
                                        foregroundColor: scheme.onPrimary,
                                        fixedSize: const Size.square(36),
                                        minimumSize: Size.zero,
                                        padding: EdgeInsets.zero,
                                        tapTargetSize:
                                            prism.TapTargetSize.shrinkWrap,
                                      ),
                                      icon: _playing
                                          ? prism.ActivityIndicator(
                                              size: 16,
                                              color: scheme.onPrimary,
                                            )
                                          : const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 20,
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          summary.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.28,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.item.subtitle.trim().isNotEmpty
                            ? widget.item.subtitle.trim()
                            : summary.creator?.trim().isNotEmpty == true
                            ? summary.creator!.trim()
                            : '${summary.source.label}${_kind.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
