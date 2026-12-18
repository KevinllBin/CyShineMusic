import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/online_collection_kind.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/cover_image_source.dart';
import 'playback_history_entry.dart';

export 'playback_history_entry.dart';

const _playbackHistoryStorageKey = 'playback_history_v1';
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
  Future<void> _pendingWrite = Future<void>.value();

  @override
  List<PlaybackHistoryEntry> build() {
    final raw =
        ref
            .read(sharedPreferencesProvider)
            .getStringList(_playbackHistoryStorageKey) ??
        const [];
    final entries = <PlaybackHistoryEntry>[];
    for (final row in raw) {
      try {
        final decoded = jsonDecode(row);
        if (decoded is Map<String, dynamic>) {
          entries.add(PlaybackHistoryEntry.fromJson(decoded));
        } else if (decoded is Map) {
          entries.add(
            PlaybackHistoryEntry.fromJson(Map<String, dynamic>.from(decoded)),
          );
        }
      } catch (_) {
        // Skip corrupt rows so valid history remains available.
      }
    }
    entries.sort((a, b) => b.playedAt.compareTo(a.playedAt));
    return List<PlaybackHistoryEntry>.unmodifiable(entries);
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
    final rows = [for (final entry in state) jsonEncode(entry.toJson())];
    final prefs = ref.read(sharedPreferencesProvider);
    _pendingWrite = _pendingWrite.then(
      (_) async {
        await prefs.setStringList(_playbackHistoryStorageKey, rows);
      },
      onError: (_) async {
        await prefs.setStringList(_playbackHistoryStorageKey, rows);
      },
    );
    return _pendingWrite;
  }
}

final playbackHistoryProvider =
    NotifierProvider<PlaybackHistoryNotifier, List<PlaybackHistoryEntry>>(
      PlaybackHistoryNotifier.new,
    );
