import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/services/batch_download_controller.dart';
import 'package:cy_shine_music/core/storage/app_json_store.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/downloads/download_history_store.dart';
import 'package:cy_shine_music/features/history/playback_history_store.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppJsonStore', () {
    test(
      'fallback mode reads legacy List<String> and single String, skips corrupt rows, and writes List<String>',
      () async {
        SharedPreferences.setMockInitialValues({
          'items_list': <String>[
            jsonEncode({'id': 'a', 'n': 1}),
            '{broken-json',
            jsonEncode({'id': 'b', 'n': 2}),
          ],
          'items_string': jsonEncode([
            {'id': 'c'},
            'not-a-map',
          ]),
        });
        final prefs = await SharedPreferences.getInstance();
        final store = AppJsonStore(prefs);

        expect(store.readJsonList('items_list'), [
          {'id': 'a', 'n': 1},
          {'id': 'b', 'n': 2},
        ]);
        expect(store.readJsonList('items_string'), [
          {'id': 'c'},
        ]);

        await store.writeJsonList('items_list', const [
          {'id': 'next'},
        ]);
        expect(prefs.getStringList('items_list'), [
          jsonEncode({'id': 'next'}),
        ]);
      },
    );

    test(
      'file-backed mode migrates legacy SharedPreferences, removes legacy key, and reads/writes independently',
      () async {
        final folder = await Directory.systemTemp.createTemp('cyshine-json-');
        addTearDown(() => folder.delete(recursive: true));
        SharedPreferences.setMockInitialValues({
          'sample_key': <String>[
            jsonEncode({'id': 'legacy-1'}),
          ],
        });
        final prefs = await SharedPreferences.getInstance();

        final store = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['sample_key'],
        );

        expect(store.readJsonList('sample_key'), [
          {'id': 'legacy-1'},
        ]);
        expect(prefs.containsKey('sample_key'), isFalse);
        expect(
          await File('${folder.path}${Platform.pathSeparator}sample_key.json')
              .exists(),
          isTrue,
        );

        // Reopen without legacy prefs and verify file data persists.
        final reopened = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['sample_key'],
        );
        expect(reopened.readJsonList('sample_key'), [
          {'id': 'legacy-1'},
        ]);

        // Write updates file only and never re-populates SharedPreferences.
        await reopened.writeJsonList('sample_key', const [
          {'id': 'updated-1'},
          {'id': 'updated-2'},
        ]);
        expect(prefs.containsKey('sample_key'), isFalse);
        final reopenedAfterWrite = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['sample_key'],
        );
        expect(reopenedAfterWrite.readJsonList('sample_key'), [
          {'id': 'updated-1'},
          {'id': 'updated-2'},
        ]);

        // Clearing to [] persists empty list and remains empty on reopen.
        await reopenedAfterWrite.writeJsonList('sample_key', const []);
        final reopenedAfterClear = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['sample_key'],
        );
        expect(reopenedAfterClear.readJsonList('sample_key'), isEmpty);
      },
    );

    test(
      'file-backed mode coalesces rapid concurrent writes and lands on the latest value',
      () async {
        final folder = await Directory.systemTemp.createTemp('cyshine-coal-');
        addTearDown(() => folder.delete(recursive: true));
        final prefs = await SharedPreferences.getInstance();
        final store = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['rapid'],
        );

        final futures = <Future<void>>[];
        for (var i = 0; i < 20; i++) {
          futures.add(
            store.writeJsonList('rapid', [
              {'seq': i},
            ]),
          );
        }
        await Future.wait(futures);

        expect(store.readJsonList('rapid'), [
          {'seq': 19},
        ]);
        final reopened = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['rapid'],
        );
        expect(reopened.readJsonList('rapid'), [
          {'seq': 19},
        ]);
      },
    );

    test('fallback diff preserves insertion order and removes records', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = AppJsonStore(prefs);
      await store.writeJsonList('diff', const [
        {'id': 'a'},
        {'id': 'b'},
      ]);

      await store.applyJsonDiff(
        'diff',
        upserts: const [
          AppRecordMutation(id: 'new', position: 0, value: {'id': 'new'}),
          AppRecordMutation(id: 'a', position: 1, value: {'id': 'a'}),
          AppRecordMutation(id: 'b', position: 2, value: {'id': 'b'}),
        ],
        deletes: const [],
      );

      expect(store.readJsonList('diff'), [
        {'id': 'new'},
        {'id': 'a'},
        {'id': 'b'},
      ]);
      await store.applyJsonDiff(
        'diff',
        upserts: const [
          AppRecordMutation(id: 'new', position: 0, value: {'id': 'new'}),
          AppRecordMutation(id: 'b', position: 1, value: {'id': 'b'}),
        ],
        deletes: const ['a'],
      );
      expect(store.readJsonList('diff'), [
        {'id': 'new'},
        {'id': 'b'},
      ]);
    });

    test(
      'corrupt json file does not crash open and falls back to legacy prefs or empty list',
      () async {
        final folder = await Directory.systemTemp.createTemp('cyshine-bad-');
        addTearDown(() => folder.delete(recursive: true));

        await File('${folder.path}${Platform.pathSeparator}with_legacy.json')
            .writeAsString('{not valid json');
        await File('${folder.path}${Platform.pathSeparator}no_legacy.json')
            .writeAsString('{"not": "a list"}');

        SharedPreferences.setMockInitialValues({
          'with_legacy': <String>[
            jsonEncode({'id': 'recovered'}),
          ],
        });
        final prefs = await SharedPreferences.getInstance();

        final store = await AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const ['with_legacy', 'no_legacy'],
        );

        expect(store.readJsonList('with_legacy'), [
          {'id': 'recovered'},
        ]);
        expect(prefs.containsKey('with_legacy'), isFalse);
        expect(store.readJsonList('no_legacy'), isEmpty);
      },
    );

    test(
      'four migrated stores persist to separate json files without touching SharedPreferences',
      () async {
        final folder = await Directory.systemTemp.createTemp('cyshine-stores-');
        addTearDown(() => folder.delete(recursive: true));
        final prefs = await SharedPreferences.getInstance();

        Future<AppJsonStore> openAll() => AppJsonStore.open(
          prefs,
          directory: folder,
          keys: const [
            localPlaylistsStorageKey,
            playbackHistoryStorageKey,
            downloadHistoryStorageKey,
            batchDownloadStorageKey,
          ],
        );

        final store = await openAll();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appJsonStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(container.dispose);

        final music = _music('song-42');

        await container.read(localPlaylistsProvider.notifier).create('收藏歌单');
        await container
            .read(playbackHistoryProvider.notifier)
            .recordSong(
              trackId: 'wy:song-42',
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
              savedPath: r'D:\Music\song-42.flac',
            );
        final batchTask = container
            .read(batchDownloadProvider.notifier)
            .create(musics: [music], title: '测试批量');
        container.read(batchDownloadProvider.notifier).pause(batchTask.id);

        // Give the unawaited batch persist a moment to flush to disk.
        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(prefs.containsKey(localPlaylistsStorageKey), isFalse);
        expect(prefs.containsKey(playbackHistoryStorageKey), isFalse);
        expect(prefs.containsKey(downloadHistoryStorageKey), isFalse);
        expect(prefs.containsKey(batchDownloadStorageKey), isFalse);

        for (final key in const [
          localPlaylistsStorageKey,
          playbackHistoryStorageKey,
          downloadHistoryStorageKey,
          batchDownloadStorageKey,
        ]) {
          expect(
            await File('${folder.path}${Platform.pathSeparator}$key.json')
                .exists(),
            isTrue,
            reason: '$key.json should exist',
          );
        }

        final reopenedStore = await openAll();
        final reopenedContainer = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appJsonStoreProvider.overrideWithValue(reopenedStore),
          ],
        );
        addTearDown(reopenedContainer.dispose);

        expect(
          reopenedContainer.read(localPlaylistsProvider).single.name,
          '收藏歌单',
        );
        expect(
          reopenedContainer.read(playbackHistoryProvider).single.name,
          music.name,
        );
        expect(
          reopenedContainer
              .read(downloadHistoryProvider)
              .any((e) => e.isCompleted && e.savedPath == r'D:\Music\song-42.flac'),
          isTrue,
        );
        expect(
          reopenedContainer.read(batchDownloadProvider).single.title,
          '测试批量',
        );
      },
    );
  });
}

MusicInfo _music(String id) => MusicInfo.fromJson({
  'id': id,
  'name': 'Song $id',
  'singer': 'Artist',
  'albumName': 'Album',
  'source': 'wy',
  'meta': {
    'songId': id,
    'qualitys': [
      {'type': 'flac', 'size': '100'},
      {'type': '320k', 'size': '50'},
    ],
  },
});
