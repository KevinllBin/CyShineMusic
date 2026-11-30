import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/apple_music_service.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/online_collection_kind.dart';
import 'package:cy_shine_music/core/models/search_category.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_url_resolver.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
import 'package:cy_shine_music/core/sdk/catalog/ceru_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/catalog/ikun_apple_music_client.dart';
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

  Future<ProviderContainer> container({
    Dio? dio,
    String? service,
    bool hasIkun = true,
    bool hasCeru = false,
  }) async {
    SharedPreferences.setMockInitialValues({'apple_music_service': ?service});
    final prefs = await SharedPreferences.getInstance();
    final result = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appleMusicCardProvider.overrideWith(
          () => _Card(hasIkun ? 'fixture-card' : null),
        ),
        ceruAppleMusicCardProvider.overrideWith(
          () => _Card(hasCeru ? 'fixture-ceru' : null),
        ),
        musicSourceControllerProvider.overrideWith(_NoJsSources.new),
        if (dio != null)
          appleMusicCatalogProvider.overrideWithValue(AppleMusicCatalog(dio)),
        if (dio != null)
          ikunAppleMusicClientProvider.overrideWithValue(
            IkunAppleMusicClient(dio),
          ),
        if (dio != null)
          ceruAppleMusicClientProvider.overrideWithValue(
            CeruAppleMusicClient(dio),
          ),
      ],
    );
    addTearDown(result.dispose);
    await result.read(appleMusicServiceProvider.future);
    return result;
  }

  test('Ceru reads the old selection and card after an upgrade', () async {
    const preferenceKey = 'apple_music_service';
    SharedPreferences.setMockInitialValues({preferenceKey: 'linglan'});
    FlutterSecureStorage.setMockInitialValues({
      'apple_music_linglan_card': 'fixture-old-card',
      'apple_music_ikun_card': 'fixture-ikun-card',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final prefs = await SharedPreferences.getInstance();
    final ref = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(ref.dispose);

    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.ceru,
    );
    expect(
      await ref.read(ceruAppleMusicCardProvider.future),
      'fixture-old-card',
    );

    await ref
        .read(appleMusicServiceProvider.notifier)
        .select(AppleMusicService.ceru);
    expect(prefs.getString(preferenceKey), 'ceru');
    const storage = FlutterSecureStorage();
    await storage.write(
      key: 'apple_music_ceru_card',
      value: 'fixture-new-card',
    );
    ref.invalidate(ceruAppleMusicCardProvider);
    expect(
      await ref.read(ceruAppleMusicCardProvider.future),
      'fixture-new-card',
    );

    await ref.read(ceruAppleMusicCardProvider.notifier).clear();
    ref.invalidate(ceruAppleMusicCardProvider);
    expect(await ref.read(ceruAppleMusicCardProvider.future), isNull);
    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.ikun,
    );
  });

  test('old directory setting uses the available playback service', () async {
    final ref = await container(
      service: 'directory',
      hasIkun: false,
      hasCeru: true,
    );
    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.ceru,
    );
    await ref.read(ceruAppleMusicCardProvider.notifier).clear();
    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.directory,
    );
  });

  test('saving both cards keeps only the selected service active', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final prefs = await SharedPreferences.getInstance();
    var acceptCeru = false;
    var validationCount = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            validationCount++;
            final data = switch (request.uri.path) {
              '/app/checkAuth' => {'valid': true},
              '/api/music/url' when acceptCeru => {
                'code': 200,
                'data': {'url': 'https://audio.example.com/track.m3u8'},
              },
              '/api/music/url' => {'code': 403},
              _ => throw StateError('Unexpected route ${request.uri.path}'),
            };
            handler.resolve(
              Response(requestOptions: request, statusCode: 200, data: data),
            );
          },
        ),
      );
    addTearDown(dio.close);
    final ref = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        ikunAppleMusicClientProvider.overrideWithValue(
          IkunAppleMusicClient(dio),
        ),
        ceruAppleMusicClientProvider.overrideWithValue(
          CeruAppleMusicClient(dio),
        ),
      ],
    );
    addTearDown(ref.dispose);
    await ref.read(appleMusicServiceProvider.future);
    final settings = ref.read(appleMusicServiceProvider.notifier);
    const cards = {
      AppleMusicService.ikun: 'fixture-ikun',
      AppleMusicService.ceru: 'fixture-ceru',
    };

    await expectLater(
      settings.save(AppleMusicService.ikun, cards: cards),
      throwsA(isA<AppleMusicException>()),
    );
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    expect(prefs.getString('apple_music_service'), isNull);

    acceptCeru = true;
    await settings.save(AppleMusicService.ikun, cards: cards);
    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.ikun,
    );
    expect(await ref.read(appleMusicCardProvider.future), 'fixture-ikun');
    expect(await ref.read(ceruAppleMusicCardProvider.future), 'fixture-ceru');

    await settings.save(AppleMusicService.ceru);
    expect(
      await ref.read(appleMusicServiceProvider.future),
      AppleMusicService.ceru,
    );
    expect(validationCount, 4);
  });

  test(
    'Apple search and playlist detail work after removing the download card',
    () async {
      final ref = await container(dio: _publicCatalogueDio());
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
        await ref.read(appleMusicServiceProvider.future),
        AppleMusicService.directory,
      );
      expect(
        ref.read(effectiveSearchSourcesProvider),
        contains(MusicSource.am),
      );
      expect(
        ref
            .read(downloadCapabilitiesProvider)
            .requireValue
            .isAvailable(MusicSource.am),
        isFalse,
      );

      final api = ref.read(musicApiProvider);
      final results = await api.searchContent(
        keyword: '公开',
        source: MusicSource.am,
        category: SearchCategory.playlists,
      );
      final summary = results.catalog[SearchCategory.playlists]!.single.summary;
      final detail = await api.getCollection(
        source: summary.source,
        id: summary.id,
        kind: OnlineCollectionKind.playlist,
      );
      expect(detail.tracks.single.id, 'am_123');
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
      expect(restored.read(searchControllerProvider).source, MusicSource.am);

      await restored.read(appleMusicCardProvider.future);
      await restored.read(appleMusicCardProvider.notifier).clear();
      expect(restored.read(searchControllerProvider).source, MusicSource.am);
      await restored
          .read(settingsProvider.notifier)
          .setSearchSourceEnabled(MusicSource.am, false);
      expect(restored.read(searchControllerProvider).source, MusicSource.all);
    },
  );

  test(
    'service changes isolate Apple searches, cached results and playback',
    () async {
      final requests = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final host = request.uri.host;
              final path = request.uri.path;
              requests.add('$host$path');
              if (host == 'c.wwwweb.top') {
                expect(request.headers['X-Api-Key'], 'fixture-card');
              } else if (host == 'source.shiqianjiang.cn') {
                expect(request.headers['X-Api-Key'], 'fixture-ceru');
              } else {
                expect(request.headers['X-Api-Key'], isNull);
              }
              final Object data = switch (path) {
                '/music/search' => {
                  'code': 200,
                  'data': [
                    {'id': '123', 'name': 'ikun 结果'},
                  ],
                },
                '/cn/browse' =>
                  '<script src="/assets/index.fixture.js"></script>',
                '/assets/index.fixture.js' =>
                  'eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJBTVBXZWJQbGF5In0.fixture',
                '/v1/catalog/cn/search' => {
                  'results': {
                    'songs': {
                      'data': [
                        {
                          'id': '123',
                          'type': 'songs',
                          'attributes': {'name': '聆澜目录结果'},
                        },
                      ],
                    },
                  },
                },
                '/api/music/url' => {
                  'code': 200,
                  'data': {
                    'url': 'https://audio.example.com/master.m3u8',
                    'codec': 'alac',
                  },
                },
                _ => throw StateError('Unexpected Apple Music route $path'),
              };
              handler.resolve(
                Response(requestOptions: request, statusCode: 200, data: data),
              );
            },
          ),
        );
      final ref = await container(dio: dio, hasCeru: true);
      final controller = ref.read(searchControllerProvider.notifier);
      controller.setCategory(SearchCategory.songs);
      await controller.search(keyword: '相同查询', source: MusicSource.am);
      expect(
        ref.read(searchControllerProvider).response?.list.single.name,
        'ikun 结果',
      );

      final service = ref.read(appleMusicServiceProvider.notifier);
      await service.select(AppleMusicService.ceru);
      await ref.pump();
      await controller.search(keyword: '相同查询', source: MusicSource.am);
      expect(
        ref.read(searchControllerProvider).response?.list.single.name,
        '聆澜目录结果',
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            if (call.method == 'release') return null;
            final args = call.arguments as Map;
            expect(args['service'], 'ceru');
            expect(args['card'], 'fixture-ceru');
            expect(args['codec'], 'alac');
            expect(
              args['keyEndpoint'],
              'https://source.shiqianjiang.cn/api/music/key',
            );
            return {
              'url': 'http://127.0.0.1:12345/fixture.m4a',
              'timings': {'playlistMs': 100, 'indexMs': 400},
            };
          });
      final resolver = ref.read(
        Provider(
          (scope) => readMusicUrlResolverForTrack(scope, MusicSource.am),
        ),
      );
      await service.select(AppleMusicService.ikun);
      await ref.pump();
      final result = await resolver.useFirstAvailable(
        music: _song,
        quality: Quality.flac,
        use: (source, url) async {
          await url.release!();
          return source.id;
        },
      );
      expect(result.value, 'builtin-ceru-apple-music');
      expect(requests.where((route) => route.startsWith('c.wwwweb.top')), [
        'c.wwwweb.top/music/search',
        'c.wwwweb.top/music/search',
      ]);
      expect(requests.last, 'source.shiqianjiang.cn/api/music/url');
    },
  );

  for (final type in [
    DioExceptionType.receiveTimeout,
    DioExceptionType.connectionError,
  ]) {
    test('Ceru bounds quality attempts after ${type.name}', () async {
      final qualities = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              qualities.add(request.uri.queryParameters['quality']!);
              expect(request.cancelToken != null, qualities.length > 1);
              handler.reject(DioException(requestOptions: request, type: type));
            },
          ),
        );
      final ref = await container(dio: dio, service: 'ceru', hasCeru: true);
      await expectLater(
        ref
            .read(musicUrlResolverProvider)
            .useFirstAvailable(
              music: _song,
              quality: Quality.hires,
              use: (_, _) async =>
                  fail('a failed lookup cannot reach the player'),
            ),
        throwsA(isA<MusicSourceFallbackException>()),
      );
      expect(qualities, [
        'hires',
        if (type == DioExceptionType.receiveTimeout) 'flac',
      ]);
    });
  }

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
  _Card([this.card = 'fixture-card']);

  final String? card;

  @override
  Future<String?> build() async => card;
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

Dio _publicCatalogueDio() {
  const playlist = {
    'id': 'pl.example',
    'attributes': {'name': '公开歌单'},
  };
  return Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          expect(request.headers['X-Api-Key'], isNull);
          final Object data = switch (request.uri.path) {
            '/cn/browse' => '<script src="/assets/index.fixture.js"></script>',
            '/assets/index.fixture.js' =>
              'eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJBTVBXZWJQbGF5In0.fixture',
            '/v1/catalog/cn/search' => {
              'results': {
                'playlists': {
                  'data': [playlist],
                },
              },
            },
            '/v1/catalog/cn/playlists/pl.example' => {
              'data': [playlist],
            },
            '/v1/catalog/cn/playlists/pl.example/tracks' => {
              'data': [
                {
                  'id': '123',
                  'type': 'songs',
                  'attributes': {'name': '歌曲'},
                },
              ],
            },
            _ => throw StateError('Unexpected route ${request.uri.path}'),
          };
          handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200),
          );
        },
      ),
    );
}
