import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/app_info.dart';
import 'package:cy_shine_music/core/models/apple_music_service.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/music_url.dart';
import 'package:cy_shine_music/core/music_sources/ikun_direct_source.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_source_runtime.dart';
import 'package:cy_shine_music/core/music_sources/music_source_store.dart';
import 'package:cy_shine_music/core/music_sources/music_url_resolver.dart';
import 'package:cy_shine_music/core/music_sources/qmc2_stream_server.dart';
import 'package:cy_shine_music/core/sdk/catalog/ceru_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/internal/builders.dart';
import 'package:cy_shine_music/core/services/m4a_frame_guard.dart';
import 'package:cy_shine_music/core/storage/apple_music_card_store.dart';
import 'package:cy_shine_music/core/storage/ikun_card_store.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/music_sources/music_source_action_guard.dart';

const _channel = MethodChannel('cy_shine_music/apple_music_stream');
final _amSong = buildMusicInfo(
  name: 'AM Song',
  singer: 'Artist',
  source: MusicSource.am,
  songId: '1468058171',
  qualitys: const [],
);

final _workerTrackProvider = FutureProvider<MusicUrl>(
  (ref) => resolveIkunPlayback(
    ref: ref,
    music: _amSong,
    quality: Quality.flac,
    card: 'test-card',
  ),
);

@pragma('vm:entry-point')
IkunDirectClient _workerClient(ProviderContainer ref) {
  final events = ref.read(ikunWorkerTestEventsProvider);
  events.send(Isolate.current.debugName);
  return _WorkerIkunClient(events);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  test('ikunDirectSource declares Qishui and Apple Music capabilities', () {
    expect(ikunDirectSource.supports(MusicSource.qs), isTrue);
    expect(ikunDirectSource.supports(MusicSource.am), isTrue);
    expect(
      ikunDirectSource.qualitiesFor(MusicSource.qs),
      containsAll([Quality.atmos, Quality.hires, Quality.flac, Quality.k320]),
    );
    expect(ikunDirectSource.qualitiesFor(MusicSource.am), kAppleMusicQualities);
  });

  test(
    'downloadCapabilitiesProvider isolates AM by selected service',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ceru'});
      final prefs = await SharedPreferences.getInstance();
      final ceruMode = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          ceruAppleMusicCardProvider.overrideWith(_NoCeruCard.new),
          ikunCardProvider.overrideWith(_HasIkunCard.new),
        ],
      );
      addTearDown(ceruMode.dispose);
      await ceruMode.read(musicSourceControllerProvider.future);
      await ceruMode.read(ikunCardProvider.future);
      await ceruMode.read(ceruAppleMusicCardProvider.future);

      final ceruCaps = ceruMode.read(downloadCapabilitiesProvider).requireValue;
      expect(ceruCaps.isAvailable(MusicSource.qs), isTrue);
      expect(ceruCaps.isAvailable(MusicSource.am), isFalse);

      await ceruMode
          .read(settingsProvider.notifier)
          .setAppleMusicService(AppleMusicService.ikun);
      final ikunCaps = ceruMode.read(downloadCapabilitiesProvider).requireValue;
      expect(ikunCaps.isAvailable(MusicSource.qs), isTrue);
      expect(ikunCaps.isAvailable(MusicSource.am), isTrue);
      expect(ikunCaps.qualitiesFor(MusicSource.am), kAppleMusicQualities);
    },
  );

  test('AM routes to ikun when ikun service is selected', () async {
    SharedPreferences.setMockInitialValues({'apple_music_service': 'ikun'});
    final prefs = await SharedPreferences.getInstance();
    final fakeClient = _FakeIkunClient(succeedAt: {Quality.flac});
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicSourceControllerProvider.overrideWith(_NoJsSources.new),
        ceruAppleMusicCardProvider.overrideWith(_NoCeruCard.new),
        ikunCardProvider.overrideWith(_HasIkunCard.new),
        ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
        ikunDirectClientProvider.overrideWithValue(fakeClient),
      ],
    );
    addTearDown(container.dispose);
    await container.read(ikunCardProvider.future);
    await container.read(ceruAppleMusicCardProvider.future);

    final resolver = container.read(musicUrlResolverProvider);
    expect(await resolver.highestQualityFor(_amSong), Quality.flac);

    final result = await resolver.useFirstAvailable(
      music: _amSong,
      quality: Quality.flac,
      use: (source, url) async => '${source.id}:${url.url}',
    );
    expect(result.source.id, kIkunDirectSourceId);
    expect(result.value, '$kIkunDirectSourceId:http://127.0.0.1:9999/test.m4a');
    expect(fakeClient.attempts, [Quality.flac]);
  });

  test(
    'AM rejects a broken ALAC continuation and keeps the next valid quality',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ikun'});
      final prefs = await SharedPreferences.getInstance();
      final client = _FakeIkunClient(succeedAt: {Quality.flac, Quality.k320});
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ikunCardProvider.overrideWith(_HasIkunCard.new),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(client),
        ],
      );
      addTearDown(container.dispose);
      final result = await container
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: _amSong,
            quality: Quality.flac,
            use: (_, url) async {
              final lossless = url.type == Quality.flac;
              final second = lossless ? 0xe0 : 0x21;
              validateM4aFrames(
                Uint8List.fromList([0x20, 0, 0, 0, second, 0, 0]),
                const [4, 3],
                codec: lossless ? 'alac' : 'mp4a',
                fragment: 5,
              );
              return url.type;
            },
          );
      expect(result.source.id, kIkunDirectSourceId);
      expect(result.value, Quality.k320);
      expect(client.attempts, [Quality.flac, Quality.k320]);
    },
  );

  test(
    'AM does not fall back from ikun to Ceru when ikun is selected',
    () async {
      SharedPreferences.setMockInitialValues({'apple_music_service': 'ikun'});
      final prefs = await SharedPreferences.getInstance();
      final fakeClient = _FakeIkunClient(succeedAt: const {});
      var ceruCalls = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              ceruCalls++;
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'code': 200,
                    'data': {
                      'url': 'https://audio.example.com/master.m3u8',
                      'codec': 'alac',
                    },
                  },
                ),
              );
            },
          ),
        );
      addTearDown(dio.close);

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          ceruAppleMusicCardProvider.overrideWith(_HasCeruCard.new),
          ikunCardProvider.overrideWith(_HasIkunCard.new),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(fakeClient),
          ceruAppleMusicClientProvider.overrideWithValue(
            CeruAppleMusicClient(dio),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(ikunCardProvider.future);
      await container.read(ceruAppleMusicCardProvider.future);

      await expectLater(
        container
            .read(musicUrlResolverProvider)
            .useFirstAvailable(
              music: _amSong,
              quality: Quality.flac,
              use: (_, _) async => fail('must not fall back to Ceru'),
            ),
        throwsA(isA<MusicSourceFallbackException>()),
      );
      expect(fakeClient.attempts, [Quality.flac, Quality.k320]);
      expect(ceruCalls, 0);
    },
  );

  test(
    'AM still throws card required error when neither card is configured',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceControllerProvider.overrideWith(_NoJsSources.new),
          ceruAppleMusicCardProvider.overrideWith(_NoCeruCard.new),
          ikunCardProvider.overrideWith(_NoIkunCard.new),
        ],
      );
      addTearDown(container.dispose);
      await container.read(ikunCardProvider.future);
      await container.read(ceruAppleMusicCardProvider.future);

      await expectLater(
        container.read(musicUrlResolverProvider).highestQualityFor(_amSong),
        throwsA(
          isA<AppleMusicException>().having(
            (e) => e.message,
            'message',
            appleMusicCardRequiredMessage,
          ),
        ),
      );
    },
  );

  testWidgets(
    'ensureOnlineMusicSourcesAvailable checks only the selected AM service card',
    (tester) async {
      Future<bool> check({
        required AppleMusicService service,
        required bool withCeruCard,
        required bool withIkunCard,
      }) async {
        SharedPreferences.setMockInitialValues({
          'apple_music_service': service.code,
        });
        final prefs = await SharedPreferences.getInstance();
        late BuildContext capturedContext;
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            musicSourceControllerProvider.overrideWith(_NoJsSources.new),
            ceruAppleMusicCardProvider.overrideWith(
              withCeruCard ? _HasCeruCard.new : _NoCeruCard.new,
            ),
            ikunCardProvider.overrideWith(
              withIkunCard ? _HasIkunCard.new : _NoIkunCard.new,
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Builder(
                builder: (context) {
                  capturedContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        final result = await ensureOnlineMusicSourcesAvailable(
          capturedContext,
          const [MusicSource.am],
        );
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 500));
        return result;
      }

      expect(
        await check(
          service: AppleMusicService.ceru,
          withCeruCard: false,
          withIkunCard: true,
        ),
        isFalse,
      );
      expect(
        await check(
          service: AppleMusicService.ceru,
          withCeruCard: true,
          withIkunCard: false,
        ),
        isTrue,
      );
      expect(
        await check(
          service: AppleMusicService.ikun,
          withCeruCard: true,
          withIkunCard: false,
        ),
        isFalse,
      );
      expect(
        await check(
          service: AppleMusicService.ikun,
          withCeruCard: false,
          withIkunCard: true,
        ),
        isTrue,
      );
    },
  );

  test(
    'non-AM tries ikun direct before JS sources and falls back on failure',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final wySong = buildMusicInfo(
        name: 'WY Song',
        singer: 'Artist',
        source: MusicSource.wy,
        songId: '123456',
        qualitys: const [QualityOption(type: Quality.flac)],
      );
      final jsSource = MusicSourceRecord(
        id: 'js-wy-source',
        name: 'JS WY',
        description: 'desc',
        author: 'author',
        homepage: '',
        version: '1.0.0',
        origin: 'file',
        importedAt: DateTime.fromMillisecondsSinceEpoch(0),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        capabilities: const {
          MusicSource.wy: [Quality.flac],
        },
      );
      final order = <String>[];

      // 1. ikun direct succeeds -> JS source is never called.
      final okIkun = _FakeIkunClient(
        succeedAt: {Quality.flac},
        onAttempt: (_) => order.add(kIkunDirectSourceId),
      );
      final okRuntime = _FakeJsRuntime(
        onResolve: (id) {
          order.add(id);
          return MusicUrl(
            url: 'https://js.example/wy.flac',
            type: Quality.flac,
          );
        },
      );
      final okContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceControllerProvider.overrideWith(
            () => _SingleJsSource(jsSource),
          ),
          musicSourceStoreProvider.overrideWithValue(
            _FakeMusicSourceStore(prefs),
          ),
          musicSourceRuntimeProvider.overrideWithValue(okRuntime),
          ikunCardProvider.overrideWith(_HasIkunCard.new),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(okIkun),
        ],
      );
      addTearDown(okContainer.dispose);
      await okContainer.read(musicSourceControllerProvider.future);
      await okContainer.read(ikunCardProvider.future);

      final firstResult = await okContainer
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: wySong,
            quality: Quality.flac,
            use: (source, url) async => '${source.id}:${url.url}',
          );
      expect(firstResult.source.id, kIkunDirectSourceId);
      expect(order, [kIkunDirectSourceId]);

      // 2. ikun direct fails -> falls back to JS source at the same quality.
      order.clear();
      final failIkun = _FakeIkunClient(
        succeedAt: const {},
        onAttempt: (_) => order.add(kIkunDirectSourceId),
      );
      final failContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceControllerProvider.overrideWith(
            () => _SingleJsSource(jsSource),
          ),
          musicSourceStoreProvider.overrideWithValue(
            _FakeMusicSourceStore(prefs),
          ),
          musicSourceRuntimeProvider.overrideWithValue(okRuntime),
          ikunCardProvider.overrideWith(_HasIkunCard.new),
          ikunPlaybackIsolateEnabledProvider.overrideWithValue(false),
          ikunDirectClientProvider.overrideWithValue(failIkun),
        ],
      );
      addTearDown(failContainer.dispose);
      await failContainer.read(musicSourceControllerProvider.future);
      await failContainer.read(ikunCardProvider.future);

      final fallbackResult = await failContainer
          .read(musicUrlResolverProvider)
          .useFirstAvailable(
            music: wySong,
            quality: Quality.flac,
            use: (source, url) async => '${source.id}:${url.url}',
          );
      expect(fallbackResult.source.id, jsSource.id);
      expect(order, [kIkunDirectSourceId, jsSource.id]);
      expect(fallbackResult.attemptedSourceIds, [
        kIkunDirectSourceId,
        jsSource.id,
      ]);
    },
  );

  test(
    'two playback isolates and catalog share one handshake in flight',
    () async {
      final dio = Dio();
      final api = _CountingClient(dio);
      final pending = Completer<void>();
      var handshakes = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            expect(request.uri.scheme, 'https');
            expect(request.followRedirects, isFalse);
            expect(request.data.toString().contains('fixture-card'), isFalse);
            handshakes++;
            await pending.future;
            handler.resolve(
              Response<List<int>>(
                requestOptions: request,
                statusCode: 503,
                data: const [],
              ),
            );
          },
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appVersionProvider.overrideWithValue('1.0.0'),
          ikunDirectClientProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(dio.close);
      final tracks = FutureProvider.family<MusicUrl, Quality>(
        (ref, quality) => resolveIkunPlayback(
          ref: ref,
          music: _amSong,
          quality: quality,
          card: 'test',
        ),
      );
      final failed = throwsA(isA<IkunDirectException>());
      final calls = [
        expectLater(
          api.request(
            operation: IkunOperation.search,
            arguments: const {'card': 'fixture-card'},
          ),
          failed,
        ),
        expectLater(container.read(tracks(Quality.k320).future), failed),
        expectLater(container.read(tracks(Quality.flac).future), failed),
      ];
      await api.allPosted.future.timeout(const Duration(seconds: 5));
      pending.complete();
      await Future.wait(calls);
      expect(handshakes, ikunDirectAvailable ? 1 : 0);
      // A failed handshake is not kept in the slot.
      await expectLater(
        api.request(
          operation: IkunOperation.search,
          arguments: const {'card': 'fixture-card'},
        ),
        failed,
      );
      expect(handshakes, ikunDirectAvailable ? 2 : 0);
    },
  );

  test(
    'overlapping AM workers share two range slots and return them on errors',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      final ready = Completer<void>();
      var playlists = 0, requests = 0, active = 0, peak = 0;
      origin.listen((request) async {
        if (request.headers.value(HttpHeaders.rangeHeader) == null) {
          request.response.write('''#EXTM3U
#EXT-X-MAP:URI="track",BYTERANGE="100@0"
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://fixture"
#EXT-X-BYTERANGE:256@100
track
''');
          if (++playlists == 3) ready.complete();
        } else {
          requests++;
          active++;
          if (active > peak) peak = active;
          await ready.future;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          active--;
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final api = IkunDirectClient(
        dio: Dio(),
        streamServer: Qmc2StreamServer(),
        appVersion: '1.0.0',
        hostPost: ({required operation, required arguments}) async =>
            operation == IkunOperation.track
            ? {'code': 200, 'url': 'http://127.0.0.1:${origin.port}/track.m3u8'}
            : {'code': 404},
      );
      final scope = ProviderContainer(
        overrides: [
          appVersionProvider.overrideWithValue('1.0.0'),
          ikunDirectClientProvider.overrideWithValue(api),
        ],
      );
      addTearDown(scope.dispose);
      final tracks = FutureProvider.family<MusicUrl, Quality>(
        (ref, quality) => resolveIkunPlayback(
          ref: ref,
          music: _amSong,
          quality: quality,
          card: 'test',
        ),
      );
      await Future.wait([
        for (final quality in kAppleMusicQualities)
          expectLater(
            scope.read(tracks(quality).future),
            throwsA(isA<Exception>()),
          ),
      ]).timeout(const Duration(seconds: 5));
      expect(requests, 6); // initialization and first audio range per worker
      expect(peak, 2);
      expect(active, 0);
    },
  );

  test('AM keeps its client alive in a separate playback isolate', () async {
    final events = ReceivePort();
    final subscription = events.listen(null);
    final messages = <String>[];
    subscription.onData((event) => messages.add(event.toString()));
    addTearDown(subscription.cancel);
    final container = ProviderContainer(
      overrides: [
        appVersionProvider.overrideWithValue('1.0.0'),
        ikunWorkerTestEventsProvider.overrideWithValue(events.sendPort),
        ikunPlaybackClientProvider.overrideWithValue(_workerClient),
      ],
    );
    addTearDown(container.dispose);

    final track = await container.read(_workerTrackProvider.future);
    expect(messages, ['audio-source']);
    expect(track.type, Quality.flac);

    // The worker lives until release, keeping its CBCS server off the UI
    // isolate during prefetching, playback, and seeks.
    await track.release?.call();
    expect(messages, ['audio-source', 'released']);
    await subscription.cancel();
    events.close();
  });
}

class _CountingClient extends IkunDirectClient {
  _CountingClient(Dio dio)
    : super(dio: dio, streamServer: Qmc2StreamServer(), appVersion: '1.0.0');

  int calls = 0;
  final allPosted = Completer<void>();

  @override
  Future<Map<String, dynamic>> request({
    required IkunOperation operation,
    required Map<String, dynamic> arguments,
  }) {
    if (++calls == 3) allPosted.complete();
    return super.request(operation: operation, arguments: arguments);
  }
}

class _WorkerIkunClient extends IkunDirectClient {
  _WorkerIkunClient(this.events)
    : super(dio: Dio(), streamServer: Qmc2StreamServer(), appVersion: '1.0.0');

  final SendPort events;

  @override
  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
    required String card,
  }) async {
    if (card.isNotEmpty) throw StateError('Card crossed the worker boundary');
    return MusicUrl(
      url: 'http://127.0.0.1:9999/test.m4a',
      type: quality,
      release: () async => events.send('released'),
    );
  }
}

class _FakeIkunClient extends IkunDirectClient {
  _FakeIkunClient({required this.succeedAt, this.onAttempt})
    : super(dio: Dio(), streamServer: Qmc2StreamServer(), appVersion: '1.0.0');

  final Set<Quality> succeedAt;
  final void Function(Quality quality)? onAttempt;
  final List<Quality> attempts = [];

  @override
  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
    required String card,
  }) async {
    attempts.add(quality);
    onAttempt?.call(quality);
    if (!succeedAt.contains(quality)) {
      throw const IkunDirectException('mock failure');
    }
    return MusicUrl(
      url: 'http://127.0.0.1:9999/test.m4a',
      type: quality,
      fileName: 'stream.m4a',
    );
  }
}

class _SingleJsSource extends MusicSourceController {
  _SingleJsSource(this.record);
  final MusicSourceRecord record;

  @override
  Future<MusicSourceState> build() async =>
      MusicSourceState(records: [record], enabledIds: [record.id]);
}

class _FakeMusicSourceStore extends MusicSourceStore {
  _FakeMusicSourceStore(super.preferences);

  @override
  Future<String> readScript(String id) async => '// mock script';
}

class _FakeJsRuntime extends MusicSourceRuntime {
  _FakeJsRuntime({required this.onResolve}) : super(Dio());

  final MusicUrl Function(String sourceId) onResolve;

  @override
  Future<MusicUrl> resolveWithSource({
    required MusicSourceRecord record,
    required String script,
    required MusicInfo music,
    required Quality quality,
  }) async => onResolve(record.id);
}

class _NoJsSources extends MusicSourceController {
  @override
  Future<MusicSourceState> build() async =>
      const MusicSourceState(records: [], enabledIds: []);
}

class _NoCeruCard extends AppleMusicCardStore {
  @override
  Future<String?> build() async => null;
}

class _HasCeruCard extends AppleMusicCardStore {
  @override
  Future<String?> build() async => 'fixture-ceru';
}

class _NoIkunCard extends IkunCardStore {
  @override
  Future<String?> build() async => null;
}

class _HasIkunCard extends IkunCardStore {
  @override
  Future<String?> build() async => 'fixture-ikun';
}
