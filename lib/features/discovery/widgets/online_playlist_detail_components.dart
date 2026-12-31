import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../../core/models/playlist_summary.dart';
import '../../../core/ui/car_display_layout.dart';
import '../../../core/ui/cover_placeholder.dart';
import '../../../core/ui/cover_radius.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/add_music_to_playlist.dart';
import '../../playlists/widgets/desktop_playlist_layout.dart';
import '../../playlists/widgets/immersive_playlist_chrome.dart';
import '../../playlists/widgets/playlist_wide_layout.dart';
import '../../search/widgets/quality_picker_sheet.dart';
import '../../search/widgets/search_result_tile.dart';
import '../../shell/shell_bottom_area.dart';
import '../discovery_controller.dart';

class OnlinePlaylistTrackTile extends ConsumerStatefulWidget {
  const OnlinePlaylistTrackTile({
    super.key,
    required this.music,
    required this.onPlay,
    required this.batchMode,
    required this.selected,
    required this.onToggleSelected,
    this.batchContextMenuItemsBuilder,
  });

  final MusicInfo music;
  final VoidCallback? onPlay;
  final bool batchMode;
  final bool selected;
  final VoidCallback? onToggleSelected;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  ConsumerState<OnlinePlaylistTrackTile> createState() =>
      _OnlinePlaylistTrackTileState();
}

class _OnlinePlaylistTrackTileState
    extends ConsumerState<OnlinePlaylistTrackTile> {
  late bool _fallbackRequested = _embeddedCover.isEmpty;

  String get _embeddedCover => widget.music.meta.picUrl?.trim() ?? '';

  @override
  void didUpdateWidget(covariant OnlinePlaylistTrackTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.music.id != widget.music.id) {
      _fallbackRequested = _embeddedCover.isEmpty;
    }
  }

  void _requestFallbackCover() {
    if (_fallbackRequested || !mounted) return;
    setState(() => _fallbackRequested = true);
  }

  @override
  Widget build(BuildContext context) {
    final task = ref.watch(
      downloadProgressProvider.select(
        (value) => value.latestTaskForMusic(widget.music.id),
      ),
    );
    final fallback = _fallbackRequested
        ? ref.watch(onlineTrackCoverProvider(OnlineTrackCoverKey(widget.music)))
        : null;
    final resolved = fallback?.asData?.value?.trim() ?? '';
    final coverUrl = resolved.isNotEmpty ? resolved : _embeddedCover;
    return SearchResultTile(
      music: widget.music,
      coverUrl: coverUrl,
      coverLoading: fallback?.isLoading ?? false,
      onCoverError: _requestFallbackCover,
      downloadTask: task,
      batchMode: widget.batchMode,
      selected: widget.selected,
      onToggleSelected: widget.onToggleSelected,
      onDownload: () => showQualityPickerSheet(context, widget.music),
      onAddToPlaylist: () => showAddMusicToPlaylist(context, ref, widget.music),
      onPlay: widget.onPlay ?? () {},
      batchContextMenuItemsBuilder: widget.batchContextMenuItemsBuilder,
    );
  }
}

class OnlinePlaylistDetailError extends StatelessWidget {
  const OnlinePlaylistDetailError({
    super.key,
    required this.summary,
    required this.source,
    required this.playlistId,
    required this.kind,
    required this.message,
    required this.metadata,
    required this.artworkCacheKey,
    required this.onRetry,
    required this.carPadModeEnabled,
  });

  final PlaylistSummary? summary;
  final MusicSource source;
  final String playlistId;
  final OnlineCollectionKind kind;
  final String message;
  final String metadata;
  final String artworkCacheKey;
  final VoidCallback onRetry;
  final bool carPadModeEnabled;

  @override
  Widget build(BuildContext context) {
    final item = summary;
    final artworkProvider = networkPlaylistArtworkProvider(
      item?.coverUrl,
      size: discoveryPlaylistArtworkSize,
    );
    final isDesktop = isDesktopPlaylistDetailPlatform;
    final wide =
        !isDesktop &&
        playlistDetailUsesWideLayout(
          context,
          carPadModeEnabled: carPadModeEnabled,
        );
    final detailLabel = '${kind.label}详情';
    final title = item?.name ?? detailLabel;
    final colors = Theme.of(context).colorScheme;
    final errorContent = Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          28,
          24,
          28,
          ShellBottomArea.contentPadding(context, 140),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 44),
            const SizedBox(height: 14),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 14),
            prism.IconButton.filled(
              style: prism.ButtonStyle.from(
                backgroundColor: colors.secondaryContainer,
                foregroundColor: colors.onSecondaryContainer,
              ),
              tooltip: '重试',
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
      ),
    );
    return PlaylistArtworkTheme(
      artworkProvider: artworkProvider,
      cacheKey: artworkCacheKey,
      immersiveStatusBar: !wide && !isDesktop,
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return Scaffold(
            backgroundColor: scheme.surface,
            body: isDesktop
                ? DesktopPlaylistHeroScaffold(
                    title: title,
                    kindLabel: kind.label,
                    metadata: metadata,
                    description: item?.description,
                    artworkProvider: artworkProvider,
                    artworkHeroTag: onlinePlaylistArtworkHeroTag(
                      source,
                      playlistId,
                      kind: kind,
                    ),
                    tracksHeading: '歌曲',
                    showTableHeader: false,
                    bodySlivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: errorContent,
                      ),
                    ],
                  )
                : wide
                ? PlaylistWideBody(
                    topBar: ImmersivePlaylistTopBar(
                      title: title,
                      onImage: false,
                    ),
                    infoPane: PlaylistWideInfoPane(
                      artworkProvider: artworkProvider,
                      scrollStorageId: (
                        source: source,
                        id: playlistId,
                        kind: kind,
                      ),
                      persistScrollOrigin: false,
                      artworkHeroTag: onlinePlaylistArtworkHeroTag(
                        source,
                        playlistId,
                        kind: kind,
                      ),
                      title: title,
                      metadata: metadata,
                      description: item?.description,
                    ),
                    right: errorContent,
                  )
                : ScrollingImmersivePlaylistBody(
                    title: item?.name.trim() ?? '',
                    scrollStorageId: (
                      source: source,
                      id: playlistId,
                      kind: kind,
                    ),
                    persistScrollOrigin: false,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      slivers: [
                        SliverToBoxAdapter(
                          child: ImmersivePlaylistHeader(
                            artworkProvider: artworkProvider,
                            artworkHeroTag: onlinePlaylistArtworkHeroTag(
                              source,
                              playlistId,
                              kind: kind,
                            ),
                            topBar: const ImmersivePlaylistTopBar(title: ''),
                            showTopBar: false,
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: PlaylistDetailInfo(
                            title: title,
                            metadata: metadata,
                            description: item?.description,
                          ),
                        ),
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: errorContent,
                        ),
                      ],
                    ),
                  ),
          );
        },
      ),
    );
  }
}

class OnlinePlaylistTracksHeading extends StatelessWidget {
  const OnlinePlaylistTracksHeading({
    super.key,
    this.count,
    this.total,
    this.title = '歌曲',
    this.onBatch,
  });

  final String title;
  final int? count;
  final int? total;
  final VoidCallback? onBatch;

  String get _label {
    final loaded = count;
    final all = total;
    if (loaded == null) return title;
    if (all != null && all > loaded) return '$title  $loaded/$all';
    return '$title  $loaded';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: CarDisplayLayout.contentConstraints(
            context,
            maxWidth: 900,
          ),
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _label,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                if (onBatch != null)
                  prism.IconButton(
                    tooltip: '批量操作',
                    onPressed: onBatch,
                    style: prism.ButtonStyle.from(
                      foregroundColor: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant,
                    ),
                    icon: const Icon(Icons.checklist_rounded, size: 21),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class OnlinePlaylistLoadMoreIndicator extends StatelessWidget {
  const OnlinePlaylistLoadMoreIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        ShellBottomArea.contentPadding(context, 156),
      ),
      child: const Center(
        child: SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      ),
    );
  }
}

class OnlinePlaylistLoadMoreError extends StatelessWidget {
  const OnlinePlaylistLoadMoreError({
    super.key,
    required this.message,
    required this.onRetry,
  });
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        ShellBottomArea.contentPadding(context, 156),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: CarDisplayLayout.contentConstraints(
            context,
            maxWidth: 900,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 8),
              prism.IconButton.filled(
                style: prism.ButtonStyle.from(
                  backgroundColor: scheme.secondaryContainer,
                  foregroundColor: scheme.onSecondaryContainer,
                ),
                tooltip: '重试',
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class OnlinePlaylistTrackSkeleton extends StatelessWidget {
  const OnlinePlaylistTrackSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 与数据态的 SearchResultTile 行保持同宽同高（900 限宽居中、行高 62、
    // 封面 44），loading → data 切换不跳动。
    return Center(
      child: ConstrainedBox(
        constraints: CarDisplayLayout.contentConstraints(
          context,
          maxWidth: 900,
        ),
        child: SizedBox(
          key: const ValueKey('detail-track-skeleton'),
          height: 62,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 2, 2),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.all(
                    Radius.circular(CoverRadius.track(mobile: 8)),
                  ),
                  child: const SizedBox.square(
                    dimension: 44,
                    child: CoverLoadingSkeleton(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FractionallySizedBox(
                        widthFactor: 0.58,
                        child: Container(
                          height: 12,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                      const SizedBox(height: 9),
                      FractionallySizedBox(
                        widthFactor: 0.36,
                        child: Container(
                          height: 9,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 44),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

