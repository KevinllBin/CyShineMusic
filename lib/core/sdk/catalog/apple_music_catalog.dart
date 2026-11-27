import 'package:dio/dio.dart';

import '../../models/catalog_result.dart';
import '../../models/enums.dart';
import '../../models/music_info.dart';
import '../../models/lyric_info.dart';
import '../../models/playlist_info.dart';
import '../../models/playlist_summary.dart';
import '../../models/search_category.dart';
import '../internal/builders.dart';
import '../internal/format.dart';
import '../internal/apple_lyrics.dart';

class AppleMusicException implements Exception {
  const AppleMusicException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AppleMusicCatalog {
  AppleMusicCatalog(this._dio);

  final Dio _dio;
  static const _origin = 'https://c.wwwweb.top';
  static final _catalogId = RegExp(r'^\d+$');

  Future<void> validateCard(String card) async {
    final result = await _post('/app/checkAuth', {'authst': card});
    if (result['valid'] != true) {
      throw const AppleMusicException('ikun 卡密无效或已过期');
    }
  }

  Future<({List<MusicInfo> songs, bool hasMore, int? total})> searchSongs(
    String card,
    String keyword,
    int page,
    int limit,
  ) async {
    final result = await _search(card, keyword, 'song', page, limit);
    return (
      songs: _songs(result),
      hasMore: result['hasNext'] == true,
      total: _total(result),
    );
  }

  static List<MusicInfo> _songs(Map<String, dynamic> result) {
    final songs = <MusicInfo>[];
    for (final row in _rows(result)) {
      final id = _text(row, ['songId', 'id']);
      final name = _text(row, ['songName', 'name', 'title']);
      if (!_catalogId.hasMatch(id) || name.isEmpty) continue;
      var singer = _text(row, ['artistName', 'artist']);
      final artists = row['artists'];
      if (singer.isEmpty && artists is List) {
        singer = artists
            .whereType<Map<String, dynamic>>()
            .map((artist) => _text(artist, ['name']))
            .where((name) => name.isNotEmpty)
            .join('、');
      }
      songs.add(
        buildMusicInfo(
          name: name,
          singer: singer,
          source: MusicSource.am,
          songId: id,
          qualitys: [
            if (row['quality'] case final Map qualities)
              for (final entry in qualities.entries)
                if (Quality.tryFromCode(entry.key.toString())
                    case final Quality quality)
                  if (const {
                    Quality.k320,
                    Quality.flac,
                    Quality.hires,
                  }.contains(quality))
                    QualityOption(
                      type: quality,
                      size: sizeFormat(
                        entry.value is Map
                            ? entry.value['filesize']
                            : entry.value,
                      ),
                    ),
          ],
          interval: _duration(row),
          albumId: row['albumId'],
          albumName: _text(row, ['albumName', 'album']),
          picUrl: _text(row, ['coverUrl', 'cover']),
        ),
      );
    }
    return songs;
  }

  Future<CatalogResult> search(
    String card,
    String keyword,
    SearchCategory category,
    int page,
    int limit,
  ) async {
    final type = switch (category) {
      SearchCategory.albums => 'album',
      SearchCategory.artists => 'artist',
      _ => throw ArgumentError.value(category, 'category'),
    };
    final result = await _search(card, keyword, type, page, limit);
    final items = <CatalogItem>[];
    for (final row in _rows(result)) {
      final id = _text(row, ['id']);
      final name = _text(row, ['name']);
      if (!_catalogId.hasMatch(id) || name.isEmpty) continue;
      items.add(
        CatalogItem(
          category: category,
          summary: PlaylistSummary(
            id: id,
            name: name,
            source: MusicSource.am,
            coverUrl: _text(row, ['coverUrl', 'cover']),
            creator: _text(row, ['artistName', 'artist']),
            description: _text(row, ['description']),
            trackCount: int.tryParse(
              '${row['total'] ?? row['trackCount'] ?? ''}',
            ),
          ),
          subtitle: _text(row, ['artistName', 'artist']),
        ),
      );
    }
    return CatalogResult(
      items: items,
      total: _total(result) ?? items.length,
      hasMore: result['hasNext'] == true,
    );
  }

  Future<PlaylistInfo> detail(
    String card,
    String id, {
    required bool artist,
    int? maxTracks,
  }) async {
    if (!_catalogId.hasMatch(id)) {
      throw const AppleMusicException('Apple Music ID 无效');
    }
    final tracks = <MusicInfo>[];
    final seen = <String>{};
    final maximum = maxTracks == null || maxTracks <= 0
        ? 5000
        : maxTracks.clamp(1, 5000);
    Map<String, dynamic> info = const {};
    int? total;
    for (var page = 1; page <= 50 && tracks.length < maximum; page++) {
      final result = await _request(artist ? '/music/artist' : '/music/album', {
        'source': 'am',
        'musicId': id,
        'page': page,
        'limit': 100,
        if (artist) 'view': 'songs',
      }, card);
      if (result['info'] case final Map<String, dynamic> value) info = value;
      total = _total(result) ?? total;
      final rows = _songs(result);
      final fresh = rows.where((song) => seen.add(song.id)).toList();
      tracks.addAll(fresh.take(maximum - tracks.length));
      if (result['hasNext'] != true || fresh.isEmpty) break;
    }
    return PlaylistInfo(
      id: id,
      name: _text(info, ['name']).isEmpty
          ? 'Apple Music ${artist ? '艺人' : '专辑'}'
          : _text(info, ['name']),
      source: MusicSource.am,
      tracks: tracks,
      coverUrl: _text(info, ['coverUrl', 'cover']),
      creator: _text(info, ['artistName', 'artist']),
      description: _text(info, ['description']),
      trackCount: total != null && total >= tracks.length ? total : tracks.length,
    );
  }

  Future<LyricInfo> getLyric(String card, MusicInfo music) async {
    final result = await _request('/music/lyric', {
      'source': 'am',
      'musicId': music.meta.songId.toString(),
    }, card);
    final data = result['data'];
    if (data is! Map<String, dynamic>) return const LyricInfo(lyric: '');
    return LyricInfo(
      lyric: _text(data, ['lyric']),
      tlyric: _optionalText(data, ['trans']),
      rlyric: _optionalText(data, ['roma']),
      lxlyric: convertAppleWordLyrics(_text(data, ['chase'])),
    );
  }

  Future<({String url, String adamId, String keyEndpoint})> getMedia(
    String card,
    MusicInfo music,
    Quality quality,
  ) async {
    final result = await _request('/app/getUrl', {
      'platform': 'apple',
      'musicId': music.meta.songId.toString(),
      'quality': quality.code,
      'authst': card,
    }, card);
    final url = _text(result, ['url']);
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const AppleMusicException('Apple Music 未返回有效播放地址');
    }
    final id = _text(result, ['adamId']);
    return (
      url: url,
      adamId: _catalogId.hasMatch(id) ? id : music.meta.songId.toString(),
      keyEndpoint: _optionalText(result, ['keyEndpoint']) ?? '/music/key',
    );
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, Object> body,
    String card,
  ) async {
    if (card.isEmpty) throw const AppleMusicException('请先在设置中导入 ikun 卡密');
    final result = await _post(path, body, card: card);
    final code = result['code']?.toString();
    if (code == '401' || code == '403') {
      throw const AppleMusicException('ikun 卡密无效或已过期，请在设置中重新导入');
    }
    if (code != '200') {
      throw const AppleMusicException('Apple Music 服务请求失败，请重试或更换音质');
    }
    return result;
  }

  Future<Map<String, dynamic>> _search(
    String card,
    String keyword,
    String type,
    int page,
    int limit,
  ) async {
    final result = await _request('/music/search', {
      'source': 'am',
      'keyword': keyword,
      'type': type,
      'page': page,
      'limit': limit,
    }, card);
    if (result['data'] is! List) {
      throw const AppleMusicException('Apple Music 搜索失败，请重试');
    }
    return result;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, Object> body, {
    String? card,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$_origin$path',
        data: body,
        options: Options(
          contentType: Headers.jsonContentType,
          followRedirects: false,
          headers: {'X-Api-Key': ?card},
        ),
      );
      return response.data ??
          (throw const AppleMusicException('ikun 服务返回了无效响应'));
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      // Request details and server messages can contain the card.
      if (status == 401 || status == 403) {
        throw const AppleMusicException('请检查 ikun 卡密是否有效');
      }
      throw const AppleMusicException('无法连接 ikun 服务，请稍后重试');
    }
  }

  static Iterable<Map<String, dynamic>> _rows(Map<String, dynamic> result) =>
      (result['data'] as List).whereType<Map<String, dynamic>>();

  static int? _total(Map<String, dynamic> result) =>
      int.tryParse(result['total']?.toString() ?? '');

  static String? _optionalText(Map<String, dynamic> row, List<String> keys) {
    final text = _text(row, keys);
    return text.isEmpty ? null : text;
  }

  static String? _duration(Map<String, dynamic> row) {
    final raw = row['durationInMillis'] ?? row['duration'];
    if (raw is String && raw.contains(':')) return raw;
    final number = num.tryParse('$raw');
    if (number == null || !number.isFinite || number < 0) return null;
    return formatPlayTime(
      row.containsKey('durationInMillis') || number > 1000
          ? number / 1000
          : number,
    );
  }

  static String _text(Map<String, dynamic> row, List<String> keys) {
    for (final key in keys) {
      final value = row[key];
      final text = switch (value) {
        String() => value.trim(),
        num() => value.toString(),
        _ => '',
      };
      if (text.isNotEmpty) return text;
    }
    return '';
  }
}
