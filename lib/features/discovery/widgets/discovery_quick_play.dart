import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/music_api.dart';
import '../../../core/models/enums.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../../core/models/playlist_info.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/ui/app_toast.dart';
import '../../downloads/download_history_entry.dart';
import '../../history/playback_history_store.dart';
import '../../music_sources/music_source_action_guard.dart';
import '../../player/player_controller.dart';
import '../../playlists/playlist_models.dart';
import '../discovery_controller.dart';
import 'discovery_helpers.dart';

/// Resolves and immediately starts playing an online playlist or leaderboard
/// directly from a discovery card without leaving the discovery page.
Future<void> playOnlineCollectionFromDiscovery(
  BuildContext context,
  WidgetRef ref, {
  required MusicSource source,
  required String id,
  OnlineCollectionKind kind = OnlineCollectionKind.playlist,
}) async {
  final sourceReady = await ensureOnlineMusicSourcesAvailable(context, [
    source,
  ]);
  if (!sourceReady || !context.mounted) return;

  try {
    final key = OnlinePlaylistKey(source: source, id: id, kind: kind);
    final playlist = await ref.read(onlinePlaylistDetailProvider(key).future);
    if (!context.mounted) return;

    final queue = _buildQueue(playlist, kind: kind);
    if (queue.isEmpty) {
      showAppToast(
        context,
        '当前${kind.label}暂无可播放曲目',
        type: AppToastType.warning,
      );
      return;
    }

    final firstEntry = queue.first;
    final entryReady = await ensureQueueEntryMusicSourceAvailable(
      context,
      firstEntry,
    );
    if (!entryReady || !context.mounted) return;

    final player = ref.read(playerControllerProvider.notifier);
    final api = ref.read(musicApiProvider);
    final playback = player.playFromPlaylistQueue(firstEntry, queue);
    unawaited(
      ref
          .read(playbackHistoryProvider.notifier)
          .recordCollection(
            kind: kind,
            id: playlist.id,
            name: playlist.name,
            source: playlist.source,
            coverUrl: playlist.coverUrl,
            route: onlineCollectionRoute(kind, playlist.source, playlist.id),
          ),
    );

    if (playlist.tracks.length < playlist.totalTracks) {
      unawaited(
        _expandRemainingTracks(
          api: api,
          player: player,
          playlist: playlist,
          kind: kind,
          initialQueue: queue,
        ),
      );
    }
    await playback;
  } catch (error) {
    if (!context.mounted) return;
    showAppToast(
      context,
      discoveryFriendlyError(error),
      type: AppToastType.error,
    );
  }
}

List<DownloadHistoryEntry> _buildQueue(
  PlaylistInfo playlist, {
  required OnlineCollectionKind kind,
}) {
  final queueId = 'online:${kind.name}:${playlist.source.code}:${playlist.id}';
  final queue = <DownloadHistoryEntry>[];
  for (final music in playlist.tracks) {
    final entry = PlaylistTrack.fromMusicInfo(
      music,
    ).toQueueEntry(playlistId: queueId);
    if (entry != null) queue.add(entry);
  }
  return queue;
}

Future<void> _expandRemainingTracks({
  required MusicApi api,
  required PlayerController player,
  required PlaylistInfo playlist,
  required OnlineCollectionKind kind,
  required List<DownloadHistoryEntry> initialQueue,
}) async {
  try {
    final fullPlaylist = await api.getCollection(
      source: playlist.source,
      id: playlist.id,
      kind: kind,
    );
    final fullQueue = _buildQueue(fullPlaylist, kind: kind);
    player.expandPlaylistQueue(
      expectedQueue: initialQueue,
      expandedQueue: fullQueue,
    );
  } catch (error) {
    await AppLogger.write(
      'player',
      'expand discovery quick-play queue failed: $error',
    );
  }
}
