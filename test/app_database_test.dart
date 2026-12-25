import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/online_collection_kind.dart';
import 'package:cy_shine_music/core/storage/app_database.dart';
import 'package:cy_shine_music/core/storage/app_json_store.dart';
import 'package:cy_shine_music/core/storage/app_storage_keys.dart';
import 'package:cy_shine_music/features/downloads/download_history_store.dart';
import 'package:cy_shine_music/features/history/playback_history_store.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('imports legacy rows and keeps one SQLite row per record', () async {
    final database = AppDatabase.memory();
    addTearDown(database.close);
    final legacy = _MemoryStore({
      appPlaybackHistoryStorageKey: [
        {'id': 'song:a', 'name': 'A'},
        {'id': 'song:b', 'name': 'B'},
      ],
    });

    await database.initializeFromLegacy(legacy);

    expect(
      database
          .readJsonList(appPlaybackHistoryStorageKey)
          .map((row) => row['id']),
      ['song:a', 'song:b'],
    );
    expect((await database.select(database.storageRows).get()).length, 2);

    await database.writeJsonList(appPlaybackHistoryStorageKey, const [
      {'id': 'song:b', 'name': 'B updated'},
      {'id': 'song:c', 'name': 'C'},
    ]);

    expect(database.readJsonList(appPlaybackHistoryStorageKey), [
      {'id': 'song:b', 'name': 'B updated'},
      {'id': 'song:c', 'name': 'C'},
    ]);
    final rows = await database.select(database.storageRows).get();
    expect(rows.map((row) => row.recordId), ['song:b', 'song:c']);
    expect(rows.map((row) => row.position), [0, 1]);
  });

  test(
    'migration marker prevents cleared data from being re-imported',
    () async {
      final database = AppDatabase.memory();
      addTearDown(database.close);
      final legacy = _MemoryStore({
        appLocalPlaylistsStorageKey: [
          {'id': 'playlist-1', 'name': 'Legacy'},
        ],
      });

      await database.initializeFromLegacy(legacy);
      await database.writeJsonList(appLocalPlaylistsStorageKey, const []);
      await database.initializeFromLegacy(legacy);

      expect(database.readJsonList(appLocalPlaylistsStorageKey), isEmpty);
    },
  );

  test('coalesced writes persist the latest snapshot', () async {
    final database = AppDatabase.memory();
    addTearDown(database.close);
    await database.initializeFromLegacy(_MemoryStore(const {}));

    final writes = <Future<void>>[];
    for (var i = 0; i < 20; i++) {
      writes.add(
        database.writeJsonList(appBatchDownloadStorageKey, [
          {'id': 'task', 'sequence': i},
        ]),
      );
    }
    await Future.wait(writes);

    expect(database.readJsonList(appBatchDownloadStorageKey), [
      {'id': 'task', 'sequence': 19},
    ]);
  });

  test(
    'domain stores use SQLite records through the normal provider',
    () async {
      final database = AppDatabase.memory();
      addTearDown(database.close);
      await database.initializeFromLegacy(_MemoryStore(const {}));
      final container = ProviderContainer(
        overrides: [appStorageProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);
      final music = MusicInfo.fromJson({
        'id': 'song-1',
        'name': 'Song 1',
        'singer': 'Artist',
        'albumName': 'Album',
        'source': 'wy',
        'meta': {
          'songId': 'song-1',
          'qualitys': [
            {'type': 'flac', 'size': '100'},
          ],
        },
      });

      await container.read(localPlaylistsProvider.notifier).create('收藏');
      await container
          .read(playbackHistoryProvider.notifier)
          .recordSong(
            trackId: 'wy:song-1',
            title: music.name,
            artist: music.singer,
            albumName: music.albumName,
            sourceCode: music.source.code,
            qualityCode: Quality.flac.code,
            music: music,
          );
      await container
          .read(downloadHistoryProvider.notifier)
          .addCompleted(
            music: music,
            quality: Quality.flac,
            savedPath: r'D:\Music\song-1.flac',
          );

      expect(database.readJsonList(appLocalPlaylistsStorageKey), hasLength(1));
      expect(database.readJsonList(appPlaybackHistoryStorageKey), hasLength(1));
      expect(database.readJsonList(appDownloadHistoryStorageKey), hasLength(1));

      await container
          .read(playbackHistoryProvider.notifier)
          .recordCollection(
            kind: OnlineCollectionKind.album,
            id: 'album-1',
            name: 'Album 1',
            source: music.source,
            route: '/discover/albums/wy/album-1',
          );
      expect(
        database
            .readJsonList(appPlaybackHistoryStorageKey)
            .map((row) => row['id']),
        ['collection:album:wy:album-1', 'song:wy:song-1'],
      );
    },
  );

  test('file-backed database reopens with the committed rows', () async {
    final folder = await Directory.systemTemp.createTemp('cyshine-db-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}${Platform.pathSeparator}app.sqlite');

    final first = AppDatabase(NativeDatabase(file));
    await first.initializeFromLegacy(_MemoryStore(const {}));
    await first.writeJsonList(appPlaybackHistoryStorageKey, const [
      {'id': 'persisted', 'name': 'Persisted'},
    ]);
    await first.close();

    final reopened = AppDatabase(NativeDatabase(file));
    addTearDown(reopened.close);
    await reopened.initializeFromLegacy(_MemoryStore(const {}));
    expect(reopened.readJsonList(appPlaybackHistoryStorageKey), [
      {'id': 'persisted', 'name': 'Persisted'},
    ]);
  });
}

class _MemoryStore implements AppRecordStore {
  _MemoryStore(Map<String, List<Map<String, dynamic>>> initial)
    : _values = {
        for (final entry in initial.entries)
          entry.key: [
            for (final row in entry.value) Map<String, dynamic>.from(row),
          ],
      };

  final Map<String, List<Map<String, dynamic>>> _values;

  @override
  List<Map<String, dynamic>> readJsonList(String key) =>
      List<Map<String, dynamic>>.unmodifiable(_values[key] ?? const []);

  @override
  Future<void> writeJsonList(
    String key,
    List<Map<String, dynamic>> items,
  ) async {
    _values[key] = [for (final row in items) Map<String, dynamic>.from(row)];
  }

  @override
  Future<void> applyJsonDiff(
    String key, {
    required List<AppRecordMutation> upserts,
    required Iterable<String> deletes,
  }) async {
    final rows = [
      for (final row in readJsonList(key)) Map<String, dynamic>.from(row),
    ];
    final byId = <String, Map<String, dynamic>>{
      for (final row in rows) row['id'] as String: row,
    };
    for (final id in deletes) {
      byId.remove(id);
    }
    for (final mutation in upserts) {
      byId[mutation.id] = Map<String, dynamic>.from(mutation.value);
    }
    await writeJsonList(key, byId.values.toList(growable: false));
  }
}
