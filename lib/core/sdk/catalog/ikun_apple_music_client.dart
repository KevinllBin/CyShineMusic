import '../../models/apple_music_service.dart';
import '../../models/catalog_result.dart';
import '../../models/enums.dart';
import '../../models/lyric_info.dart';
import '../../models/music_info.dart';
import '../../models/playlist_info.dart';
import '../../models/playlist_summary.dart';
import '../../models/search_category.dart';
import '../internal/apple_lyrics.dart';
import '../internal/builders.dart';
import '../internal/format.dart';

typedef IkunEncryptedPost = Future<Map<String, dynamic>> Function({
  required String path,
  required Map<String, dynamic> body,
});

class IkunAppleMusicClient {
  IkunAppleMusicClient(this._post);

  final IkunEncryptedPost _post;
  static final _catalogId = RegExp(r'^\d+$');

  Future<({List<MusicInfo> songs, bool hasMore, int? total})> searchSongs(
    String card,
    String keyword,
    int page,
    int limit,
  ) async {
    final term = keyword.trim();
    if (term.isEmpty) {
      return (songs: const <MusicInfo>[], hasMore: false, total: 0);
    }
    final result = await _search(card, term, 'song', page, limit);
    return (
      songs: _songs(result),
      hasMore: result['hasNext'] == true,
      total: _total(result),
    );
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
    final term = keyword.trim();
    if (term.isEmpty) {
      return const CatalogResult(items: [], total: 0, hasMore: false);
    }
    final result = await _search(card, term, type, page, limit);
    final items = <CatalogItem>[];
    for (final row in _rows(result)) {
      final id = _text(row, ['id']);
      final name = _text(row, ['name']);
      if (!_catalogId.hasMatch(id) || name.isEmpty) continue;
      final artistName = _text(row, ['artistName', 'artist']);
      items.add(
        CatalogItem(
          category: category,
          summary: PlaylistSummary(
            id: id,
            name: name,
            source: MusicSource.am,
            coverUrl: _optionalText(row, ['coverUrl', 'cover']),
            creator: artistName.isEmpty ? null : artistName,
            description: _optionalText(row, ['description']),
            trackCount: int.tryParse(
              '${row['total'] ?? row['trackCount'] ?? ''}',
            ),
          ),
          subtitle: artistName,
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
      final result = await _request(
        artist ? '/app/artist' : '/app/album',
        {
          'musicId': id,
          if (artist) 'view': 'songs',
          'page': page,
          'limit': artist ? 30 : 100,
        },
        card,
      );
      if (page == 1 && result['info'] is Map) {
        info = Map<String, dynamic>.from(result['info'] as Map);
        total = _total(result);
      }
      final pageSongs = _songs(result);
      if (pageSongs.isEmpty) break;
      for (final song in pageSongs) {
        if (seen.add(song.id) && tracks.length < maximum) {
          tracks.add(song);
        }
      }
      if (result['hasNext'] != true) break;
    }
    final name = _text(info, ['name']);
    return PlaylistInfo(
      id: id,
      name: name.isEmpty ? 'Apple Music ${artist ? '艺人' : '专辑'}' : name,
      source: MusicSource.am,
      tracks: tracks,
      coverUrl: _optionalText(info, ['coverUrl', 'cover']),
      creator: _optionalText(info, ['artistName', 'artist']),
      description: _optionalText(info, ['description']),
      trackCount: total != null && total >= tracks.length
          ? total
          : tracks.length,
    );
  }

  Future<LyricInfo> getLyric(String card, MusicInfo music) async {
    final result = await _request(
      '/app/lyric',
      {'musicId': music.meta.songId.toString()},
      card,
    );
    final rawData = result['data'];
    if (rawData is! Map) return const LyricInfo(lyric: '');
    final data = Map<String, dynamic>.from(rawData);
    final ttml = _text(data, ['ttml']);
    final lrc = _text(data, ['lyric']);
    final trans = _optionalText(data, ['trans']);
    final roma = _optionalText(data, ['roma']);
    final chase = _text(data, ['chase']);
    final ttmlInfo = ttml.isNotEmpty
        ? convertAppleTtmlLyrics(ttml)
        : const LyricInfo(lyric: '');
    return LyricInfo(
      lyric: ttmlInfo.lyric.isNotEmpty ? ttmlInfo.lyric : lrc,
      tlyric: trans ?? ttmlInfo.tlyric,
      rlyric: roma ?? ttmlInfo.rlyric,
      lxlyric: ttmlInfo.lxlyric ?? convertAppleWordLyrics(chase),
    );
  }

  Future<Map<String, dynamic>> _search(
    String card,
    String keyword,
    String type,
    int page,
    int limit,
  ) async {
    final result = await _request(
      '/app/search',
      {
        'keyword': keyword,
        'type': type,
        'page': page < 1 ? 1 : page,
        'limit': limit,
      },
      card,
    );
    if (result['data'] is! List) {
      throw const AppleMusicException('ikun Apple Music 搜索失败，请重试');
    }
    return result;
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> body,
    String card,
  ) async {
    final trimmedCard = card.trim();
    if (trimmedCard.isEmpty) {
      throw const AppleMusicException('请在设置 → 音源与网络 → ikun 直连中导入卡密');
    }
    final Map<String, dynamic> result;
    try {
      result = await _post(
        path: path,
        body: {'source': 'am', ...body, 'authst': trimmedCard},
      );
    } on AppleMusicException {
      rethrow;
    } catch (_) {
      // Never leak request details or card content from transport errors.
      throw const AppleMusicException('无法连接 ikun 服务，请稍后重试');
    }
    final code = int.tryParse(result['code']?.toString() ?? '');
    if (code == 401 || code == 403) {
      throw const AppleMusicException('ikun 卡密无效或已过期，请在设置中重新导入');
    }
    if (code != 200) {
      throw const AppleMusicException('ikun Apple Music 服务请求失败，请重试');
    }
    return result;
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
            .whereType<Map>()
            .map((artist) => _text(Map<String, dynamic>.from(artist), ['name']))
            .where((value) => value.isNotEmpty)
            .join('、');
      }
      final qualities = <QualityOption>[
        if (row['quality'] case final Map rawQualities)
          for (final entry in rawQualities.entries)
            if (Quality.tryFromCode(entry.key.toString())
                case final Quality quality)
              if (kAppleMusicQualities.contains(quality))
                QualityOption(
                  type: quality,
                  size: sizeFormat(
                    entry.value is Map
                        ? entry.value['filesize']
                        : entry.value,
                  ),
                ),
      ];
      songs.add(
        buildMusicInfo(
          name: name,
          singer: singer,
          source: MusicSource.am,
          songId: id,
          qualitys: qualities.isEmpty
              ? const [QualityOption(type: Quality.k320)]
              : qualities,
          interval: _duration(row),
          albumId: row['albumId'],
          albumName: _text(row, ['albumName', 'album']),
          picUrl: _text(row, ['coverUrl', 'cover']),
        ),
      );
    }
    return songs;
  }

  static Iterable<Map<String, dynamic>> _rows(Map<String, dynamic> result) {
    final data = result['data'];
    if (data is! List) return const [];
    return data.whereType<Map>().map(Map<String, dynamic>.from);
  }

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
