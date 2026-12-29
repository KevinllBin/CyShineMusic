import 'dart:async';
import 'dart:convert';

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
import 'package:cy_shine_music/core/music_sources/apple_cbcs_decoder.dart';
import 'package:cy_shine_music/core/music_sources/apple_cbcs_stream_server.dart';
import 'package:cy_shine_music/core/music_sources/apple_music_resolver.dart';
import 'package:cy_shine_music/core/music_sources/ikun_direct_source.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_url_resolver.dart';
import 'package:cy_shine_music/core/music_sources/qmc2_stream_server.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/music_url.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
import 'package:cy_shine_music/core/sdk/catalog/ceru_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/catalog/ikun_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/internal/builders.dart';
import 'package:cy_shine_music/core/storage/apple_music_card_store.dart';
import 'package:cy_shine_music/core/storage/ikun_card_store.dart';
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
        ceruAppleMusicCardProvider.overrideWith(_Card.new),
        musicSourceControllerProvider.overrideWith(_NoJsSources.new),
        if (dio != null)
          appleMusicCatalogProvider.overrideWithValue(AppleMusicCatalog(dio)),
        if (dio != null)
          ceruAppleMusicClientProvider.overrideWithValue(
            CeruAppleMusicClient(dio),
          ),
      ],
    );
    addTearDown(result.dispose);
    await result.read(ceruAppleMusicCardProvider.future);
    return result;
  }

  test(
    'restores apple_music_service preference and keeps Ceru card migration',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ikun'});
      FlutterSecureStorage.setMockInitialValues({
        'apple_music_linglan_card': 'fixture-old-ceru',
        'apple_music_ikun_card': 'fixture-retired-card',
      });
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final prefs = await SharedPreferences.getInstance();
      final ref = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(ref.dispose);

      expect(
        ref.read(settingsProvider).appleMusicService,
        AppleMusicService.ikun,
      );
      expect(
        await ref.read(ceruAppleMusicCardProvider.future),
        'fixture-old-ceru',
      );
      await const FlutterSecureStorage().write(
        key: 'apple_music_ceru_card',
        value: 'fixture-current-ceru',
      );
      ref.invalidate(ceruAppleMusicCardProvider);
      expect(
        await ref.read(ceruAppleMusicCardProvider.future),
        'fixture-current-ceru',
      );

      await ref.read(ceruAppleMusicCardProvider.notifier).clear();
      ref.invalidate(ceruAppleMusicCardProvider);
      expect(await ref.read(ceruAppleMusicCardProvider.future), isNull);

      await ref
          .read(settingsProvider.notifier)
          .setAppleMusicService(AppleMusicService.ceru);
      await expectLater(
        ref.read(musicUrlResolverProvider).highestQualityFor(_song),
        throwsA(
          isA<AppleMusicException>().having(
            (error) => error.message,
            'message',
            appleMusicCardRequiredMessage,
          ),
        ),
      );
    },
  );

  test('a replacement Ceru card is stored only after validation', () async {
    FlutterSecureStorage.setMockInitialValues({
      'apple_music_ceru_card': 'fixture-old-ceru',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    var acceptCard = false;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.uri.host, 'source.shiqianjiang.cn');
            expect(request.uri.path, '/api/music/url');
            expect(request.headers['X-Api-Key'], 'fixture-new-ceru');
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: acceptCard
                    ? <String, dynamic>{
                        'code': 200,
                        'url': 'https://audio.example.com/track.m3u8',
                      }
                    : <String, dynamic>{'code': 403},
              ),
            );
          },
        ),
      );
    addTearDown(dio.close);
    final ref = ProviderContainer(
      overrides: [
        ceruAppleMusicClientProvider.overrideWithValue(
          CeruAppleMusicClient(dio),
        ),
      ],
    );
    addTearDown(ref.dispose);
    await ref.read(ceruAppleMusicCardProvider.future);
    final store = ref.read(ceruAppleMusicCardProvider.notifier);

    await expectLater(
      store.save('fixture-new-ceru'),
      throwsA(isA<AppleMusicException>()),
    );
    const storage = FlutterSecureStorage();
    expect(
      await storage.read(key: 'apple_music_ceru_card'),
      'fixture-old-ceru',
    );
    expect(
      await ref.read(ceruAppleMusicCardProvider.future),
      'fixture-old-ceru',
    );

    acceptCard = true;
    await store.save('  fixture-new-ceru  ');
    expect(
      await storage.read(key: 'apple_music_ceru_card'),
      'fixture-new-ceru',
    );
    expect(
      await ref.read(ceruAppleMusicCardProvider.future),
      'fixture-new-ceru',
    );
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
      await ref.read(ceruAppleMusicCardProvider.notifier).clear();
      expect(await ref.read(ceruAppleMusicCardProvider.future), isNull);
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
      expect((await api.getLyric(musicInfo: _song)).lyric, isEmpty);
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
          ceruAppleMusicCardProvider.overrideWith(_Card.new),
        ],
      );
      addTearDown(restored.dispose);
      expect(
        restored.read(settingsProvider).defaultSearchSource,
        MusicSource.am,
      );
      expect(restored.read(searchControllerProvider).source, MusicSource.am);

      await restored.read(ceruAppleMusicCardProvider.future);
      await restored.read(ceruAppleMusicCardProvider.notifier).clear();
      expect(restored.read(searchControllerProvider).source, MusicSource.am);
      await restored
          .read(settingsProvider.notifier)
          .setSearchSourceEnabled(MusicSource.am, false);
      expect(restored.read(searchControllerProvider).source, MusicSource.all);
    },
  );

  test(
    'AM search uses the public catalogue and only Ceru receives the playback card',
    () async {
      final requests = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              final host = request.uri.host;
              final path = request.uri.path;
              requests.add('$host$path');
              if (host == 'source.shiqianjiang.cn') {
                expect(request.headers['X-Api-Key'], 'fixture-ceru');
              } else {
                expect(request.headers['X-Api-Key'], isNull);
              }
              final Object data = switch (path) {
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
                          'attributes': {'name': '公开目录结果'},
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
      final ref = await container(dio: dio);
      final controller = ref.read(searchControllerProvider.notifier);
      controller.setCategory(SearchCategory.songs);
      await controller.search(keyword: '相同查询', source: MusicSource.am);
      expect(
        ref.read(searchControllerProvider).response?.list.single.name,
        '公开目录结果',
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
      final resolver = ref.read(musicUrlResolverProvider);
      final result = await resolver.useFirstAvailable(
        music: _song,
        quality: Quality.flac,
        use: (source, url) async {
          await url.release!();
          return source.id;
        },
      );
      expect(result.value, 'builtin-ceru-apple-music');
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
      final ref = await container(dio: dio);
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

  test(
    'Ceru falls back to pure-Dart CBCS server when native channel is absent',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);

      final fakeServer = _FakeCbcsServer();
      final keyCalls = <Map<String, dynamic>>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (request.uri.path == '/api/music/url') {
                handler.resolve(
                  Response(
                    requestOptions: request,
                    statusCode: 200,
                    data: <String, dynamic>{
                      'code': 200,
                      'adamId': '123',
                      'codec': 'alac',
                      'url': 'https://audio.example.com/media.m3u8',
                      'keyEndpoint': '/api/music/key',
                    },
                  ),
                );
                return;
              }
              if (request.uri.path == '/api/music/key') {
                final payload = Map<String, dynamic>.from(request.data as Map);
                keyCalls.add(payload);
                final isSentinel = payload['musicId'] == '0';
                handler.resolve(
                  Response(
                    requestOptions: request,
                    statusCode: 200,
                    data: <String, dynamic>{
                      'code': 200,
                      'data': isSentinel
                          ? {
                              'arch': 'aes128cbc',
                              'key': base64.encode(List<int>.filled(16, 1)),
                              'iv': base64.encode(List<int>.filled(16, 2)),
                            }
                          : {
                              'ctx': base64.encode(List<int>.filled(0x8000, 0)),
                              'state': base64.encode(
                                List<int>.filled(0x2000, 0),
                              ),
                              'rcx': '0x0',
                              'rax': '0x0',
                              'rdx': '0x0',
                              'r9': '0x0',
                              'rbp': '0x0',
                            },
                    },
                  ),
                );
                return;
              }
              handler.reject(DioException(requestOptions: request));
            },
          ),
        );
      addTearDown(dio.close);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final ref = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ceruAppleMusicCardProvider.overrideWith(_Card.new),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          ceruAppleMusicClientProvider.overrideWithValue(
            CeruAppleMusicClient(dio),
          ),
          ceruAppleCbcsServerProvider.overrideWithValue(fakeServer),
        ],
      );
      addTearDown(ref.dispose);
      await ref.read(ceruAppleMusicCardProvider.future);

      final result = await ref
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: _song,
            quality: Quality.flac,
            use: (source, url) async {
              expect(url.url, 'http://127.0.0.1:44444/tok123.m4a');
              expect(url.fileName, 'stream.m4a');
              await url.release!();
              return source.id;
            },
          );
      expect(result.value, 'builtin-ceru-apple-music');
      expect(fakeServer.registeredUrl, 'https://audio.example.com/media.m3u8');
      expect(fakeServer.registeredCodec, 'alac');
      expect(fakeServer.releasedTokens, ['tok123']);
      expect(keyCalls, [
        {
          'source': 'am',
          'musicId': '0',
          'uri': 'skd://itunes.apple.com/P000000000/s1/e1',
        },
        {
          'source': 'am',
          'musicId': '123',
          'uri': 'skd://itunes.apple.com/P123/c1',
        },
      ]);
    },
  );

  _registerStrictServiceIsolationTests();
}

void _registerStrictServiceIsolationTests() {
  test(
    'ceru mode strictly isolates search, lyrics, playback, and capabilities from ikun',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ceru'});
      final prefs = await SharedPreferences.getInstance();
      var ikunPostCalls = 0;
      var ikunResolveCalls = 0;
      final fakeIkunDirect = _FakeIkunDirectClient(
        onResolve: () {
          ikunResolveCalls++;
          throw StateError('ikun resolve must not be called in ceru mode');
        },
        onPost: () {
          ikunPostCalls++;
          throw StateError('ikun post must not be called in ceru mode');
        },
      );
      final ceruFailDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
      addTearDown(ceruFailDio.close);

      final ref = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ceruAppleMusicCardProvider.overrideWith(_Card.new),
          ikunCardProvider.overrideWith(_IkunCard.new),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          appleMusicCatalogProvider.overrideWithValue(
            AppleMusicCatalog(_publicCatalogueDio()),
          ),
          ceruAppleMusicClientProvider.overrideWithValue(
            CeruAppleMusicClient(ceruFailDio),
          ),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(fakeIkunDirect),
          ikunAppleMusicClientProvider.overrideWithValue(
            IkunAppleMusicClient(fakeIkunDirect.request),
          ),
        ],
      );
      addTearDown(ref.dispose);
      await ref.read(musicSourceControllerProvider.future);
      await ref.read(ceruAppleMusicCardProvider.future);
      await ref.read(ikunCardProvider.future);

      // Ceru failure must NOT fall back to ikun.
      await expectLater(
        ref
            .read(musicUrlResolverProvider)
            .useFirstAvailable(
              music: _song,
              quality: Quality.flac,
              use: (_, _) async => fail('must not succeed'),
            ),
        throwsA(isA<MusicSourceFallbackException>()),
      );
      expect(ikunResolveCalls, 0);
      expect(ikunPostCalls, 0);

      // Removing Ceru card disables AM even while ikun card remains set (and wy stays available).
      await ref.read(ceruAppleMusicCardProvider.notifier).clear();
      expect(await ref.read(ceruAppleMusicCardProvider.future), isNull);
      expect(await ref.read(ikunCardProvider.future), 'fixture-ikun');
      final capabilities = ref.read(downloadCapabilitiesProvider).requireValue;
      expect(capabilities.isAvailable(MusicSource.am), isFalse);
      expect(capabilities.isAvailable(MusicSource.wy), isTrue);

      await expectLater(
        ref.read(musicUrlResolverProvider).highestQualityFor(_song),
        throwsA(
          isA<AppleMusicException>().having(
            (e) => e.message,
            'message',
            appleMusicCardRequiredMessage,
          ),
        ),
      );
      expect((await ref.read(musicApiProvider).getLyric(musicInfo: _song)).lyric, isEmpty);
      expect(ikunPostCalls, 0);
    },
  );

  test(
    'ikun mode strictly isolates search, details, lyrics, playback, and capabilities from ceru',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ikun'});
      final prefs = await SharedPreferences.getInstance();
      final ikunOperations = <IkunOperation>[];
      var ikunResolveCalls = 0;
      var ceruHits = 0;
      final ceruDio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              ceruHits++;
              handler.reject(
                DioException(
                  requestOptions: request,
                  type: DioExceptionType.connectionError,
                ),
              );
            },
          ),
        );
      addTearDown(ceruDio.close);

      final fakeIkunDirect = _FakeIkunDirectClient(
        onResolve: () {
          ikunResolveCalls++;
          throw const IkunDirectException('ikun failed');
        },
        onPost: () {},
        handler: ({required operation, required arguments}) async {
          ikunOperations.add(operation);
          if (operation == IkunOperation.search && arguments['type'] == 'song') {
            return {
              'code': 200,
              'hasNext': false,
              'total': 1,
              'data': [
                {'id': '123', 'name': 'ikun 结果', 'artist': '歌手'},
              ],
            };
          }
          if (operation == IkunOperation.search && arguments['type'] == 'album') {
            return {
              'code': 200,
              'hasNext': false,
              'total': 1,
              'data': [
                {'id': '456', 'name': 'ikun 专辑', 'artistName': '歌手'},
              ],
            };
          }
          if (operation == IkunOperation.album) {
            return {
              'code': 200,
              'hasNext': false,
              'total': 1,
              'info': {'id': '456', 'name': 'ikun 专辑'},
              'data': [
                {'id': '123', 'name': 'ikun 曲目', 'artist': '歌手'},
              ],
            };
          }
          if (operation == IkunOperation.lyrics) {
            return {
              'code': 200,
              'data': {'lyric': '[00:01.000]ikun lyric'},
            };
          }
          throw StateError('Unexpected ikun operation $operation');
        },
      );

      final ref = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ceruAppleMusicCardProvider.overrideWith(_Card.new),
          ikunCardProvider.overrideWith(_IkunCard.new),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          appleMusicCatalogProvider.overrideWithValue(AppleMusicCatalog(ceruDio)),
          ceruAppleMusicClientProvider.overrideWithValue(CeruAppleMusicClient(ceruDio)),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(fakeIkunDirect),
          ikunAppleMusicClientProvider.overrideWithValue(
            IkunAppleMusicClient(fakeIkunDirect.request),
          ),
        ],
      );
      addTearDown(ref.dispose);
      await ref.read(musicSourceControllerProvider.future);
      await ref.read(ceruAppleMusicCardProvider.future);
      await ref.read(ikunCardProvider.future);

      final api = ref.read(musicApiProvider);
      final songResp = await api.searchMusic(
        keyword: 'test',
        source: MusicSource.am,
      );
      expect(songResp.list.single.name, 'ikun 结果');

      final albumResp = await api.searchContent(
        keyword: 'test',
        source: MusicSource.am,
        category: SearchCategory.albums,
      );
      expect(albumResp.catalog[SearchCategory.albums]!.single.summary.name, 'ikun 专辑');

      final albumDetail = await api.getCollection(
        source: MusicSource.am,
        id: '456',
        kind: OnlineCollectionKind.album,
      );
      expect(albumDetail.tracks.single.name, 'ikun 曲目');

      final playlistSearch = await api.searchContent(
        keyword: 'test',
        source: MusicSource.am,
        category: SearchCategory.playlists,
      );
      expect(playlistSearch.catalog, isEmpty);
      expect(playlistSearch.notices, isNotEmpty);

      await expectLater(
        api.parsePlaylist(input: 'pl.example', source: MusicSource.am),
        throwsA(isA<AppleMusicException>()),
      );

      final lyric = await api.getLyric(musicInfo: _song);
      expect(lyric.lyric, '[00:01.000]ikun lyric');

      // ikun playback failure must NOT fall back to Ceru.
      await expectLater(
        ref
            .read(musicUrlResolverProvider)
            .useFirstAvailable(
              music: _song,
              quality: Quality.flac,
              use: (_, _) async => fail('must not succeed'),
            ),
        throwsA(isA<MusicSourceFallbackException>()),
      );
      expect(ikunResolveCalls, greaterThan(0));
      expect(ceruHits, 0);
      expect(ikunOperations, containsAll([
        IkunOperation.search, IkunOperation.album, IkunOperation.lyrics,
      ]));

      // Removing ikun card disables AM even while Ceru card remains set.
      await ref.read(ikunCardProvider.notifier).clear();
      expect(await ref.read(ceruAppleMusicCardProvider.future), 'fixture-ceru');
      expect(
        ref.read(downloadCapabilitiesProvider).requireValue.isAvailable(MusicSource.am),
        isFalse,
      );
      await expectLater(
        ref.read(musicUrlResolverProvider).highestQualityFor(_song),
        throwsA(
          isA<AppleMusicException>().having(
            (e) => e.message,
            'message',
            ikunCardRequiredMessage,
          ),
        ),
      );
      expect((await ref.read(musicApiProvider).getLyric(musicInfo: _song)).lyric, isEmpty);
      expect(ceruHits, 0);
    },
  );
}

class _IkunCard extends IkunCardStore {
  @override
  Future<String?> build() async => 'fixture-ikun';
  @override
  Future<void> clear() async {
    state = const AsyncData(null);
  }
}

class _FakeIkunDirectClient extends IkunDirectClient {
  _FakeIkunDirectClient({
    required this.onResolve,
    required this.onPost,
    this.handler,
  }) : super(
         dio: Dio(),
         streamServer: Qmc2StreamServer(),
         appVersion: '1.0.0',
       );

  final void Function() onResolve;
  final void Function() onPost;
  final IkunPost? handler;

  @override
  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
    required String card,
  }) async {
    onResolve();
    throw const IkunDirectException('unreachable');
  }

  @override
  Future<Map<String, dynamic>> request({
    required IkunOperation operation,
    required Map<String, dynamic> arguments,
  }) async {
    onPost();
    if (handler != null) return handler!(operation: operation, arguments: arguments);
    throw const IkunDirectException('unreachable');
  }
}

class _FakeCbcsServer extends AppleCbcsStreamServer {
  String? registeredUrl;
  String? registeredCodec;
  final List<String> releasedTokens = [];

  @override
  Future<String> register({
    required String playlistUrl,
    String? codec,
    required Future<AppleTemplateDecryptor> Function(String keyUri)
    fetchTemplate,
    bool Function()? isCancelled,
  }) async {
    registeredUrl = playlistUrl;
    registeredCodec = codec;
    final t1 = await fetchTemplate('skd://itunes.apple.com/P000000000/s1/e1');
    final t2 = await fetchTemplate('skd://itunes.apple.com/P123/c1');
    t1.dispose();
    t2.dispose();
    return 'http://127.0.0.1:44444/tok123.m4a';
  }

  @override
  Future<void> release(String token) async {
    releasedTokens.add(token);
  }
}

class _Card extends AppleMusicCardStore {
  @override
  Future<String?> build() async => 'fixture-ceru';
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
        requested.add(request.uri.queryParameters['quality']!);
        handler.resolve(
          Response(
            requestOptions: request,
            statusCode: 200,
            data: <String, dynamic>{
              'code': 200,
              'adamId': '123',
              'url': 'https://example.com/track.m3u8',
              'keyEndpoint': '/api/music/key',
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
