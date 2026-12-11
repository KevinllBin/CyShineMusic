import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../downloads/download_progress.dart';
import '../../songs/widgets/song_actions_menu.dart';
import '../resolved_playlist_track.dart';
import 'desktop_playlist_track_row.dart';
import 'playlist_artwork.dart';

/// Desktop multi-column track row for local / favorited playlists.
class DesktopLocalPlaylistTrackRow extends ConsumerWidget {
  const DesktopLocalPlaylistTrackRow({
    super.key,
    required this.playlistId,
    required this.rank,
    required this.item,
    required this.showDuration,
    required this.playing,
    required this.playingActive,
    required this.batchMode,
    required this.batchSubmitting,
    required this.selected,
    required this.onToggleSelected,
    required this.onPlay,
    required this.onDownload,
    required this.onAddNext,
    required this.onRemove,
    this.batchContextMenuItemsBuilder,
  });

  final String playlistId;
  final int rank;
  final ResolvedPlaylistTrack item;
  final bool showDuration;
  final bool playing;
  final bool playingActive;
  final bool batchMode;
  final bool batchSubmitting;
  final bool selected;
  final VoidCallback onToggleSelected;
  final VoidCallback onPlay;
  final VoidCallback? onDownload;
  final VoidCallback? onAddNext;
  final VoidCallback onRemove;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final music = item.track.musicInfo;
    final task = music == null
        ? null
        : ref.watch(
            downloadProgressProvider.select(
              (value) => value.latestTaskForMusic(music.id),
            ),
          );
    final isLocal = item.localEntry != null;
    final selectionEnabled = !batchSubmitting && task?.isBusy != true;
    final sourceBadge = isLocal
        ? '本地'
        : item.track.source != MusicSource.all
        ? item.track.source.label
        : null;

    return DesktopPlaylistTrackRow(
      rank: rank,
      cover: ResolvingPlaylistTrackArtwork(
        playlistId: playlistId,
        track: item.track,
        size: DesktopPlaylistTableMetrics.coverSize,
        radius: DesktopPlaylistTableMetrics.coverRadius,
        placeholder: Container(
          width: DesktopPlaylistTableMetrics.coverSize,
          height: DesktopPlaylistTableMetrics.coverSize,
          color: scheme.secondaryContainer,
          alignment: Alignment.center,
          child: Icon(
            Icons.music_note_rounded,
            size: 18,
            color: scheme.onSecondaryContainer,
          ),
        ),
      ),
      title: item.track.name,
      artist: item.track.singer,
      album: item.track.albumName,
      sourceBadge: sourceBadge,
      duration: music?.interval,
      showDuration: showDuration,
      playing: playing,
      playingActive: playingActive,
      batchMode: batchMode,
      selected: selected,
      selectionEnabled: selectionEnabled,
      downloaded: isLocal,
      downloadTask: task,
      onPlay: onPlay,
      onToggleSelected: onToggleSelected,
      contextMenuItemsBuilder: (menuContext) {
        if (batchMode && batchContextMenuItemsBuilder != null) {
          return batchContextMenuItemsBuilder!(menuContext);
        }
        return SongActionsMenu.playlistItems(
          onPlay: onPlay,
          onRemove: onRemove,
          onAddNext: onAddNext,
          onDownload: onDownload,
          downloadTask: task,
          downloaded: isLocal,
        );
      },
    );
  }
}
