import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:test/test.dart';

import 'package:cy_shine_music/core/models/apple_music_service.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/online_collection_kind.dart';
import 'package:cy_shine_music/core/models/search_category.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
import 'package:cy_shine_music/core/sdk/catalog/ceru_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/catalog/ikun_apple_music_client.dart';
import 'package:ikun_sdk/ikun_sdk.dart' show IkunOperation;
import 'package:cy_shine_music/core/sdk/internal/apple_lyrics.dart';
import 'package:cy_shine_music/core/sdk/internal/builders.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';

const _card = 'test-card-must-not-leak';

void main() {
  test(
    'Apple song search uses the public catalogue and keeps song IDs',
    () async {
      final catalog = _catalog((request) {
        expect(request.uri.host, 'amp-api.music.apple.com');
        expect(request.uri.path, '/v1/catalog/cn/search');
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer $_webToken');
        expect(request.headers['X-Api-Key'], isNull);
        expect(request.followRedirects, isFalse);
        expect(request.uri.queryParameters, {
          'term': '歌曲',
          'types': 'songs',
          'limit': '25',
          'offset': '25',
          'extend[songs]': 'audioTraits',
        });
        return {
          'results': {
            'songs': {
              'next': '/v1/catalog/cn/search?offset=50',
              'data': [_song('1721450037'), _song('bad-id')],
            },
          },
        };
      });
      final result = await catalog.searchSongs('歌曲', 2, 30);
      expect(result.songs.single.id, 'am_1721450037');
      expect(result.songs.single.meta.songId, '1721450037');
      expect(result.songs.single.interval, '04:57');
      expect(result.songs.single.sortedQualities.map((q) => q.type), [
        Quality.flac,
        Quality.k320,
      ]);
      expect(result.hasMore, isTrue);
    },
  );

  test(
    'AppleMusicCatalog respects the configured storefront for token and search',
    () async {
      final visited = <String>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              visited.add('${request.uri.host}${request.uri.path}');
              final Object data = switch (request.uri.path) {
                '/hk/browse' =>
                  '<script src="/assets/index.fixture.js"></script>',
                '/assets/index.fixture.js' => _webToken,
                '/v1/catalog/hk/search' => {
                  'results': {
                    'songs': {
                      'data': [_song('1468058171')],
                    },
                  },
                },
                _ => throw StateError('Unexpected path: ${request.uri.path}'),
              };
              handler.resolve(
                Response(requestOptions: request, statusCode: 200, data: data),
              );
            },
          ),
        );
      addTearDown(dio.close);
      final catalog = AppleMusicCatalog(dio, storefront: 'hk');
      final result = await catalog.searchSongs('Cruel Summer', 1, 10);
      expect(result.songs.single.meta.songId, '1468058171');
      expect(visited, [
        'music.apple.com/hk/browse',
        'music.apple.com/assets/index.fixture.js',
        'amp-api.music.apple.com/v1/catalog/hk/search',
      ]);
    },
  );

  test(
    'album detail follows pages, deduplicates and respects track limit',
    () async {
      const tracksPath = '/v1/catalog/cn/albums/100/tracks';
      final offsets = <int>[];
      final catalog = _catalog((request) {
        if (request.uri.path == '/v1/catalog/cn/albums/100') {
          return {
            'data': [
              {
                'id': '100',
                'attributes': {'name': '专辑', 'trackCount': 50},
              },
            ],
          };
        }
        expect(request.uri.path, tracksPath);
        final offset = int.parse(request.uri.queryParameters['offset'] ?? '0');
        offsets.add(offset);
        return {
          'next': '$tracksPath?offset=${offset + 2}',
          'data': offset == 0
              ? [_song('1'), _song('2')]
              : [_song('2'), _song('3'), _song('4')],
        };
      });
      final detail = await catalog.detail(
        '100',
        kind: OnlineCollectionKind.album,
        maxTracks: 3,
      );
      expect(offsets, [0, 2]);
      expect(detail.tracks.map((song) => song.meta.songId), ['1', '2', '3']);
      expect(detail.name, '专辑');
      expect(detail.totalTracks, 50);
    },
  );

  test(
    'public playlist search returns artwork, curator and catalogue ID',
    () async {
      final catalog = _catalog((request) {
        expect(request.uri.queryParameters['types'], 'playlists');
        expect(request.uri.queryParameters['term'], '华语');
        return {
          'results': {
            'playlists': {
              'data': [
                {
                  'id': 'pl.example',
                  'attributes': {
                    'name': '公开歌单',
                    'curatorName': 'Apple Music',
                    'artwork': {'url': 'https://example.com/{w}x{h}bb.jpg'},
                    'description': {'standard': '介绍'},
                  },
                },
              ],
            },
          },
        };
      });
      final result = await catalog.search(
        '华语',
        SearchCategory.playlists,
        1,
        10,
      );
      final summary = result.items.single.summary;
      expect(summary.source, MusicSource.am);
      expect(summary.id, 'pl.example');
      expect(summary.creator, 'Apple Music');
      expect(summary.coverUrl, 'https://example.com/600x600bb.jpg');
      expect(summary.description, '介绍');
    },
  );

  test(
    'public playlist detail follows the cursor and preserves repeated songs',
    () async {
      const resource = '/v1/catalog/cn/playlists/pl.example';
      final catalog = _catalog((request) {
        if (request.uri.path == resource) {
          return {
            'data': [
              {
                'id': 'pl.example',
                'attributes': {'name': '公开歌单', 'curatorName': 'Apple Music'},
              },
            ],
          };
        }
        expect(request.uri.path, '$resource/tracks');
        return request.uri.queryParameters.containsKey('offset')
            ? {
                'data': [_song('1'), _song('2')],
              }
            : {
                'data': [_song('1')],
                'next': '$resource/tracks?offset=1',
              };
      });

      final detail = await catalog.detail(
        'pl.example',
        kind: OnlineCollectionKind.playlist,
      );
      expect(detail.id, 'pl.example');
      expect(detail.tracks.map((track) => track.meta.songId), ['1', '1', '2']);
    },
  );

  test(
    'authentication failures never expose card, response or Dio request',
    () async {
      final catalog = CeruAppleMusicClient(
        _fixtureDio((_) => {'code': 403, 'message': 'invalid $_card'}),
      );
      try {
        await catalog.getMedia(_card, _songInfo, Quality.k320);
        fail('should throw');
      } on AppleMusicException catch (error) {
        expect(error.message, contains('卡密'));
        expect(error.toString(), isNot(contains(_card)));
      }
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  message: _card,
                  response: Response(
                    requestOptions: request,
                    statusCode: 403,
                    data: {'message': _card},
                  ),
                ),
              );
            },
          ),
        );
      await expectLater(
        CeruAppleMusicClient(dio).validateCard(_card),
        throwsA(
          isA<AppleMusicException>().having(
            (error) => error.toString().contains(_card),
            'redacted',
            isFalse,
          ),
        ),
      );
    },
  );

  test(
    'Ceru requires its service authorization for playback and lyrics',
    () async {
      final client = CeruAppleMusicClient(
        _fixtureDio((request) {
          expect(request.uri.host, 'source.shiqianjiang.cn');
          expect(request.headers['X-Api-Key'], _card);
          expect(request.followRedirects, isFalse);
          if (request.uri.path == '/api/music/url') {
            expect(request.method, 'GET');
            expect(request.uri.queryParameters['source'], 'am');
            expect(request.uri.queryParameters['quality'], 'flac');
            return {
              'code': 200,
              'data': {
                'hls_playlist_url': 'https://audio.example.com/master.m3u8',
                'adam_id': 123,
                'codec': 'alac',
              },
            };
          }
          expect(request.uri.path, '/api/music/lyric');
          expect(request.method, 'POST');
          expect(request.data, {'source': 'am', 'musicId': '123'});
          return {
            'code': 200,
            'data': {
              'lyric':
                  '<tt xmlns="http://www.w3.org/ns/ttml"><body><div>'
                  '<p begin="0:01.000"><span begin="1s" end="1.5s">Hello</span> '
                  '<span begin="1.5s" end="2s">world</span></p></div></body></tt>',
            },
          };
        }),
      );
      final media = await client.getMedia(_card, _songInfo, Quality.flac);
      expect(media.url, endsWith('/master.m3u8'));
      expect(media.keyEndpoint, 'https://source.shiqianjiang.cn/api/music/key');
      expect(media.adamId, '123');
      expect(media.codec, 'alac');

      final lyric = await client.getLyric(_card, _songInfo);
      expect(lyric.lyric, '[00:01.000]Hello world');
      final parsed = KaraokeLyricsParser.parse(lyric);
      expect(parsed.lines.single.words.map((word) => word.startMs), [
        1000,
        1500,
      ]);
    },
  );

  test(
    'Ceru validates against its protected route and rejects a foreign template host',
    () async {
      final client = CeruAppleMusicClient(
        _fixtureDio((request) {
          expect(request.uri.path, '/api/music/url');
          expect(request.uri.queryParameters['songId'], '535824738');
          expect(request.headers['X-Api-Key'], _card);
          return {
            'code': 200,
            'url': 'https://audio.example.com/master.m3u8',
            'keyEndpoint': 'https://foreign.example/api/music/key',
          };
        }),
      );
      await expectLater(
        client.validateCard(_card),
        throwsA(isA<AppleMusicException>()),
      );
    },
  );

  _registerCeruKeyTemplateTest();
  _registerIkunAndTtmlTests();
}

final _songInfo = buildMusicInfo(
  name: '歌曲',
  singer: '歌手',
  source: MusicSource.am,
  songId: '123',
  qualitys: const [],
);

String _jwtPart(Map<String, String> values) =>
    base64Url.encode(utf8.encode(jsonEncode(values))).replaceAll('=', '');

final _webToken =
    '${_jwtPart({'alg': 'ES256'})}.${_jwtPart({'iss': 'AMPWebPlay'})}.fixture';

Map<String, Object> _song(String id) => {
  'id': id,
  'type': 'songs',
  'attributes': {
    'name': '歌曲',
    'artistName': '歌手',
    'albumName': '专辑',
    'durationInMillis': 297000,
    'audioTraits': ['lossless', 'lossy-stereo'],
  },
};

AppleMusicCatalog _catalog(
  Map<String, Object?> Function(RequestOptions) reply,
) => AppleMusicCatalog(_fixtureDio(reply));

Dio _fixtureDio(Map<String, Object?> Function(RequestOptions) reply) => Dio()
  ..interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        final Object data = switch (request.uri.path) {
          '/cn/browse' => '<script src="/assets/index.fixture.js"></script>',
          '/assets/index.fixture.js' => _webToken,
          _ => jsonDecode(jsonEncode(reply(request))) as Map<String, dynamic>,
        };
        handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data),
        );
      },
    ),
  );

void _registerCeruKeyTemplateTest() {
  test(
    'Ceru getKeyTemplate handles sentinel URI, adamId, and rejects foreign hosts',
    () async {
      final requests = <Map<String, dynamic>>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              expect(request.uri.toString(), 'https://source.shiqianjiang.cn/api/music/key');
              expect(request.method, 'POST');
              expect(request.headers['X-Api-Key'], _card);
              requests.add(Map<String, dynamic>.from(request.data as Map));
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 200,
                  data: {
                    'code': 200,
                    'data': {'arch': 'aes128cbc', 'key': 'AAAA', 'iv': 'BBBB'},
                  },
                ),
              );
            },
          ),
        );
      addTearDown(dio.close);
      final client = CeruAppleMusicClient(dio);

      final sentinel = await client.getKeyTemplate(
        _card,
        keyEndpoint: '/api/music/key',
        adamId: '1468058171',
        uri: 'skd://itunes.apple.com/P000000000/s1/e1',
      );
      expect(sentinel['arch'], 'aes128cbc');

      await client.getKeyTemplate(
        _card,
        keyEndpoint: '/api/music/key',
        adamId: '1468058171',
        uri: 'skd://itunes.apple.com/P123/c1',
      );
      expect(requests, [
        {
          'source': 'am',
          'musicId': '0',
          'uri': 'skd://itunes.apple.com/P000000000/s1/e1',
        },
        {
          'source': 'am',
          'musicId': '1468058171',
          'uri': 'skd://itunes.apple.com/P123/c1',
        },
      ]);

      await expectLater(
        client.getKeyTemplate(
          _card,
          keyEndpoint: 'https://evil.example/api/music/key',
          adamId: '1468058171',
          uri: 'skd://itunes.apple.com/P123/c1',
        ),
        throwsA(isA<AppleMusicException>()),
      );
    },
  );
}

void _registerIkunAndTtmlTests() {
  test('convertAppleTtmlLyrics supports plain seconds, dur, annotations, and mixed lines', () {
    const ttml = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">
  <head>
    <metadata>
      <iTunesMetadata>
        <translations>
          <translation lang="zh-Hans">
            <text for="L1">你好世界</text>
          </translation>
        </translations>
        <transliterations>
          <transliteration lang="ja-Latn">
            <text for="L1">ni hao shi jie</text>
          </transliteration>
        </transliterations>
      </iTunesMetadata>
    </metadata>
  </head>
  <body>
    <div>
      <p begin="1.5" itunes:key="L1"><span begin="1.5" end="2.0">Hello</span> <span begin="2.0" dur="0.5">world</span></p>
      <p begin="12.345">Plain\nline<span ttm:role="x-translation">纯文本行</span><span role="x-roman">chun wen ben</span></p>
    </div>
  </body>
</tt>
''';
    final info = convertAppleTtmlLyrics(ttml);
    expect(info.lyric, '[00:01.500]Hello world\n[00:12.345]Plain line');
    expect(info.tlyric, '[00:01.500]你好世界\n[00:12.345]纯文本行');
    expect(info.rlyric, '[00:01.500]ni hao shi jie\n[00:12.345]chun wen ben');
    expect(
      info.lxlyric,
      '[00:01.500]<0,500>Hello <500,500>world\n[00:12.345]Plain line',
    );
    final parsed = KaraokeLyricsParser.parse(info);
    expect(parsed.lines, hasLength(2));
    expect(parsed.lines[0].translation, '你好世界');
    expect(parsed.lines[0].roman, 'ni hao shi jie');
    expect(parsed.lines[0].words.map((w) => w.startMs), [1500, 2000]);
    expect(parsed.lines[1].translation, '纯文本行');
    expect(parsed.lines[1].roman, 'chun wen ben');
  });

  test('convertAppleWordLyrics converts absolute word tags into relative tags', () {
    const chase = '[00:01.000]<00:01.000>Hel<00:01.500>lo<00:02.000>';
    expect(
      convertAppleWordLyrics(chase),
      '[00:01.000]<0,500>Hel<500,500>lo',
    );
    expect(convertAppleWordLyrics('   '), isNull);
    expect(
      convertAppleWordLyrics('[00:01.000]<0,500>Hi'),
      '[00:01.000]<0,500>Hi',
    );
  });

  test('IkunAppleMusicClient searches songs, albums, artists, details, and lyrics', () async {
    final calls = <({IkunOperation operation, Map<String, dynamic> arguments})>[];
    final client = IkunAppleMusicClient(({required operation, required arguments}) async {
      calls.add((operation: operation, arguments: arguments));
      expect(arguments['card'], _card);
      switch (operation) {
        case IkunOperation.search:
          if (arguments['type'] == 'song') {
            return {
              'code': 200,
              'hasNext': true,
              'total': 42,
              'data': [
                {
                  'songId': '1542009227',
                  'songName': '衝撃',
                  'artists': [
                    {'name': '安藤裕子'},
                  ],
                  'albumName': '衝撃',
                  'albumId': '1542009226',
                  'durationInMillis': 181595,
                  'coverUrl': 'https://img.example/cover.jpg',
                  'quality': {
                    'hires': {'filesize': 52428800},
                    'flac': 31457280,
                    '320k': {'filesize': 7340032},
                    'atmos': 99999,
                  },
                },
              ],
            };
          }
          if (arguments['type'] == 'album') {
            return {
              'code': 200,
              'hasNext': false,
              'total': 1,
              'data': [
                {
                  'id': '1542009226',
                  'name': '衝撃',
                  'artistName': '安藤裕子',
                  'total': 2,
                },
              ],
            };
          }
          return {
            'code': 200,
            'hasNext': false,
            'total': 1,
            'data': [
              {'id': '999', 'name': '安藤裕子'},
            ],
          };
        case IkunOperation.album:
          final page = arguments['page'] as int;
          return {
            'code': 200,
            'hasNext': page == 1,
            'total': 2,
            'info': {'id': '1542009226', 'name': '衝撃', 'artistName': '安藤裕子'},
            'data': [
              if (page == 1)
                {'id': '1', 'name': 'Track 1', 'artist': '安藤裕子'}
              else ...[
                {'id': '1', 'name': 'Track 1', 'artist': '安藤裕子'},
                {'id': '2', 'name': 'Track 2', 'artist': '安藤裕子'},
              ],
            ],
          };
        case IkunOperation.artist:
          return {
            'code': 200,
            'hasNext': false,
            'total': 1,
            'info': {'id': '999', 'name': '安藤裕子'},
            'data': [
              {'id': '1', 'name': 'Track 1', 'artist': '安藤裕子'},
            ],
          };
        case IkunOperation.lyrics:
          if (arguments['id'] == '1') {
            return {
              'code': 200,
              'data': {
                'ttml':
                    '<tt xmlns="http://www.w3.org/ns/ttml"><body><div>'
                    '<p begin="1.0"><span begin="1.0" end="2.0">Hi</span></p>'
                    '</div></body></tt>',
                'trans': '[00:01.000]嗨',
                'roma': '[00:01.000]hai',
              },
            };
          }
          if (arguments['id'] == '2') {
            return {
              'code': 200,
              'data': {
                'lyric': '[00:01.000]Fallback',
                'chase': '[00:01.000]<00:01.000>Fall<00:01.400>back<00:01.800>',
              },
            };
          }
          return {'code': 200, 'data': null};
        default:
          throw StateError('Unexpected operation $operation');
      }
    });

    final songs = await client.searchSongs(_card, '衝撃', 0, 20);
    expect(songs.hasMore, isTrue);
    expect(songs.total, 42);
    expect(songs.songs.single.id, 'am_1542009227');
    expect(songs.songs.single.singer, '安藤裕子');
    expect(
      songs.songs.single.sortedQualities.map((q) => q.type),
      [Quality.hires, Quality.flac, Quality.k320],
    );

    final albums = await client.search(_card, '衝撃', SearchCategory.albums, 1, 10);
    expect(albums.items.single.summary.id, '1542009226');
    final artists = await client.search(_card, '安藤', SearchCategory.artists, 1, 10);
    expect(artists.items.single.summary.id, '999');

    final albumDetail = await client.detail(_card, '1542009226', artist: false);
    expect(albumDetail.tracks.map((t) => t.meta.songId), ['1', '2']);
    final artistDetail = await client.detail(_card, '999', artist: true);
    expect(artistDetail.tracks.single.meta.songId, '1');
    expect(
      calls.where((c) => c.operation == IkunOperation.artist).single.arguments['id'],
      '999',
    );

    final ttmlLyric = await client.getLyric(
      _card,
      buildMusicInfo(name: '1', singer: 'A', source: MusicSource.am, songId: '1', qualitys: const []),
    );
    expect(ttmlLyric.lyric, '[00:01.000]Hi');
    expect(ttmlLyric.tlyric, '[00:01.000]嗨');
    expect(ttmlLyric.rlyric, '[00:01.000]hai');
    expect(ttmlLyric.lxlyric, '[00:01.000]<0,1000>Hi');

    final fallbackLyric = await client.getLyric(
      _card,
      buildMusicInfo(name: '2', singer: 'A', source: MusicSource.am, songId: '2', qualitys: const []),
    );
    expect(fallbackLyric.lyric, '[00:01.000]Fallback');
    expect(fallbackLyric.lxlyric, '[00:01.000]<0,400>Fall<400,400>back');

    final emptyLyric = await client.getLyric(
      _card,
      buildMusicInfo(name: '3', singer: 'A', source: MusicSource.am, songId: '3', qualitys: const []),
    );
    expect(emptyLyric.lyric, isEmpty);
  });

  test('IkunAppleMusicClient never leaks card on auth or transport errors', () async {
    final authClient = IkunAppleMusicClient(
      ({required operation, required arguments}) async => {
        'code': 403,
        'message': 'invalid $_card',
      },
    );
    await expectLater(
      authClient.searchSongs(_card, 'x', 1, 10),
      throwsA(
        isA<AppleMusicException>().having(
          (e) => e.message,
          'redacted',
          isNot(contains(_card)),
        ),
      ),
    );
    final netClient = IkunAppleMusicClient(
      ({required operation, required arguments}) async => throw Exception('leak $_card'),
    );
    await expectLater(
      netClient.searchSongs(_card, 'x', 1, 10),
      throwsA(
        isA<AppleMusicException>().having(
          (e) => e.message,
          'redacted',
          isNot(contains(_card)),
        ),
      ),
    );
  });
}
