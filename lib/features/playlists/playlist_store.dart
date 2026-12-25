import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/playlist_info.dart';
import '../../core/storage/app_json_store.dart';
import '../../core/storage/app_storage_keys.dart';
import '../downloads/download_history_store.dart';
import 'lx_playlist_import.dart';
import 'playlist_models.dart';

const String localPlaylistsStorageKey = appLocalPlaylistsStorageKey;

class PlaylistStoreException implements Exception {
  const PlaylistStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LocalPlaylistNotifier extends Notifier<List<LocalPlaylist>> {
  late AppRecordStore _store;
  List<LocalPlaylist> _persisted = const [];
  List<LocalPlaylist>? _preloaded;
  int _idSequence = 0;

  @override
  List<LocalPlaylist> build() {
    _store = ref.read(appStorageProvider);
    final preloaded = _preloaded;
    _preloaded = null;
    final result =
        preloaded ??
        _decodeStoredPlaylists(_store.readJsonList(localPlaylistsStorageKey));
    _persisted = List<LocalPlaylist>.unmodifiable(result);
    return _persisted;
  }

  LocalPlaylist? byId(String id) {
    for (final playlist in state) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  Future<LocalPlaylist> create(String name) async {
    final normalizedName = _validatedUniqueName(name);
    final now = DateTime.now();
    final playlist = LocalPlaylist(
      id: _newId(),
      name: normalizedName,
      tracks: const [],
      createdAt: now,
      updatedAt: now,
    );
    state = List<LocalPlaylist>.unmodifiable([...state, playlist]);
    await _persist();
    return playlist;
  }

  Future<bool> rename(String id, String name) async {
    final index = state.indexWhere((playlist) => playlist.id == id);
    if (index < 0) return false;
    final normalizedName = _validatedUniqueName(name, excludingId: id);
    if (state[index].name == normalizedName) return true;

    final next = [...state];
    next[index] = state[index].copyWith(
      name: normalizedName,
      updatedAt: DateTime.now(),
    );
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return true;
  }

  Future<bool> delete(String id) async {
    final next = state.where((playlist) => playlist.id != id).toList();
    if (next.length == state.length) return false;
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return true;
  }

  Future<bool> reorder(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= state.length ||
        newIndex < 0 ||
        newIndex >= state.length ||
        oldIndex == newIndex) {
      return false;
    }
    final next = [...state];
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return true;
  }

  Future<int> addTrack(String playlistId, DownloadHistoryEntry entry) {
    return addTracks(playlistId, [entry]);
  }

  Future<int> addEntry(String playlistId, DownloadHistoryEntry entry) {
    return addTrack(playlistId, entry);
  }

  Future<int> addTracks(
    String playlistId,
    Iterable<DownloadHistoryEntry> entries,
  ) async {
    final candidates = <PlaylistTrack>[];
    for (final entry in entries) {
      if (!entry.isCompleted || entry.savedPath?.trim().isEmpty != false) {
        continue;
      }
      candidates.add(PlaylistTrack.fromDownloadHistory(entry));
    }
    return _mergeTracks(playlistId, candidates);
  }

  Future<int> addEntries(
    String playlistId,
    Iterable<DownloadHistoryEntry> entries,
  ) {
    return addTracks(playlistId, entries);
  }

  Future<int> addMusic(String playlistId, MusicInfo music) {
    return addMusics(playlistId, [music]);
  }

  Future<int> addMusics(String playlistId, Iterable<MusicInfo> musics) {
    return _mergeTracks(playlistId, musics.map(PlaylistTrack.fromMusicInfo));
  }

  Future<LocalPlaylist> importOnline(
    PlaylistInfo online, {
    bool synchronizeTracks = false,
  }) async {
    final sourceCode = online.source.code;
    final originId = online.id.trim();
    final importedTracks = online.tracks
        .map(PlaylistTrack.fromMusicInfo)
        .toList(growable: false);
    final onlineTrackIds = _uniqueTrackIds(importedTracks);
    final existingIndex = state.indexWhere(
      (playlist) =>
          originId.isNotEmpty &&
          playlist.originPlaylistId == originId &&
          playlist.originSourceCode == sourceCode,
    );

    if (existingIndex >= 0) {
      final current = state[existingIndex];
      final tracks = synchronizeTracks
          ? _synchronizeTrackLists(
              current.tracks,
              importedTracks,
              previousOnlineTrackIds: current.onlineTrackIds,
            )
          : _mergeTrackLists(current.tracks, importedTracks).tracks;
      final storedOnlineTrackIds = synchronizeTracks
          ? onlineTrackIds
          : _mergeOnlineTrackIds(current.onlineTrackIds, onlineTrackIds);
      final updated = LocalPlaylist(
        id: current.id,
        name: current.name,
        tracks: tracks,
        createdAt: current.createdAt,
        updatedAt: DateTime.now(),
        originPlaylistId: originId,
        originSourceCode: sourceCode,
        onlineTrackIds: storedOnlineTrackIds,
        coverUrl: _nonEmpty(online.coverUrl) ?? current.coverUrl,
        creator: _nonEmpty(online.creator) ?? current.creator,
        description: _nonEmpty(online.description) ?? current.description,
      );
      final next = [...state]..[existingIndex] = updated;
      state = List<LocalPlaylist>.unmodifiable(next);
      await _persist();
      return updated;
    }

    final now = DateTime.now();
    final imported = LocalPlaylist(
      id: _newId(prefix: 'online'),
      name: _uniqueImportedName(online.name),
      tracks: _mergeTrackLists(const [], importedTracks).tracks,
      createdAt: now,
      updatedAt: now,
      originPlaylistId: originId.isEmpty ? null : originId,
      originSourceCode: sourceCode,
      onlineTrackIds: onlineTrackIds,
      coverUrl: _nonEmpty(online.coverUrl),
      creator: _nonEmpty(online.creator),
      description: _nonEmpty(online.description),
    );
    state = List<LocalPlaylist>.unmodifiable([...state, imported]);
    await _persist();
    return imported;
  }

  Future<List<LocalPlaylist>> importLxPlaylists(
    Iterable<LxPlaylistData> sourcePlaylists,
  ) async {
    final values = sourcePlaylists.toList(growable: false);
    if (values.isEmpty) return const [];

    final next = state.toList();
    final imported = <LocalPlaylist>[];
    for (final sourcePlaylist in values) {
      final now = DateTime.now();
      final playlist = LocalPlaylist(
        id: _newId(prefix: 'lx'),
        name: _uniqueImportedName(sourcePlaylist.name, playlists: next),
        tracks: _mergeTrackLists(
          const [],
          sourcePlaylist.tracks.map(PlaylistTrack.fromMusicInfo),
        ).tracks,
        createdAt: now,
        updatedAt: now,
      );
      next.add(playlist);
      imported.add(playlist);
    }

    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return List<LocalPlaylist>.unmodifiable(imported);
  }

  List<Map<String, dynamic>> exportForSync() {
    return List<Map<String, dynamic>>.unmodifiable([
      for (final playlist in state)
        <String, dynamic>{
          ...playlist.toJson(),
          'tracks': [
            for (final track in playlist.tracks)
              if (track.musicInfo != null) track.withoutLocalPath().toJson(),
          ],
        },
    ]);
  }

  Future<void> applyFromSync(Object value) async {
    if (value is! List) throw const PlaylistStoreException('云端歌单格式无效');
    final incoming = <LocalPlaylist>[];
    final seenIds = <String>{};
    for (final item in value) {
      final playlist = LocalPlaylist.tryFromJson(item);
      if (playlist == null || !seenIds.add(playlist.id)) {
        throw const PlaylistStoreException('云端歌单包含无效或重复的数据');
      }
      incoming.add(playlist);
    }

    final currentById = {for (final playlist in state) playlist.id: playlist};
    final restored = <LocalPlaylist>[];
    for (final remote in incoming) {
      final current = currentById[remote.id];
      if (current == null) {
        restored.add(remote);
        continue;
      }
      final currentByTrack = {
        for (final track in current.tracks) track.identityKey: track,
      };
      final remoteIds = {for (final track in remote.tracks) track.identityKey};
      final localOnly = [
        for (final track in current.tracks)
          if (track.musicInfo == null &&
              track.isLocal &&
              !remoteIds.contains(track.identityKey))
            track,
      ];
      final portable = [
        for (final track in remote.tracks)
          currentByTrack[track.identityKey]?.mergePreferLocal(track) ?? track,
      ];
      restored.add(
        LocalPlaylist(
          id: remote.id,
          name: remote.name,
          tracks: List<PlaylistTrack>.unmodifiable([...localOnly, ...portable]),
          createdAt: remote.createdAt,
          updatedAt: remote.updatedAt,
          originPlaylistId: remote.originPlaylistId,
          originSourceCode: remote.originSourceCode,
          onlineTrackIds: remote.onlineTrackIds,
          coverUrl: remote.coverUrl,
          creator: remote.creator,
          description: remote.description,
        ),
      );
    }
    state = List<LocalPlaylist>.unmodifiable(restored);
    await _persist();
  }

  Future<bool> updateTrackCover({
    required String playlistId,
    required String trackId,
    required String picUrl,
  }) async {
    final url = picUrl.trim();
    if (url.isEmpty) return false;

    final playlistIndex = state.indexWhere(
      (playlist) => playlist.id == playlistId,
    );
    if (playlistIndex < 0) return false;

    final playlist = state[playlistIndex];
    final trackIndex = playlist.tracks.indexWhere(
      (track) => track.identityKey == trackId,
    );
    if (trackIndex < 0) return false;

    final current = playlist.tracks[trackIndex];
    final musicJson = _musicJsonWithPicUrl(current.musicJson, url);
    final currentMetaPicUrl = _musicJsonPicUrl(current.musicJson);
    if (current.picUrl == url &&
        (current.musicJson == null || currentMetaPicUrl == url)) {
      return false;
    }

    final tracks = playlist.tracks.toList();
    tracks[trackIndex] = current.copyWith(picUrl: url, musicJson: musicJson);
    final playlists = state.toList();
    playlists[playlistIndex] = playlist.copyWith(
      tracks: List<PlaylistTrack>.unmodifiable(tracks),
      updatedAt: DateTime.now(),
    );
    state = List<LocalPlaylist>.unmodifiable(playlists);
    await _persist();
    return true;
  }

  Future<bool> removeTrack(String playlistId, String trackId) async {
    return await removeTracks(playlistId, [trackId]) > 0;
  }

  Future<int> removeTracks(String playlistId, Iterable<String> trackIds) async {
    final index = state.indexWhere((playlist) => playlist.id == playlistId);
    if (index < 0) return 0;
    final keys = trackIds.toSet();
    if (keys.isEmpty) return 0;

    final current = state[index];
    final tracks = current.tracks
        .where((track) => !keys.contains(track.identityKey))
        .toList(growable: false);
    final removed = current.tracks.length - tracks.length;
    if (removed == 0) return 0;

    final next = [...state];
    next[index] = current.copyWith(
      tracks: List<PlaylistTrack>.unmodifiable(tracks),
      updatedAt: DateTime.now(),
    );
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return removed;
  }

  Future<int> removeLocalPathFromAll(
    String path, {
    String Function(String)? pathKey,
  }) async {
    final keyFor = pathKey ?? normalizePlaylistPath;
    final normalizedPath = keyFor(path);
    var affected = 0;
    var changed = false;
    final now = DateTime.now();
    final next = <LocalPlaylist>[];
    for (final playlist in state) {
      var playlistChanged = false;
      final tracks = <PlaylistTrack>[];
      for (final track in playlist.tracks) {
        final localPath = track.localPath;
        final matches =
            localPath != null && keyFor(localPath) == normalizedPath;
        if (!matches) {
          tracks.add(track);
          continue;
        }

        affected++;
        playlistChanged = true;
        final onlineFallback = track.withoutLocalPath();
        if (onlineFallback.musicInfo != null) tracks.add(onlineFallback);
      }
      if (!playlistChanged) {
        next.add(playlist);
      } else {
        changed = true;
        next.add(
          playlist.copyWith(
            tracks: List<PlaylistTrack>.unmodifiable(tracks),
            updatedAt: now,
          ),
        );
      }
    }
    if (!changed) return 0;
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return affected;
  }

  Future<int> attachDownload({
    required MusicInfo music,
    required Quality quality,
    required String localPath,
  }) async {
    final path = localPath.trim();
    if (path.isEmpty) return 0;

    final downloaded = PlaylistTrack.fromMusicInfo(
      music,
    ).copyWith(qualityCode: quality.code, localPath: path);
    final identityKey = downloaded.identityKey;
    final now = DateTime.now();
    var attached = 0;
    final next = <LocalPlaylist>[];

    for (final playlist in state) {
      var playlistChanged = false;
      final tracks = <PlaylistTrack>[];
      for (final track in playlist.tracks) {
        if (track.identityKey != identityKey) {
          tracks.add(track);
          continue;
        }

        final updated = track.mergePreferLocal(downloaded);
        tracks.add(updated);
        if (!_sameTrackSnapshot(track, updated)) {
          playlistChanged = true;
          attached++;
        }
      }

      next.add(
        playlistChanged
            ? playlist.copyWith(
                tracks: List<PlaylistTrack>.unmodifiable(tracks),
                updatedAt: now,
              )
            : playlist,
      );
    }

    if (attached == 0) return 0;
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return attached;
  }

  Future<int> _mergeTracks(
    String playlistId,
    Iterable<PlaylistTrack> candidates,
  ) async {
    final index = state.indexWhere((playlist) => playlist.id == playlistId);
    if (index < 0) return 0;
    final current = state[index];
    final merged = _mergeTrackLists(
      current.tracks,
      candidates,
      prependNew: true,
    );
    if (!merged.changed) return 0;

    final next = [...state];
    next[index] = current.copyWith(
      tracks: merged.tracks,
      updatedAt: DateTime.now(),
    );
    state = List<LocalPlaylist>.unmodifiable(next);
    await _persist();
    return merged.added;
  }

  String _validatedUniqueName(String value, {String? excludingId}) {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      throw const PlaylistStoreException('歌单名称不能为空');
    }
    final folded = normalized.toLowerCase();
    final duplicate = state.any(
      (playlist) =>
          playlist.id != excludingId && playlist.name.toLowerCase() == folded,
    );
    if (duplicate) throw const PlaylistStoreException('已存在同名歌单');
    return normalized;
  }

  String _uniqueImportedName(
    String value, {
    Iterable<LocalPlaylist>? playlists,
  }) {
    final base = value.trim().isEmpty ? '导入的歌单' : value.trim();
    final used = {
      for (final playlist in playlists ?? state) playlist.name.toLowerCase(),
    };
    if (!used.contains(base.toLowerCase())) return base;
    var suffix = 2;
    while (used.contains('$base ($suffix)'.toLowerCase())) {
      suffix++;
    }
    return '$base ($suffix)';
  }

  String _newId({String prefix = 'local'}) {
    String id;
    do {
      id = '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_idSequence++}';
    } while (state.any((playlist) => playlist.id == id));
    return id;
  }

  Future<void> _persist() {
    final target = List<LocalPlaylist>.unmodifiable(state);
    final diff = diffAppRecords(
      previous: _persisted,
      current: target,
      idOf: (playlist) => playlist.id,
      toJson: (playlist) => playlist.toJson(),
    );
    if (diff.isEmpty) return Future<void>.value();
    return _persistDiff(diff, target);
  }

  Future<void> _persistDiff(
    AppRecordDiff diff,
    List<LocalPlaylist> target,
  ) async {
    await _store.applyJsonDiff(
      localPlaylistsStorageKey,
      upserts: diff.upserts,
      deletes: diff.deletes,
    );
    _persisted = target;
  }
}

final localPlaylistsProvider =
    NotifierProvider<LocalPlaylistNotifier, List<LocalPlaylist>>(
      LocalPlaylistNotifier.new,
    );

final playlistStoreProvider = localPlaylistsProvider;

/// Decode the desktop sidebar's library while the audio service starts. Only
/// the first provider build consumes this snapshot; later builds read current data.
Future<Override> preloadDesktopPlaylists(AppRecordStore store) async {
  final raw = store.readJsonList(localPlaylistsStorageKey);
  List<LocalPlaylist>? playlists = raw.isEmpty
      ? const []
      : await compute(_decodeStoredPlaylists, raw);
  return localPlaylistsProvider.overrideWith(() {
    final notifier = LocalPlaylistNotifier().._preloaded = playlists;
    playlists = null;
    return notifier;
  });
}

List<LocalPlaylist> _decodeStoredPlaylists(Object? stored) {
  final values = <Object?>[];
  if (stored is List) {
    values.addAll(stored);
  } else if (stored is String) {
    try {
      final decoded = jsonDecode(stored);
      if (decoded is List) {
        values.addAll(decoded);
      } else {
        values.add(decoded);
      }
    } catch (_) {
      return const [];
    }
  } else {
    return const [];
  }

  final playlists = <LocalPlaylist>[];
  final seenIds = <String>{};
  for (final value in values) {
    Object? decoded = value;
    if (value is String) {
      try {
        decoded = jsonDecode(value);
      } catch (_) {
        continue;
      }
    }
    final playlist = LocalPlaylist.tryFromJson(decoded);
    if (playlist != null && seenIds.add(playlist.id)) {
      playlists.add(playlist);
    }
  }
  return List<LocalPlaylist>.unmodifiable(playlists);
}

_TrackMergeResult _mergeTrackLists(
  Iterable<PlaylistTrack> current,
  Iterable<PlaylistTrack> incoming, {
  bool prependNew = false,
}) {
  final tracks = current.toList();
  final currentLength = tracks.length;
  final indexByKey = <String, int>{
    for (var index = 0; index < tracks.length; index++)
      tracks[index].identityKey: index,
  };
  var added = 0;
  var changed = false;
  for (final track in incoming) {
    final key = track.identityKey;
    final existingIndex = indexByKey[key];
    if (existingIndex == null) {
      indexByKey[key] = tracks.length;
      tracks.add(track);
      added++;
      changed = true;
    } else {
      final merged = tracks[existingIndex].mergePreferLocal(track);
      if (!_sameTrackSnapshot(tracks[existingIndex], merged)) {
        tracks[existingIndex] = merged;
        changed = true;
      }
    }
  }
  final orderedTracks = prependNew && added > 0
      ? <PlaylistTrack>[
          ...tracks.skip(currentLength),
          ...tracks.take(currentLength),
        ]
      : tracks;
  return _TrackMergeResult(
    List<PlaylistTrack>.unmodifiable(orderedTracks),
    added: added,
    changed: changed,
  );
}

List<PlaylistTrack> _synchronizeTrackLists(
  Iterable<PlaylistTrack> current,
  Iterable<PlaylistTrack> incoming, {
  Iterable<String>? previousOnlineTrackIds,
}) {
  final currentTracks = current.toList(growable: false);
  final currentByKey = {
    for (final track in currentTracks) track.identityKey: track,
  };
  final incomingTracks = incoming.toList(growable: false);
  final incomingTrackIds = {
    for (final track in incomingTracks) track.identityKey,
  };
  final previousOnlineIds = previousOnlineTrackIds?.toSet();
  final synchronized = <PlaylistTrack>[];
  final indexByKey = <String, int>{};

  // Songs outside the previous remote snapshot were added locally. Keep them
  // above the freshly synchronized online tracks. Old stored playlists do not
  // have a snapshot; for their first update, conservatively retain any song
  // that cannot be matched to the latest remote response.
  for (final track in currentTracks) {
    final key = track.identityKey;
    final locallyAdded = previousOnlineIds == null
        ? !incomingTrackIds.contains(key)
        : !previousOnlineIds.contains(key);
    if (!locallyAdded || indexByKey.containsKey(key)) continue;
    indexByKey[key] = synchronized.length;
    synchronized.add(track);
  }

  for (final track in incomingTracks) {
    final key = track.identityKey;
    final existing = currentByKey[key];
    final refreshed = existing?.mergePreferLocal(track) ?? track;
    final synchronizedIndex = indexByKey[key];
    if (synchronizedIndex == null) {
      indexByKey[key] = synchronized.length;
      synchronized.add(refreshed);
    } else {
      synchronized[synchronizedIndex] = synchronized[synchronizedIndex]
          .mergePreferLocal(refreshed);
    }
  }
  return List<PlaylistTrack>.unmodifiable(synchronized);
}

List<String> _uniqueTrackIds(Iterable<PlaylistTrack> tracks) {
  final ids = <String>[];
  final seen = <String>{};
  for (final track in tracks) {
    if (seen.add(track.identityKey)) ids.add(track.identityKey);
  }
  return List<String>.unmodifiable(ids);
}

List<String> _mergeOnlineTrackIds(
  Iterable<String>? current,
  Iterable<String> incoming,
) {
  if (current == null) return List<String>.unmodifiable(incoming);
  final ids = <String>[];
  final seen = <String>{};
  for (final id in [...current, ...incoming]) {
    if (seen.add(id)) ids.add(id);
  }
  return List<String>.unmodifiable(ids);
}

bool _sameTrackSnapshot(PlaylistTrack left, PlaylistTrack right) {
  return jsonEncode(left.toJson()) == jsonEncode(right.toJson());
}

class _TrackMergeResult {
  const _TrackMergeResult(
    this.tracks, {
    required this.added,
    required this.changed,
  });

  final List<PlaylistTrack> tracks;
  final int added;
  final bool changed;
}

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

Map<String, dynamic>? _musicJsonWithPicUrl(
  Map<String, dynamic>? source,
  String picUrl,
) {
  if (source == null) return null;
  final json = Map<String, dynamic>.from(source);
  final rawMeta = json['meta'];
  final meta = rawMeta is Map
      ? Map<String, dynamic>.from(rawMeta)
      : <String, dynamic>{};
  meta['picUrl'] = picUrl;
  json['meta'] = meta;
  return json;
}

String? _musicJsonPicUrl(Map<String, dynamic>? source) {
  final meta = source?['meta'];
  if (meta is! Map) return null;
  final value = meta['picUrl'];
  return value is String ? value : null;
}
