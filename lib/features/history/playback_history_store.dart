import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/online_collection_kind.dart';
import '../../core/storage/app_json_store.dart';
import '../../core/storage/app_storage_keys.dart';
import '../../core/ui/cover_image_source.dart';
import 'playback_history_entry.dart';

export 'playback_history_entry.dart';

const String playbackHistoryStorageKey = appPlaybackHistoryStorageKey;
const _maxPlaybackHistoryEntries = 500;

String onlineCollectionRoute(
  OnlineCollectionKind kind,
  MusicSource source,
  String id,
) {
  final segment = switch (kind) {
    OnlineCollectionKind.playlist => 'playlists',
    OnlineCollectionKind.leaderboard => 'leaderboards',
    OnlineCollectionKind.artist => 'artists',
    OnlineCollectionKind.album => 'albums',
  };
  return '/discover/$segment/${source.code}/${Uri.encodeComponent(id)}';
}

class PlaybackHistoryNotifier extends Notifier<List<PlaybackHistoryEntry>> {
  late AppRecordStore _store;
  List<PlaybackHistoryEntry> _persisted = const [];

  @override
  List<PlaybackHistoryEntry> build() {
    _store = ref.read(appStorageProvider);
    final rows = _store.readJsonList(playbackHistoryStorageKey);
    final entries = <PlaybackHistoryEntry>[];
    for (final row in rows) {
      try {
        entries.add(PlaybackHistoryEntry.fromJson(row));
      } catch (_) {
        // Skip corrupt rows so valid history remains available.
      }
    }
    entries.sort((a, b) => b.playedAt.compareTo(a.playedAt));
    _persisted = List<PlaybackHistoryEntry>.unmodifiable(entries);
    return _persisted;
  }

  Future<void> recordSong({
    required String trackId,
    required String title,
    required String artist,
    required String albumName,
    required String sourceCode,
    required String qualityCode,
    String? coverUrl,
    String? localPath,
    MusicInfo? music,
  }) {
    final normalizedPath = localPath?.trim();
    final musicId = music?.id.trim();
    final itemId = musicId != null && musicId.isNotEmpty
        ? '${music!.source.code}:$musicId'
        : trackId.trim().isEmpty
        ? (normalizedPath == null || normalizedPath.isEmpty
              ? '$sourceCode:$title:$artist'
              : 'file:$normalizedPath')
        : trackId;
    return _upsert(
      PlaybackHistoryEntry(
        id: 'song:$itemId',
        type: PlaybackHistoryType.song,
        itemId: itemId,
        name: title,
        artist: artist,
        albumName: albumName,
        sourceCode: sourceCode,
        playedAt: DateTime.now(),
        qualityCode: qualityCode,
        coverUrl: CoverImageSource.normalizeUrl(coverUrl, size: 500),
        localPath: normalizedPath == null || normalizedPath.isEmpty
            ? null
            : normalizedPath,
        musicJson: music?.toJson(),
      ),
    );
  }

  Future<void> recordCollection({
    required OnlineCollectionKind kind,
    required String id,
    required String name,
    required MusicSource source,
    required String route,
    String? coverUrl,
  }) {
    final type = switch (kind) {
      OnlineCollectionKind.album => PlaybackHistoryType.album,
      OnlineCollectionKind.playlist => PlaybackHistoryType.playlist,
      OnlineCollectionKind.leaderboard => PlaybackHistoryType.leaderboard,
      OnlineCollectionKind.artist => PlaybackHistoryType.artist,
    };
    final itemId = id.trim();
    if (itemId.isEmpty || name.trim().isEmpty) return Future<void>.value();
    return _upsert(
      PlaybackHistoryEntry(
        id: 'collection:${type.code}:${source.code}:$itemId',
        type: type,
        itemId: itemId,
        name: name.trim(),
        sourceCode: source.code,
        playedAt: DateTime.now(),
        coverUrl: CoverImageSource.normalizeUrl(coverUrl, size: 500),
        route: route,
      ),
    );
  }

  Future<void> remove(String id) async {
    state = List<PlaybackHistoryEntry>.unmodifiable(
      state.where((entry) => entry.id != id),
    );
    await _persist();
  }

  Future<void> clear() async {
    state = const [];
    await _persist();
  }

  Future<void> _upsert(PlaybackHistoryEntry entry) async {
    state = List<PlaybackHistoryEntry>.unmodifiable(
      [
        entry,
        ...state.where((item) => item.id != entry.id),
      ].take(_maxPlaybackHistoryEntries),
    );
    await _persist();
  }

  Future<void> _persist() {
    final target = List<PlaybackHistoryEntry>.unmodifiable(state);
    final diff = diffAppRecords(
      previous: _persisted,
      current: target,
      idOf: (entry) => entry.id,
      toJson: (entry) => entry.toJson(),
    );
    if (diff.isEmpty) return Future<void>.value();
    return _persistDiff(diff, target);
  }

  Future<void> _persistDiff(
    AppRecordDiff diff,
    List<PlaybackHistoryEntry> target,
  ) async {
    await _store.applyJsonDiff(
      playbackHistoryStorageKey,
      upserts: diff.upserts,
      deletes: diff.deletes,
    );
    _persisted = target;
  }
}

final playbackHistoryProvider =
    NotifierProvider<PlaybackHistoryNotifier, List<PlaybackHistoryEntry>>(
      PlaybackHistoryNotifier.new,
    );
