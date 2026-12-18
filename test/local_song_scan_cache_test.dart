import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart'
    show TestWidgetsFlutterBinding, TestDefaultBinaryMessengerBinding;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:cy_shine_music/features/songs/local_song_scan_cache.dart';

List<int> _box(String type, List<int> payload) {
  final total = 8 + payload.length;
  return [
    (total >> 24) & 0xFF,
    (total >> 16) & 0xFF,
    (total >> 8) & 0xFF,
    total & 0xFF,
    ...type.codeUnits,
    ...payload,
  ];
}

List<int> _syntheticM4a(String codecBox) {
  final fixed = List<int>.filled(28, 0)..[7] = 1;
  final entry = _box(codecBox, fixed);
  final stsd = _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...entry]);
  final trak = _box('trak', _box('mdia', _box('minf', _box('stbl', stsd))));
  return [..._box('ftyp', 'M4A '.codeUnits), ..._box('moov', trak)];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('round-trips the persisted local song manifest', () {
    final snapshot = LocalSongScanSnapshot(
      directory: '/music/downloads',
      cachedAt: DateTime.utc(2026, 7, 21, 8, 30),
      files: [
        LocalSongFileSnapshot(
          path: '/music/downloads/artist - title.flac',
          fileName: 'artist - title.flac',
          extension: 'flac',
          createdAt: DateTime.utc(2026, 7, 20),
          modifiedAt: DateTime.utc(2026, 7, 21),
          sizeBytes: 1024,
        ),
      ],
      error: null,
    );

    final restored = LocalSongScanSnapshot.fromJson(snapshot.toJson());

    expect(restored.directory, snapshot.directory);
    expect(restored.cachedAt, snapshot.cachedAt);
    expect(restored.files, hasLength(1));
    expect(restored.files.single.path, snapshot.files.single.path);
    expect(restored.files.single.modifiedAt, snapshot.files.single.modifiedAt);
    expect(restored.files.single.sizeBytes, 1024);

    final m4aSnap = LocalSongFileSnapshot(
      path: '/music/downloads/lossless.m4a',
      fileName: 'lossless.m4a',
      extension: 'm4a',
      createdAt: DateTime.utc(2026, 7, 20),
      modifiedAt: DateTime.utc(2026, 7, 21),
      sizeBytes: 2048,
      audioCodec: 'alac',
    );
    final restoredM4a = LocalSongFileSnapshot.fromJson(m4aSnap.toJson());
    expect(restoredM4a.audioCodec, 'alac');
    expect(restoredM4a.effectiveQualityCode, 'alac');
    expect(restoredM4a.needsAudioCodecProbe, isFalse);
  });

  test('ignores malformed manifest rows without failing the cache', () {
    final restored = LocalSongScanSnapshot.fromJson({
      'directory': '/music/downloads',
      'cachedAt': '2026-07-21T08:30:00Z',
      'files': [
        {'path': '', 'fileName': ''},
        {'path': '/music/downloads/song.mp3', 'fileName': 'song.mp3'},
      ],
    });

    expect(restored.files, hasLength(1));
    expect(restored.files.single.path, '/music/downloads/song.mp3');
  });

  group('multiple scan folders', () {
    late Directory root;
    late Directory parent;
    late Directory nested;
    late Directory extra;
    late Directory support;
    late LocalSongScanCache cache;
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );

    setUp(() async {
      root = await Directory.systemTemp.createTemp('cyshine-scan-cache-test-');
      parent = await Directory(p.join(root.path, 'music')).create();
      nested = await Directory(p.join(parent.path, 'nested')).create();
      extra = await Directory(p.join(root.path, 'extra')).create();
      support = Directory(p.join(root.path, 'cache'));
      await File(p.join(parent.path, 'one.mp3')).writeAsString('1');
      await File(p.join(nested.path, 'two.FLAC')).writeAsString('2');
      await File(p.join(extra.path, 'three.m4a')).writeAsString('3');
      await File(p.join(extra.path, 'ignored.txt')).writeAsString('4');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProviderChannel,
            (_) async => support.path,
          );
      cache = LocalSongScanCache();
    });

    tearDown(() async {
      cache.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      expect(p.isWithin(Directory.systemTemp.path, root.path), isTrue);
      expect(p.basename(root.path), startsWith('cyshine-scan-cache-test-'));
      await root.delete(recursive: true);
    });

    test(
      'aggregates parents and children once and restores the whole cached set',
      () async {
        final selected = [
          nested.path,
          parent.path,
          extra.path,
          '${extra.path}${p.separator}',
        ];
        await cache.refresh(directories: selected);
        expect(cache.snapshot!.files, hasLength(3));
        expect(cache.snapshot!.directories, hasLength(3));
        expect(cache.snapshot!.matchesDirectories(selected), isTrue);
        final restored = LocalSongScanCache();
        addTearDown(restored.dispose);
        await restored.ensureLoaded();
        expect(restored.snapshot!.files, hasLength(3));
        expect(restored.snapshot!.matchesDirectories(selected), isTrue);
      },
    );

    test(
      'an unreadable folder preserves songs from the remaining folders',
      () async {
        final unreadable = p.join(root.path, 'unreadable');
        await IOOverrides.runZoned(
          () => cache.refresh(directories: [unreadable, extra.path]),
          createDirectory: (path) {
            if (path == unreadable) return _UnreadableDirectory(path);
            if (path == extra.path) return extra;
            if (path == support.path) return support;
            throw StateError('Unexpected directory: $path');
          },
        );
        expect(cache.snapshot!.files.single.fileName, 'three.m4a');
        expect(cache.snapshot!.error, contains(unreadable));
      },
    );

    test('refreshing after a folder is removed drops its old songs', () async {
      await cache.refresh(directories: [parent.path, extra.path]);
      expect(cache.snapshot!.files, hasLength(3));
      await cache.refresh(directories: [extra.path]);
      expect(cache.snapshot!.directories, [extra.path]);
      expect(cache.snapshot!.files.single.fileName, 'three.m4a');
    });

    test(
      'refresh without explicit directories uses configured directories callback',
      () async {
        final configured = LocalSongScanCache(
          directories: () => [extra.path],
        );
        addTearDown(configured.dispose);

        await configured.refresh(forceReloadMetadata: true);

        expect(configured.snapshot!.directories, [extra.path]);
        expect(configured.snapshot!.files.single.fileName, 'three.m4a');
        expect(configured.snapshot!.files.single.audioCodec, 'm4a');
        expect(configured.snapshot!.files.single.needsAudioCodecProbe, isFalse);
      },
    );

    test('probes ALAC vs AAC for scanned and cached m4a files', () async {
      final m4aDir = await Directory(p.join(root.path, 'm4a')).create();
      final alacPath = p.join(m4aDir.path, 'track_alac.m4a');
      final aacPath = p.join(m4aDir.path, 'track_aac.m4a');
      await File(alacPath).writeAsBytes(_syntheticM4a('alac'));
      await File(aacPath).writeAsBytes(_syntheticM4a('mp4a'));

      await cache.refresh(directories: [m4aDir.path]);
      final byName = {
        for (final f in cache.snapshot!.files) f.fileName: f,
      };
      expect(byName['track_alac.m4a']?.audioCodec, 'alac');
      expect(byName['track_alac.m4a']?.effectiveQualityCode, 'alac');
      expect(byName['track_aac.m4a']?.audioCodec, 'aac');
      expect(byName['track_aac.m4a']?.effectiveQualityCode, 'aac');

      // Simulate an already-cached manifest from before audioCodec existed.
      await support.create(recursive: true);
      final alacStat = await File(alacPath).stat();
      final aacStat = await File(aacPath).stat();
      final legacyJson = {
        'directory': m4aDir.path,
        'directories': [m4aDir.path],
        'cachedAt': '2026-07-21T08:30:00Z',
        'initialized': true,
        'backend': 'filesystem',
        'files': [
          {
            'path': alacPath,
            'fileName': 'track_alac.m4a',
            'extension': 'm4a',
            'createdAt': alacStat.changed.toIso8601String(),
            'modifiedAt': alacStat.modified.toIso8601String(),
            'sizeBytes': alacStat.size,
            'metadataRead': true,
          },
          {
            'path': aacPath,
            'fileName': 'track_aac.m4a',
            'extension': 'm4a',
            'createdAt': aacStat.changed.toIso8601String(),
            'modifiedAt': aacStat.modified.toIso8601String(),
            'sizeBytes': aacStat.size,
            'metadataRead': true,
          },
        ],
      };
      await File(p.join(support.path, 'local_song_scan_v1.json'))
          .writeAsString(jsonEncode(legacyJson));

      final migrated = LocalSongScanCache(directories: () => [m4aDir.path]);
      addTearDown(migrated.dispose);
      await migrated.ensureLoaded();
      for (var i = 0; i < 40; i++) {
        final ready = migrated.snapshot?.files.every(
              (f) => !f.needsAudioCodecProbe,
            ) ??
            false;
        if (ready) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final migratedByName = {
        for (final f in migrated.snapshot!.files) f.fileName: f,
      };
      expect(migratedByName['track_alac.m4a']?.audioCodec, 'alac');
      expect(migratedByName['track_aac.m4a']?.audioCodec, 'aac');
    });
  });
}

class _UnreadableDirectory implements Directory {
  _UnreadableDirectory(this.path);

  @override
  final String path;

  @override
  Future<bool> exists() async => true;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => Stream.error(FileSystemException('Access denied', path));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
