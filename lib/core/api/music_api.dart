import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../models/leaderboard_info.dart';
import '../models/lyric_info.dart';
import '../models/music_info.dart';
import '../models/playlist_info.dart';
import '../models/playlist_summary.dart';
import '../models/search_response.dart';
import '../models/catalog_result.dart';
import '../models/search_category.dart';
import '../models/online_collection_kind.dart';
import '../sdk/catalog_sdk.dart';
import '../sdk/catalog/qs_catalog.dart';
import '../sdk/catalog/apple_music_catalog.dart';
import '../sdk/catalog/ceru_apple_music_client.dart';
import '../sdk/catalog/ikun_apple_music_client.dart';
import '../sdk/internal/builders.dart';
import '../sdk/leaderboard_sdk.dart';
import '../sdk/music_sdk.dart' as sdk;
import '../sdk/playlist_catalog_sdk.dart';
import '../sdk/playlist_sdk.dart';
import '../sdk/qs_sdk.dart';
import '../storage/settings_store.dart';
import '../storage/apple_music_card_store.dart';

class MusicApi {
  MusicApi({
    Iterable<MusicSource> enabledSearchSources = kDefaultEnabledSearchSources,
    Iterable<MusicSource> searchSourceOrder = kDefaultDiscoverySourceOrder,
    AppleMusicCatalog? appleMusic,
    IkunAppleMusicClient? ikunAppleMusic,
    CeruAppleMusicClient? ceruAppleMusic,
    Future<AppleMusicService>? appleMusicService,
    Future<String?> Function(AppleMusicService)? readAppleMusicCard,
  }) : _enabledSearchSources = Set<MusicSource>.unmodifiable(
         enabledSearchSources.where(
           (source) => source != MusicSource.am || appleMusic != null,
         ),
       ),
       _searchSourceOrder = List<MusicSource>.unmodifiable(searchSourceOrder),
       _appleMusic = appleMusic,
       _ikunAppleMusic = ikunAppleMusic,
       _ceruAppleMusic = ceruAppleMusic,
       _appleMusicService = appleMusicService,
       _readAppleMusicCard = readAppleMusicCard;

  final Set<MusicSource> _enabledSearchSources;
  final List<MusicSource> _searchSourceOrder;
  final AppleMusicCatalog? _appleMusic;
  final IkunAppleMusicClient? _ikunAppleMusic;
  final CeruAppleMusicClient? _ceruAppleMusic;
  final Future<AppleMusicService>? _appleMusicService;
  final Future<String?> Function(AppleMusicService)? _readAppleMusicCard;

  Future<AppleMusicService> get _activeAppleMusicService =>
      _appleMusicService ?? Future.value(AppleMusicService.directory);

  IkunAppleMusicClient get _ikunCatalog =>
      _ikunAppleMusic ??
      (throw const AppleMusicException('ikun Apple Music 服务不可用'));

  AppleMusicCatalog get _appleCatalog =>
      _appleMusic ?? (throw const AppleMusicException('Apple Music 目录不可用'));

  Future<String> _appleCard(AppleMusicService service) async {
    final card = await _readAppleMusicCard?.call(service);
    if (card == null || card.isEmpty) {
      throw AppleMusicException(appleMusicCardRequiredMessage(service));
    }
    return card;
  }

  // Local: hits each music platform directly. There is no CancelToken here —
  // the aggregator and 5 platform SDKs don't thread it through to SdkHttp, so
  // accepting one at this layer would be misleading. Callers that need
  // "discard stale response" semantics should track requests by identity.
  Future<SearchResponse> searchMusic({
    required String keyword,
    required MusicSource source,
    int page = 1,
    int limit = 30,
  }) async {
    final includeAppleMusic =
        source == MusicSource.all &&
        _enabledSearchSources.contains(MusicSource.am);
    if (source == MusicSource.am ||
        (includeAppleMusic && _enabledSearchSources.length == 1)) {
      final service = await _activeAppleMusicService;
      final result = await _searchAppleSongs(service, keyword, page, limit);
      return SearchResponse(
        list: sortByKeyword(result.songs, keyword),
        page: page,
        limit: limit,
        allPage: result.hasMore ? page + 1 : page,
        total: result.total ?? result.songs.length,
        source: source,
      );
    }
    // Preserve each platform's failure isolation in the aggregate search.
    final apple = includeAppleMusic
        ? searchMusic(
            keyword: keyword,
            source: MusicSource.am,
            page: page,
            limit: limit,
          ).then<SearchResponse?>((value) => value, onError: (Object _) => null)
        : Future<SearchResponse?>.value();
    final result = await sdk.MusicSdkAggregator.search(
      keyword: keyword,
      source: source,
      enabledSources: _enabledSearchSources,
      sourceOrder: _searchSourceOrder,
      page: page,
      limit: limit,
    );
    final appleResult = await apple;
    return SearchResponse(
      list: appleResult == null
          ? result.list
          : sortByKeyword(
              dedupeMusic([...result.list, ...appleResult.list]),
              keyword,
            ),
      page: result.page,
      limit: result.limit,
      allPage: result.allPage,
      total: result.total + (appleResult?.total ?? 0),
      source: result.source,
      notices: includeAppleMusic && appleResult == null
          ? const ['Apple Music 暂时加载失败，请切换平台重试']
          : const [],
    );
  }

  // Local: parallel tip from each platform with round-robin merge.
  Future<List<String>> searchTip({
    required String keyword,
    required MusicSource source,
    int limit = 8,
  }) {
    return sdk.MusicSdkAggregator.tip(
      keyword: keyword,
      source: source,
      enabledSources: _enabledSearchSources,
      sourceOrder: _searchSourceOrder,
      limit: limit,
    );
  }

  Future<SearchResponse> searchContent({
    required String keyword,
    required MusicSource source,
    required SearchCategory category,
    int page = 1,
    int limit = 30,
  }) async {
    if (category == SearchCategory.songs) {
      return searchMusic(
        keyword: keyword,
        source: source,
        page: page,
        limit: limit,
      );
    }
    final categories = category == SearchCategory.all
        ? [
            SearchCategory.artists,
            SearchCategory.songs,
            SearchCategory.playlists,
            SearchCategory.albums,
          ]
        : [category];
    final sources = source == MusicSource.all
        ? {
            ..._searchSourceOrder,
            ..._enabledSearchSources,
          }.where(_enabledSearchSources.contains).toList()
        : _enabledSearchSources.contains(source)
        ? [source]
        : <MusicSource>[];
    final appleService = sources.contains(MusicSource.am)
        ? await _activeAppleMusicService
        : AppleMusicService.directory;
    final notices = <String>[];
    if (category == SearchCategory.all &&
        !sources.any((s) => CatalogSdk.supports(s, SearchCategory.artists))) {
      notices.add('当前平台仅支持歌曲搜索，可切换平台查找艺人、歌单和专辑');
    }
    final catalog = <SearchCategory, List<CatalogItem>>{};
    SearchResponse? songs;
    var total = 0;
    var hasMore = false;
    final pageSize = category == SearchCategory.all
        ? 6
        : source == MusicSource.qs
        ? qsSearchPageSize
        : limit;
    await Future.wait(
      categories.map((type) async {
        if (type == SearchCategory.songs) {
          try {
            songs = await searchMusic(
              keyword: keyword,
              source: source,
              page: page,
              limit: pageSize,
            );
          } catch (_) {
            notices.add('歌曲暂时加载失败，请在歌曲分类中重试');
          }
          return;
        }
        final targets = sources.where((s) {
          if (s == MusicSource.am &&
              appleService == AppleMusicService.ikun &&
              type == SearchCategory.playlists) {
            return false;
          }
          return CatalogSdk.supports(s, type);
        }).toList();
        if (targets.isEmpty) {
          if (category == SearchCategory.all) return;
          notices.add(
            '${source == MusicSource.all ? '已启用的平台' : source.label}暂不支持${type.label}搜索',
          );
          return;
        }
        final results = await Future.wait(
          targets.map((s) async {
            try {
              return await (s == MusicSource.am
                      ? _searchAppleCatalog(
                          appleService,
                          keyword,
                          type,
                          page,
                          pageSize,
                        )
                      : CatalogSdk.search(keyword, s, type, page, pageSize))
                  .timeout(const Duration(seconds: 25));
            } catch (_) {
              notices.add('${s.label}${type.label}加载失败，可切换平台或重试');
              return null;
            }
          }),
        );
        // Interleave sources so that the overview isn't occupied by one platform.
        final merged = <CatalogItem>[];
        final seen = <String>{};
        for (var index = 0; index < pageSize; index++) {
          for (final result in results.whereType<CatalogResult>()) {
            if (index < result.items.length &&
                seen.add(result.items[index].key)) {
              merged.add(result.items[index]);
            }
          }
        }
        catalog[type] = merged;
        for (final result in results.whereType<CatalogResult>()) {
          total += result.total;
          hasMore = hasMore || result.hasMore;
        }
      }),
    );
    return SearchResponse(
      list: songs?.list ?? const [],
      catalog: catalog,
      notices: [...notices, ...?songs?.notices],
      page: page,
      limit: pageSize,
      allPage: hasMore && category != SearchCategory.all ? page + 1 : page,
      total: total,
      source: source,
    );
  }

  Future<PlaylistInfo> getCollection({
    required MusicSource source,
    required String id,
    required OnlineCollectionKind kind,
    int? maxTracks,
  }) => switch (kind) {
    OnlineCollectionKind.playlist => parsePlaylist(
      input: id,
      source: source,
      maxTracks: maxTracks,
    ),
    OnlineCollectionKind.leaderboard => getLeaderboard(
      source: source,
      boardId: id,
      maxTracks: maxTracks,
    ),
    OnlineCollectionKind.artist || OnlineCollectionKind.album => _catalogDetail(
      source,
      id,
      artist: kind == OnlineCollectionKind.artist,
      maxTracks: maxTracks,
    ),
  };

  // Local: parses public playlists from all five platforms on-device.
  // Playback and download URL resolution are handled by MusicUrlResolver.
  Future<PlaylistInfo> parsePlaylist({
    required String input,
    MusicSource source = MusicSource.all,
    int? maxTracks,
  }) async {
    // Saved artist/album collections retain a typed origin, so refresh never
    // treats an album ID as a playlist ID from the same platform.
    if (input.startsWith('artist:') || input.startsWith('album:')) {
      final result = await _catalogDetail(
        source,
        input.substring(input.indexOf(':') + 1),
        artist: input.startsWith('artist:'),
        maxTracks: maxTracks,
      );
      return PlaylistInfo(
        id: input,
        name: result.name,
        source: result.source,
        tracks: result.tracks,
        coverUrl: result.coverUrl,
        creator: result.creator,
        description: result.description,
        trackCount: result.trackCount,
      );
    }
    if (source == MusicSource.am) {
      if (await _activeAppleMusicService == AppleMusicService.ikun) {
        throw const AppleMusicException('ikun 暂未提供 Apple Music 歌单详情');
      }
      return _appleCatalog.detail(
        input,
        kind: OnlineCollectionKind.playlist,
        maxTracks: maxTracks,
      );
    }
    return PlaylistSdk.parse(
      input: input,
      source: source,
      maxTracks: maxTracks,
    );
  }

  Future<List<PlaylistSummary>> featuredPlaylists({
    required MusicSource source,
    int page = 1,
    int limit = 20,
    String? categoryId,
  }) {
    return PlaylistCatalogSdk.featured(
      source,
      page: page,
      limit: limit,
      categoryId: categoryId,
    );
  }

  Future<List<LeaderboardSummary>> getLeaderboards(MusicSource source) async {
    if (source == MusicSource.qs) return qishuiSdk.boards();
    return LeaderboardSdk.boards(source);
  }

  Future<LeaderboardSummary> getLeaderboardPreview(
    LeaderboardSummary board, {
    int limit = 3,
  }) {
    return LeaderboardSdk.preview(board, limit: limit);
  }

  Future<PlaylistInfo> getLeaderboard({
    required MusicSource source,
    required String boardId,
    int? maxTracks,
  }) {
    return LeaderboardSdk.get(
      source: source,
      boardId: boardId,
      maxTracks: maxTracks,
    );
  }

  // Local: direct call to the platform lyric API for each source.
  Future<LyricInfo> getLyric({required MusicInfo musicInfo}) {
    if (musicInfo.source == MusicSource.am) return _appleLyric(musicInfo);
    return sdk.MusicSdkAggregator.getLyric(musicInfo);
  }

  Future<LyricInfo> _appleLyric(MusicInfo music) async {
    final service = await _activeAppleMusicService;
    if (service == AppleMusicService.directory) {
      return const LyricInfo(lyric: '');
    }
    final card = await _appleCard(service);
    return switch (service) {
      AppleMusicService.ikun => _ikunCatalog.getLyric(card, music),
      AppleMusicService.ceru =>
        (_ceruAppleMusic ??
                (throw const AppleMusicException('聆澜 Apple Music 服务不可用')))
            .getLyric(card, music),
      AppleMusicService.directory => const LyricInfo(lyric: ''),
    };
  }

  Future<({List<MusicInfo> songs, bool hasMore, int? total})> _searchAppleSongs(
    AppleMusicService service,
    String keyword,
    int page,
    int limit,
  ) async {
    if (service == AppleMusicService.ikun) {
      return _ikunCatalog.searchSongs(
        await _appleCard(service),
        keyword,
        page,
        limit,
      );
    }
    // The Ceru plugin reads Apple Music's public catalogue for metadata.
    final result = await _appleCatalog.searchSongs(keyword, page, limit);
    return (songs: result.songs, hasMore: result.hasMore, total: null);
  }

  Future<CatalogResult> _searchAppleCatalog(
    AppleMusicService service,
    String keyword,
    SearchCategory category,
    int page,
    int limit,
  ) async {
    if (service == AppleMusicService.ikun) {
      return _ikunCatalog.search(
        await _appleCard(service),
        keyword,
        category,
        page,
        limit,
      );
    }
    return _appleCatalog.search(keyword, category, page, limit);
  }

  Future<PlaylistInfo> _catalogDetail(
    MusicSource source,
    String id, {
    required bool artist,
    int? maxTracks,
  }) async {
    if (source == MusicSource.am) {
      final service = await _activeAppleMusicService;
      if (service == AppleMusicService.ikun) {
        return _ikunCatalog.detail(
          await _appleCard(service),
          id,
          artist: artist,
          maxTracks: maxTracks,
        );
      }
      return _appleCatalog.detail(
        id,
        kind: artist ? OnlineCollectionKind.artist : OnlineCollectionKind.album,
        maxTracks: maxTracks,
      );
    }
    return CatalogSdk.detail(source, id, artist: artist, maxTracks: maxTracks);
  }

  // Local: returns the picUrl already on the MusicInfo (faster path), or
  // hits the source-specific cover endpoint.
  Future<String?> getPicUrl({
    required MusicInfo musicInfo,
    bool preferCached = true,
  }) {
    return sdk.MusicSdkAggregator.getPicUrl(
      musicInfo,
      preferCached: preferCached,
    );
  }
}

final musicApiProvider = Provider<MusicApi>((ref) {
  final enabledSearchSources = ref.watch(effectiveSearchSourcesProvider);
  final searchSourceOrder = ref.watch(
    settingsProvider.select((settings) => settings.discoverySourceOrder),
  );
  return MusicApi(
    enabledSearchSources: enabledSearchSources,
    searchSourceOrder: searchSourceOrder,
    appleMusic: ref.watch(appleMusicCatalogProvider),
    ikunAppleMusic: ref.watch(ikunAppleMusicClientProvider),
    ceruAppleMusic: ref.watch(ceruAppleMusicClientProvider),
    appleMusicService: ref.watch(appleMusicServiceProvider.future),
    readAppleMusicCard: (service) =>
        ref.read(appleMusicCardFor(service).future),
  );
});

String describeDioError(Object error) {
  if (error is DioException) {
    final response = error.response?.data;
    if (response is Map && response['message'] is String) {
      return response['message'] as String;
    }
    if (error.type == DioExceptionType.connectionTimeout) return '连接超时';
    if (error.type == DioExceptionType.receiveTimeout) return '接收超时';
    if (error.type == DioExceptionType.sendTimeout) return '发送超时';
    if (error.type == DioExceptionType.connectionError) return '无法连接到服务器';
    if (error.type == DioExceptionType.cancel) return '请求已取消';
    if (error.message != null && error.message!.isNotEmpty) {
      return error.message!;
    }
    return '请求失败';
  }
  return error.toString();
}
