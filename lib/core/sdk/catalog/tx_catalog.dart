import 'dart:convert';

import '../../models/catalog_result.dart';
import '../../models/enums.dart';
import '../../models/music_info.dart';
import '../../models/playlist_info.dart';
import '../../models/playlist_summary.dart';
import '../../models/search_category.dart';
import '../internal/sdk_http.dart';
import '../playlist_sdk.dart';
import '../tx_sdk.dart';
import 'catalog_helpers.dart';

class TxCatalog {
  static const headers = {'Referer': 'https://y.qq.com/'};

  static Future<CatalogResult> search(
    String keyword,
    SearchCategory category,
    int page,
    int limit, {
    SdkJsonLoader? loader,
  }) async {
    if (category == SearchCategory.playlists) {
      final data = await TxSdk.searchCatalog(
        keyword,
        3,
        page,
        limit,
        loader: loader,
      );
      final body = catalogMap(data['body'] ?? data);
      final raw = body['item_songlist'] ?? catalogMap(body['songlist'])['list'];
      if (raw is! List) throw Exception('QQ 歌单搜索暂时不可用');
      final items = catalogMaps(raw)
          .map((i) {
            final creator = catalogText(
              catalogMap(i['creator'])['name'] ?? i['nickname'],
            );
            return CatalogItem(
              category: category,
              summary: PlaylistSummary(
                id: '${i['dissid'] ?? i['diss_id'] ?? i['tid'] ?? ''}',
                name: catalogText(
                  i['dissname'] ?? i['diss_name'] ?? i['title'],
                ),
                source: MusicSource.tx,
                coverUrl: catalogImage(i['imgurl'] ?? i['logo'] ?? i['pic']),
                creator: creator,
                trackCount: catalogInt(i['song_count'] ?? i['songnum']),
                playCount: catalogInt(i['listennum'] ?? i['listen_num']),
              ),
              subtitle: creator,
            );
          })
          .where((i) => i.summary.id.isNotEmpty)
          .toList();
      final total = catalogInt(catalogMap(data['meta'])['sum']);
      return CatalogResult(
        items: items,
        total: total,
        hasMore: items.isNotEmpty && page * limit < total,
      );
    }
    final artist = category == SearchCategory.artists;
    // Use the same signed mobile request as song search. The desktop GET
    // search is intermittently empty for artists and albums.
    final response = await TxSdk.searchCatalog(
      keyword,
      artist ? 1 : 2,
      page,
      limit,
      loader: loader,
    );
    final body = catalogMap(response['body'] ?? response);
    List? searchItems(Object? value) {
      if (value is List) return value;
      final map = catalogMap(value);
      final list = map['list'] ?? map['items'];
      return list is List ? list : null;
    }

    final container = artist
        ? body['singer']
        : (body['item_album'] ?? body['album']);
    final raw = searchItems(container);
    if (raw == null) throw Exception('QQ 搜索暂时不可用');
    String firstText(Map item, List<String> keys) {
      for (final key in keys) {
        final value = item[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      return '';
    }

    final items = catalogMaps(raw)
        .map((i) {
          final id = firstText(
            i,
            artist
                ? ['singerMID', 'singer_mid', 'mid']
                : ['albummid', 'albumMID', 'album_mid', 'mid'],
          );
          final name = catalogText(
            firstText(
              i,
              artist ? ['singerName', 'name'] : ['name', 'albumName'],
            ),
          );
          final creator = catalogText(
            firstText(i, ['singer', 'singerName', 'singer_name']),
          );
          final count = catalogInt(
            artist
                ? (i['songNum'] ?? i['song_num'] ?? i['song_count'])
                : (i['song_num'] ?? i['songNum'] ?? i['song_count']),
          );
          return CatalogItem(
            category: category,
            summary: PlaylistSummary(
              id: id,
              name: name,
              source: MusicSource.tx,
              coverUrl: catalogImage(
                firstText(
                  i,
                  artist
                      ? ['singerPic', 'singer_pic', 'pic']
                      : ['pic', 'albumPic', 'album_pic'],
                ),
              ),
              creator: artist ? null : creator,
              trackCount: count,
            ),
            subtitle: artist
                ? '$count 首歌曲 · ${catalogInt(i['albumNum'] ?? i['album_num'])} 张专辑'
                : [
                    creator,
                    catalogText(
                      firstText(i, [
                        'publish_date',
                        'publicTime',
                        'description',
                      ]),
                    ),
                  ].where((s) => s.isNotEmpty).join(' · '),
          );
        })
        .where((i) => i.summary.id.isNotEmpty)
        .toList();
    final meta = catalogMap(response['meta']);
    final containerMeta = catalogMap(container);
    final total = catalogInt(
      meta['sum'] ??
          meta['estimate_sum'] ??
          containerMeta['sum'] ??
          containerMeta['estimate_sum'] ??
          containerMeta['totalNum'] ??
          containerMeta['total_num'],
    );
    return CatalogResult(
      items: items,
      total: total,
      hasMore: items.isNotEmpty && page * limit < total,
    );
  }

  static Future<Map> _musicu(
    String module,
    String method,
    Map param,
    SdkJsonLoader? loader,
  ) async {
    final data = jsonEncode({
      'comm': {'ct': 24, 'cv': 0},
      'req': {'module': module, 'method': method, 'param': param},
    });
    final body = await catalogJson(
      'https://u.y.qq.com/cgi-bin/musicu.fcg?data=${Uri.encodeComponent(data)}',
      loader: loader,
      headers: headers,
    );
    final req = catalogMap(body['req']);
    if (body['code'] != 0 || req['code'] != 0) throw Exception('QQ 详情暂时不可用');
    return catalogMap(req['data']);
  }

  static Future<PlaylistInfo> detail(
    String id, {
    required bool artist,
    int? maxTracks,
    SdkJsonLoader? loader,
  }) async {
    if (!artist) {
      final body = await catalogJson(
        'https://c.y.qq.com/v8/fcg-bin/fcg_v8_album_info_cp.fcg?albummid=${Uri.encodeComponent(id)}&format=json',
        loader: loader,
        headers: headers,
      );
      if (body['code'] != 0) throw Exception('QQ 专辑暂时不可用');
      final data = catalogMap(body['data']);
      final tracks = catalogMaps(
        data['list'],
      ).map(PlaylistSdk.parseTxSong).whereType<MusicInfo>().toList();
      return PlaylistInfo(
        id: id,
        name: catalogText(data['name']),
        source: MusicSource.tx,
        coverUrl: 'https://y.gtimg.cn/music/photo_new/T002R500x500M000$id.jpg',
        creator: catalogText(data['singername']),
        description: catalogText(data['desc']),
        trackCount: tracks.length,
        tracks: tracks.take(maxTracks ?? tracks.length).toList(),
      );
    }
    final info = await _musicu(
      'music.musichallSinger.SingerInfoInter',
      'GetSingerDetail',
      {
        'singer_mids': [id],
        'ex_singer': 1,
      },
      loader,
    );
    final singer = catalogMaps(info['singer_list']).firstOrNull ?? const {};
    final songs = <MusicInfo>[];
    final target = maxTracks ?? 10000;
    var total = 0;
    for (var offset = 0; songs.length < target; offset += 100) {
      final data =
          await _musicu('musichall.song_list_server', 'GetSingerSongList', {
            'singerMid': id,
            'begin': offset,
            'num': target - songs.length < 100 ? target - songs.length : 100,
            'order': 1,
          }, loader);
      total = catalogInt(data['totalNum']);
      final batch = catalogMaps(data['songList'])
          .map((i) => PlaylistSdk.parseTxSong(catalogMap(i['songInfo'])))
          .whereType<MusicInfo>()
          .toList();
      final before = songs.length;
      final seen = songs.map((s) => s.id).toSet();
      songs.addAll(batch.where((s) => seen.add(s.id)));
      if (songs.length >= total || songs.length == before || batch.isEmpty) {
        break;
      }
    }
    return PlaylistInfo(
      id: id,
      name: catalogText(catalogMap(singer['basic_info'])['name']),
      source: MusicSource.tx,
      coverUrl: 'https://y.gtimg.cn/music/photo_new/T001R500x500M000$id.jpg',
      creator: '热门歌曲',
      description: catalogText(catalogMap(singer['ex_info'])['desc']),
      trackCount: total,
      tracks: songs.take(target).toList(),
    );
  }
}
