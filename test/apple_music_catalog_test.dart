import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:test/test.dart';

import 'package:cy_shine_music/core/models/apple_music_service.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/online_collection_kind.dart';
import 'package:cy_shine_music/core/models/search_category.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
import 'package:cy_shine_music/core/sdk/catalog/ikun_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/catalog/ceru_apple_music_client.dart';
import 'package:cy_shine_music/core/sdk/internal/builders.dart';
import 'package:cy_shine_music/core/sdk/internal/apple_lyrics.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';

const _card = 'test-card-must-not-leak';

void main() {
  test('Apple word conversion preserves spaces in English lyrics', () {
    expect(
      convertAppleWordLyrics(
        '[00:01.00]<00:01.00>Hello <00:01.50>world<00:02.00>',
      ),
      '[00:01.00]<0,500>Hello <500,500>world',
    );
  });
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
      final catalog = _ikun((_) => {'code': 403, 'message': 'invalid $_card'});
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
        IkunAppleMusicClient(dio).validateCard(_card),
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
    'lyrics from the backend retain word timings for the existing parser',
    () async {
      final music = buildMusicInfo(
        name: '歌曲',
        singer: '歌手',
        source: MusicSource.am,
        songId: '123',
        qualitys: const [],
      );
      final catalog = _ikun(
        (_) => {
          'code': 200,
          'data': {
            'lyric': '[00:01.000]你好',
            'trans': '[00:01.000]Hello',
            'chase': '[00:01.000]<00:01.000>你<00:01.500>好<00:02.000>',
            'chroma': '[00:01.000]<00:01.000>ni <00:01.500>hao<00:02.000>',
          },
        },
      );
      final lyric = await catalog.getLyric(_card, music);
      expect(lyric.tlyric, contains('Hello'));
      expect(KaraokeLyricsParser.parse(lyric).lines.single.text, '你好');
      expect(KaraokeLyricsParser.parse(lyric).lines.single.words, hasLength(2));
      expect(
        KaraokeLyricsParser.parse(lyric).lines.single.words.first.startMs,
        1000,
      );
      expect(
        KaraokeLyricsParser.parse(lyric).lines.single.words.last.endMs,
        2000,
      );
    },
  );

  test(
    'playback uses apple platform, the selected quality and both endpoints',
    () async {
      final music = buildMusicInfo(
        name: '歌曲',
        singer: '歌手',
        source: MusicSource.am,
        songId: '123',
        qualitys: const [],
      );
      final catalog = _ikun((request) {
        expect(request.uri.path, '/app/getUrl');
        expect(request.data, {
          'platform': 'apple',
          'musicId': '123',
          'quality': 'flac',
          'authst': _card,
        });
        return {
          'code': 200,
          'kind': 'apple-hls',
          'url': 'https://audio.example.com/track.m3u8',
          'adamId': '123',
        };
      });
      final media = await catalog.getMedia(_card, music, Quality.flac);
      expect(media.keyEndpoint, '/music/key');
      expect(media.adamId, '123');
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
            'keyEndpoint': 'https://c.wwwweb.top/music/key',
          };
        }),
      );
      await expectLater(
        client.validateCard(_card),
        throwsA(isA<AppleMusicException>()),
      );
    },
  );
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

IkunAppleMusicClient _ikun(
  Map<String, Object?> Function(RequestOptions) reply,
) => IkunAppleMusicClient(_fixtureDio(reply));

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
