import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:test/test.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/search_category.dart';
import 'package:cy_shine_music/core/sdk/catalog/apple_music_catalog.dart';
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
    'Apple search keeps catalogue IDs, timings, qualities and paging',
    () async {
      final catalog = _catalog((request) {
        expect(request.uri.host, 'c.wwwweb.top');
        expect(request.uri.path, '/music/search');
        expect(request.headers['X-Api-Key'], _card);
        expect(request.followRedirects, isFalse);
        expect(request.data, {
          'source': 'am',
          'keyword': '歌曲',
          'type': 'song',
          'page': 2,
          'limit': 30,
        });
        return {
          'code': 200,
          'hasNext': true,
          'total': 31,
          'data': [
            _song('1721450037'),
            {'songId': 'bad-id', 'songName': 'invalid'},
          ],
        };
      });
      final result = await catalog.searchSongs(_card, '歌曲', 2, 30);
      expect(result.songs.single.id, 'am_1721450037');
      expect(result.songs.single.meta.songId, '1721450037');
      expect(result.songs.single.interval, '04:57');
      expect(result.songs.single.sortedQualities.map((q) => q.type), [
        Quality.flac,
        Quality.k320,
      ]);
      expect(result.hasMore, isTrue);
      expect(result.total, 31);
    },
  );

  test(
    'album detail follows pages, deduplicates and respects track limit',
    () async {
      final pages = <int>[];
      final catalog = _catalog((request) {
        expect(request.uri.path, '/music/album');
        final page = (request.data as Map)['page'] as int;
        pages.add(page);
        return {
          'code': 200,
          'hasNext': true,
          'total': 50,
          'info': {'name': '专辑', 'cover': 'https://example.com/cover.jpg'},
          'data': page == 1
              ? [_song('1'), _song('2')]
              : [_song('2'), _song('3'), _song('4')],
        };
      });
      final detail = await catalog.detail(
        _card,
        '100',
        artist: false,
        maxTracks: 3,
      );
      expect(pages, [1, 2]);
      expect(detail.tracks.map((song) => song.meta.songId), ['1', '2', '3']);
      expect(detail.name, '专辑');
      expect(detail.totalTracks, 50);
    },
  );

  test('artist search preserves artwork and description', () async {
    final catalog = _catalog(
      (_) => {
        'code': 200,
        'data': [
          {
            'id': '300117743',
            'name': '艺人',
            'cover': 'https://example.com/artist.jpg',
            'description': '介绍',
          },
        ],
      },
    );
    final result = await catalog.search(
      _card,
      '艺人',
      SearchCategory.artists,
      1,
      10,
    );
    expect(result.items.single.summary.source, MusicSource.am);
    expect(result.items.single.summary.description, '介绍');
  });

  test(
    'authentication failures never expose card, response or Dio request',
    () async {
      final catalog = _catalog(
        (_) => {'code': 403, 'message': 'invalid $_card'},
      );
      try {
        await catalog.searchSongs(_card, '歌曲', 1, 30);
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
        AppleMusicCatalog(dio).validateCard(_card),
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
      final catalog = _catalog(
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
      final catalog = _catalog((request) {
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
}

Map<String, Object> _song(String id) => {
  'songId': id,
  'songName': '歌曲',
  'artistName': '歌手',
  'albumName': '专辑',
  'duration': '04:57',
  'quality': {'320k': 0, 'flac': 0, 'unknown': 0},
};

AppleMusicCatalog _catalog(
  Map<String, Object?> Function(RequestOptions) reply,
) {
  final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          final data =
              jsonDecode(jsonEncode(reply(request))) as Map<String, dynamic>;
          handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: data),
          );
        },
      ),
    );
  return AppleMusicCatalog(dio);
}
