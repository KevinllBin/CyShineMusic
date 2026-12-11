import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/music_info.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/cover_placeholder.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/add_music_to_playlist.dart';
import '../../playlists/widgets/desktop_playlist_track_row.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../search/widgets/quality_picker_sheet.dart';
import '../../songs/widgets/song_actions_menu.dart';
import '../discovery_controller.dart';

/// Desktop multi-column row for online playlist / leaderboard / album / artist
/// tracks, reusing the same lazy cover fallback and download progress tracking
/// as the mobile tile.
class DesktopOnlinePlaylistTrackRow extends ConsumerStatefulWidget {
  const DesktopOnlinePlaylistTrackRow({
    super.key,
    required this.rank,
    required this.music,
    required this.onPlay,
    required this.batchMode,
    required this.selected,
    required this.onToggleSelected,
    this.onPlayNext,
    this.highlightTopRanks = false,
    this.playing = false,
    this.playingActive = false,
    this.batchContextMenuItemsBuilder,
  });

  final int rank;
  final MusicInfo music;
  final VoidCallback? onPlay;
  final VoidCallback? onPlayNext;
  final bool batchMode;
  final bool selected;
  final VoidCallback? onToggleSelected;
  final bool highlightTopRanks;
  final bool playing;
  final bool playingActive;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  ConsumerState<DesktopOnlinePlaylistTrackRow> createState() =>
      _DesktopOnlinePlaylistTrackRowState();
}

class _DesktopOnlinePlaylistTrackRowState
    extends ConsumerState<DesktopOnlinePlaylistTrackRow> {
  late bool _fallbackRequested = _embeddedCover.isEmpty;

  String get _embeddedCover => widget.music.meta.picUrl?.trim() ?? '';

  @override
  void didUpdateWidget(covariant DesktopOnlinePlaylistTrackRow oldWidget) {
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
    final rawUrl = resolved.isNotEmpty ? resolved : _embeddedCover;
    final normalizedUrl = CoverImageSource.normalizeUrl(rawUrl, size: 180);
    final coverLoading = fallback?.isLoading ?? false;

    final cover = _buildCover(normalizedUrl, loading: coverLoading);
    void onDownload() => showQualityPickerSheet(context, widget.music);
    void onAddToPlaylist() =>
        showAddMusicToPlaylist(context, ref, widget.music);

    return DesktopPlaylistTrackRow(
      rank: widget.rank,
      cover: cover,
      title: widget.music.name,
      artist: widget.music.singer,
      album: widget.music.albumName,
      sourceBadge: widget.music.source.label,
      duration: widget.music.interval,
      highlightTopRanks: widget.highlightTopRanks,
      playing: widget.playing,
      playingActive: widget.playingActive,
      batchMode: widget.batchMode,
      selected: widget.selected,
      selectionEnabled: widget.onToggleSelected != null,
      downloadTask: task,
      onPlay: widget.onPlay,
      onToggleSelected: widget.onToggleSelected,
      contextMenuItemsBuilder: (menuContext) {
        if (widget.batchMode && widget.batchContextMenuItemsBuilder != null) {
          return widget.batchContextMenuItemsBuilder!(menuContext);
        }
        final submenuItems = buildAddMusicsToPlaylistSubmenuItems(
          context: menuContext,
          ref: ref,
          musicsBuilder: () => [widget.music],
        );
        return SongActionsMenu.onlineItems(
          onPlay: widget.onPlay ?? () {},
          onAddNext: widget.onPlayNext,
          onDownload: onDownload,
          onAddToPlaylist: onAddToPlaylist,
          addToPlaylistSubItems: submenuItems,
          downloadTask: task,
        );
      },
    );
  }

  Widget _buildCover(String? url, {required bool loading}) {
    final scheme = Theme.of(context).colorScheme;
    Widget fallbackIcon() => Container(
      width: DesktopPlaylistTableMetrics.coverSize,
      height: DesktopPlaylistTableMetrics.coverSize,
      color: scheme.secondaryContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: 18,
        color: scheme.onSecondaryContainer,
      ),
    );
    if (url == null || url.isEmpty) {
      return loading ? const CoverLoadingSkeleton() : fallbackIcon();
    }
    return CachedNetworkImage(
      imageUrl: url,
      httpHeaders: CoverImageSource.headersFor(url),
      width: DesktopPlaylistTableMetrics.coverSize,
      height: DesktopPlaylistTableMetrics.coverSize,
      memCacheWidth: 96,
      memCacheHeight: 96,
      fit: BoxFit.cover,
      placeholder: (_, _) => const CoverLoadingSkeleton(),
      errorWidget: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _requestFallbackCover(),
        );
        return fallbackIcon();
      },
    );
  }
}
