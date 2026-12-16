import '../../models/catalog_result.dart';
import '../../models/enums.dart';
import '../../models/music_info.dart';
import '../../models/playlist_info.dart';
import '../../models/playlist_summary.dart';
import '../../models/search_category.dart';
import '../kg_sdk.dart';
import '../playlist_adapters/kg_playlist_adapter.dart';
import 'catalog_helpers.dart';

class KgCatalog {
  const KgCatalog._();

  static Future<CatalogResult> search(
    String keyword,
    SearchCategory category,
    int page,
    int limit,
  ) async {
    final (type, idField, nameField, countField) = switch (category) {
      SearchCategory.artists => (
        'author',
        'AuthorId',
        'AuthorName',
        'AudioCount',
      ),
      SearchCategory.albums => ('album', 'albumid', 'albumname', 'songcount'),
      SearchCategory.playlists => (
        'special',
        'specialid',
        'specialname',
        'song_count',
      ),
      _ => throw ArgumentError.value(category),
    };
    final data = await KgSdk.searchCatalog(keyword, type, page, limit);
    final items = <CatalogItem>[];
    final seen = <String>{};
    for (final row in catalogMaps(data['lists'])) {
      final playlist = category == SearchCategory.playlists;
      final album = category == SearchCategory.albums;
      // Numeric identifiers may also be share codes. Prefer the collection
      // identifier understood by PlaylistSdk when the search returns both.
      final gid = catalogText(row['gid']);
      final id = playlist && gid.startsWith('collection_')
          ? gid
          : catalogText(row[idField]);
      final name = catalogText(row[nameField]);
      if (id.isEmpty || id == '0' || name.isEmpty || !seen.add(id)) continue;
      final count = catalogInt(row[countField]);
      final creator = catalogText(album ? row['singer'] : row['nickname']);
      final albumCount = catalogInt(row['AlbumCount']);
      final date = catalogText(row['publish_time']).split(' ').first;
      items.add(
        CatalogItem(
          category: category,
          summary: PlaylistSummary(
            id: id,
            name: name,
            source: MusicSource.kg,
            coverUrl: _cover(row['Avatar'] ?? row['img']),
            creator: creator.isEmpty ? null : creator,
            description: catalogText(row['intro']),
            trackCount: count,
            playCount: playlist
                ? catalogInt(row['total_play_count'] ?? row['play_count'])
                : null,
          ),
          subtitle: [
            if (creator.isNotEmpty) creator,
            if (count > 0) '$count 首歌曲',
            if (albumCount > 0) '$albumCount 张专辑',
            if (album && date.isNotEmpty) date,
          ].join(' · '),
        ),
      );
    }
    final total = catalogInt(data['total']);
    return CatalogResult(
      items: items,
      total: total,
      hasMore: items.isNotEmpty && page * limit < total,
    );
  }

  static String? _cover(Object? url) =>
      catalogImage(url)?.replaceAll('{size}', '480');

  static Future<PlaylistInfo> detail(
    String id, {
    required bool artist,
    int? maxTracks,
  }) async {
    final response = await KgSdk.catalogRequest(
      artist ? '/kmr/v3/author' : '/kmr/v2/albums',
      router: 'openapi.kugou.com',
      tid: artist ? '36' : '255',
      body: artist
          ? {'author_id': id}
          : {
              'data': [
                {'album_id': id},
              ],
              'is_buy': 0,
              'fields':
                  'album_id,album_name,publish_date,sizable_cover,intro,author_name,authors',
            },
    );
    final data = response['data'];
    final info = artist ? catalogMap(data) : catalogMaps(data).firstOrNull;
    if (info == null || info.isEmpty) throw Exception('酷狗详情加载失败');
    final target = maxTracks == null || maxTracks <= 0
        ? 10000
        : maxTracks.clamp(1, 10000);
    // Page size is part of the offset calculation. Keep it stable on the last page.
    final pageSize = target.clamp(1, artist ? 100 : 30);
    final tracks = <MusicInfo>[];
    final seen = <String>{};
    var total = catalogInt(info['song_count']);
    for (var page = 1; tracks.length < target; page++) {
      final result = artist
          ? await KgSdk.catalogRequest(
              '/openapi/kmr/v2/audio_group/author',
              tid: '36',
              query: {
                'author_id': id,
                'area_code': 'all',
                'sort': '1',
                'page': '$page',
                'pagesize': '$pageSize',
                'replace_api_version': '1',
                'mvdata_need': '1',
                'show_audio_honor': '1',
                'show_audio_tag': '1',
                'replace_need': '1',
              },
            )
          : await KgSdk.catalogRequest(
              '/v1/album_audio/lite',
              router: 'openapi.kugou.com',
              tid: '255',
              body: {
                'album_id': id,
                'is_buy': 0,
                'page': page,
                'pagesize': pageSize,
              },
            );
      final batch = catalogMap(result['data']);
      final rows = batch['songs'];
      if (rows is! List) throw const FormatException('酷狗曲目列表加载失败');
      total = catalogInt(batch['total'] ?? result['total'] ?? total);
      final before = tracks.length;
      for (final row in rows.whereType<Map>()) {
        final base = artist ? row : catalogMap(row['base']);
        final audio = catalogMap(row['audio_info']);
        final song = KgPlaylistAdapter.parseTrack({
          ...row,
          'audio_id': base['audio_id'] ?? base['album_audio_id'],
          'songname': base['audio_name'],
          'author_name': base['author_name'],
          'album_id': base['album_id'],
          'timelen': audio['duration'],
          'cover': catalogMap(row['album_info'])['cover'],
        });
        if (song != null && song.name.isNotEmpty && seen.add(song.id)) {
          tracks.add(song);
          if (tracks.length == target) break;
        }
      }
      if (tracks.length == before ||
          rows.length < pageSize ||
          (total > 0 && page * pageSize >= total)) {
        break;
      }
    }
    return PlaylistInfo(
      id: id,
      name: catalogText(info[artist ? 'author_name' : 'album_name']),
      source: MusicSource.kg,
      coverUrl: _cover(info[artist ? 'sizable_avatar' : 'sizable_cover']),
      creator: artist ? '热门歌曲' : catalogText(info['author_name']),
      description: catalogText(info['intro']),
      trackCount: total > 0 ? total : tracks.length,
      tracks: tracks,
    );
  }
}
