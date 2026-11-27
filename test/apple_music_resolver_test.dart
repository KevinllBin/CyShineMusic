import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_url_resolver.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
import 'package:cy_shine_music/core/sdk/internal/builders.dart';
import 'package:cy_shine_music/core/storage/apple_music_card_store.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/search/search_controller.dart';

const _channel = MethodChannel('cy_shine_music/apple_music_stream');
final _song = buildMusicInfo(
  name: '歌曲',
  singer: '歌手',
  source: MusicSource.am,
  songId: '123',
  qualitys: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  Future<ProviderContainer> container({Dio? dio}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final result = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appleMusicCardProvider.overrideWith(_Card.new),
        musicSourceControllerProvider.overrideWith(_NoJsSources.new),
        if (dio != null)
          appleMusicCatalogProvider.overrideWithValue(AppleMusicCatalog(dio)),
      ],
    );
    addTearDown(result.dispose);
    await result.read(appleMusicCardProvider.future);
    return result;
  }

  test(
    'a card enables Apple search and downloads without an imported JS source',
    () async {
      final ref = await container();
      await ref.read(musicSourceControllerProvider.future);
      expect(
        ref.read(effectiveSearchSourcesProvider),
        contains(MusicSource.am),
      );
      final capabilities = ref.read(downloadCapabilitiesProvider).requireValue;
      expect(capabilities.isAvailable(MusicSource.am), isTrue);
      expect(capabilities.qualitiesFor(MusicSource.am), kAppleMusicQualities);
      expect(
        await ref.read(musicUrlResolverProvider).highestQualityFor(_song),
        Quality.flac,
      );
      await ref.read(appleMusicCardProvider.notifier).clear();
      expect(
        ref.read(effectiveSearchSourcesProvider),
        isNot(contains(MusicSource.am)),
      );
      expect(
        ref
            .read(downloadCapabilitiesProvider)
            .requireValue
            .isAvailable(MusicSource.am),
        isFalse,
      );
    },
  );

  test(
    'Apple Music stays the preferred search source across settings loads',
    () async {
      final first = await container();
      final settings = first.read(settingsProvider.notifier);
      await settings.setDefaultSearchSource(MusicSource.am);
      await settings.setSearchSourceEnabled(MusicSource.qs, false);
      expect(first.read(searchControllerProvider).source, MusicSource.am);
      expect(
        settings.parseBackup(settings.exportForBackup()).defaultSearchSource,
        MusicSource.am,
      );

      final restored = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            first.read(sharedPreferencesProvider),
          ),
          appleMusicCardProvider.overrideWith(_Card.new),
        ],
      );
      addTearDown(restored.dispose);
      expect(
        restored.read(settingsProvider).defaultSearchSource,
        MusicSource.am,
      );
      expect(restored.read(searchControllerProvider).source, MusicSource.all);

      await restored.read(appleMusicCardProvider.future);
      expect(restored.read(searchControllerProvider).source, MusicSource.am);
      await restored.read(appleMusicCardProvider.notifier).clear();
      expect(restored.read(searchControllerProvider).source, MusicSource.all);
    },
  );

  test(
    'failed Apple preparation downgrades quality and releases each session',
    () async {
      final requested = <String>[];
      final released = <String>[];
      var prepares = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            final id = (call.arguments as Map)['id'] as String;
            if (call.method == 'release') {
              released.add(id);
              return null;
            }
            if (prepares++ == 0) {
              throw PlatformException(code: 'APPLE_STREAM', message: '音频准备失败');
            }
            return 'http://127.0.0.1:12345/$id.m4a';
          });
      final ref = await container(dio: _mediaDio(requested));
      final result = await ref
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: _song,
            quality: Quality.hires,
            use: (_, url) async {
              expect(url.type, Quality.flac);
              expect(url.url, endsWith('.m4a'));
              await url.release!();
              await url.release!();
              return url.type;
            },
          );
      expect(requested, ['hires', 'flac']);
      expect(result.value, Quality.flac);
      expect(released.toSet(), hasLength(2));
      expect(released, hasLength(2));
    },
  );

  test(
    'switching tracks cancels pending native preparation and closes its session',
    () async {
      final prepared = Completer<String>();
      final preparing = Completer<void>();
      final released = <String>[];
      var cancelled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            if (call.method == 'release') {
              released.add((call.arguments as Map)['id'] as String);
              return null;
            }
            preparing.complete();
            return prepared.future;
          });
      final ref = await container(dio: _mediaDio([]));
      final pending = ref
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: _song,
            quality: Quality.flac,
            isCancelled: () => cancelled,
            use: (_, _) async =>
                fail('a cancelled song cannot reach the player'),
          );
      final expectation = expectLater(
        pending,
        throwsA(isA<MusicSourceFallbackCancelledException>()),
      );
      await preparing.future;
      cancelled = true;
      await expectation;
      expect(released, hasLength(1));
      prepared.complete('http://127.0.0.1:12345/late.m4a');
    },
  );
}

class _Card extends AppleMusicCardStore {
  @override
  Future<String?> build() async => 'fixture-card';
  @override
  Future<void> clear() async {
    state = const AsyncData(null);
  }
}

class _NoJsSources extends MusicSourceController {
  @override
  Future<MusicSourceState> build() async =>
      const MusicSourceState(records: [], enabledIds: []);
}

Dio _mediaDio(List<String> requested) => Dio()
  ..interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        requested.add((request.data as Map)['quality'] as String);
        handler.resolve(
          Response(
            requestOptions: request,
            statusCode: 200,
            data: <String, dynamic>{
              'code': 200,
              'adamId': '123',
              'url': 'https://example.com/track.m3u8',
              'keyEndpoint': '/music/key',
            },
          ),
        );
      },
    ),
  );
