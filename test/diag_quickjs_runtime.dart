// Run with flutter test test/diag_quickjs_runtime.dart and
// FLUTTER_QJS_NEXT_LIBRARY pointing to the host's built QuickJS library.
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_source_runtime.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final _record = MusicSourceRecord(
  id: 'local',
  name: 'QuickJS',
  description: '',
  author: 'test',
  homepage: '',
  version: '1',
  origin: 'local',
  importedAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  capabilities: const {},
);

const _song = MusicInfo(
  id: 'track',
  name: 'Test',
  singer: '',
  source: MusicSource.kw,
  interval: '03:00',
  meta: MusicMeta(songId: 'track', albumName: '', qualitys: [], raw: {}),
  raw: {},
);

const _init = '''
lx.send('inited', { sources: {
  kw: {type: 'music', actions: ['musicUrl'], qualitys: ['128k']}
} });
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'QuickJS handles parallel update and playback, timers and HTTP',
    () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: '{"url":"https://audio.test/track.mp3"}',
              ),
            );
          },
        ),
      );
      final notices = <String>[];
      final player = MusicSourceRuntime(dio);
      final updates = MusicSourceRuntime(
        dio,
        onUpdate: (n) => notices.add(n.log),
      );
      addTearDown(player.disposeRuntime);
      addTearDown(updates.disposeRuntime);
      final capabilities = await player.load(_record, '''
      lx.on('request', () => new Promise((resolve, reject) => {
        setTimeout(() => lx.request('https://source.test/song', (err, res, body) =>
          err ? reject(err) : resolve(body.url)), 5);
      }));
      $_init
    ''');
      expect(capabilities[MusicSource.kw], [Quality.k128]);
      final checking = updates.checkForUpdates(_record, '''
      lx.request('https://source.test/version', (err, res, body) =>
        lx.send('updateAlert', {updateUrl: body.url, log: '新版本'}));
      $_init
    ''');
      Future<String> resolve() async =>
          (await player.resolve(music: _song, quality: Quality.k128)).url;
      expect(await resolve(), 'https://audio.test/track.mp3');
      await checking;
      expect(notices, ['新版本']);
      expect(await resolve(), 'https://audio.test/track.mp3');
    },
  );

  test(
    'a stalled JS Promise releases the worker for the next source',
    () async {
      final runtime = MusicSourceRuntime(Dio());
      addTearDown(runtime.disposeRuntime);
      await runtime.load(_record, '''
      lx.on('request', () => new Promise(() => {}));
      $_init
    ''');
      await expectLater(
        runtime.resolve(music: _song, quality: Quality.k128),
        throwsA(
          isA<MusicSourceRuntimeException>().having(
            (e) => e.message,
            'message',
            '音源解析超时',
          ),
        ),
      );
      final result = await runtime.resolveWithSource(
        record: _record,
        music: _song,
        quality: Quality.k128,
        script:
            '''
        lx.on('request', () => 'https://audio.test/recovered.mp3');
        $_init
      ''',
      );
      expect(result.url, 'https://audio.test/recovered.mp3');
    },
  );

  test(
    'QuickJS recovers from invalid JS and supports LX crypto helpers',
    () async {
      final runtime = MusicSourceRuntime(Dio());
      addTearDown(runtime.disposeRuntime);
      await expectLater(
        runtime.load(_record, 'function ('),
        throwsA(isA<MusicSourceRuntimeException>()),
      );
      final result = await runtime.resolveWithSource(
        record: _record,
        music: _song,
        quality: Quality.k128,
        script:
            '''
        const {crypto, buffer} = lx.utils;
        const hex = b => buffer.bufToString(b, 'hex');
        const key = 'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCzOf0q817jvrIan2iKzYyz3YAl' +
          'io8LWpnkkjou1OUMqTYn4blNHTO/wF4CwiENW3i3DeLp9CVeWKao3zDyb+v4cdSX' +
          'qg3lVIgpuAqDlm+IC6l/QIArgym2BMC2IlEeminzl/SPnw1IBinCbJhB2eu7MB05' +
          'Xo9qpmXNcWZ0buTSWQIDAQAB';
        lx.on('request', async () => {
          const aes = crypto.aesEncrypt('', 'aes-128-cbc', '0123456789abcdef', 'abcdefghijklmnop');
          const rsa = crypto.rsaEncrypt('demo', key);
          return {url: 'https://audio.test/' + crypto.md5('abc') + '/' + hex(aes),
                  fileName: hex(rsa).slice(0, 32) + '.mp3'};
        });
        $_init
      ''',
      );
      expect(
        result.url,
        'https://audio.test/900150983cd24fb0d6963f7d28e17f72/81d85eb71572546388af4c0c3d637914',
      );
      expect(result.fileName, '40485d4649c13ed6ead296d0550a5458.mp3');
    },
  );

  test(
    'QuickJS catches obfuscator recursion inside stack limit without SIGSEGV',
    () async {
      final runtime = MusicSourceRuntime(Dio());
      addTearDown(runtime.disposeRuntime);
      final capabilities = await runtime.load(_record, '''
        (function antiDebug() {
          function recurse(n) {
            if (('' + n / n).length !== 1 || n % 20 === 0) {
              debugger;
            }
            recurse(++n);
          }
          try {
            recurse(0);
          } catch (_) {}
        })();
        lx.on('request', () => 'https://audio.test/survived-recursion.mp3');
        $_init
      ''');
      expect(capabilities[MusicSource.kw], [Quality.k128]);
      final result = await runtime.resolve(music: _song, quality: Quality.k128);
      expect(result.url, 'https://audio.test/survived-recursion.mp3');

      await expectLater(
        runtime.load(_record, '''
          (function crash() { crash(); })();
          $_init
        '''),
        throwsA(
          isA<MusicSourceRuntimeException>().having(
            (error) => error.message,
            'message',
            contains('stack overflow'),
          ),
        ),
      );
    },
  );
}
