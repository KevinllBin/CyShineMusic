import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/dio_factory.dart';
import '../../core/api/music_api.dart';
import '../../core/models/apple_music_service.dart';
import '../../core/models/catalog_result.dart';
import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/search_response.dart';
import '../../core/models/search_category.dart';
import '../../core/services/app_logger.dart';
import '../../core/storage/settings_store.dart';

class SearchQuery {
  const SearchQuery({
    required this.keyword,
    required this.source,
    required this.page,
    this.category = SearchCategory.all,
  });

  final String keyword;
  final MusicSource source;
  final int page;
  final SearchCategory category;

  SearchQuery copyWith({
    String? keyword,
    MusicSource? source,
    int? page,
    SearchCategory? category,
  }) => SearchQuery(
    keyword: keyword ?? this.keyword,
    source: source ?? this.source,
    page: page ?? this.page,
    category: category ?? this.category,
  );

  @override
  bool operator ==(Object other) =>
      other is SearchQuery &&
      other.keyword == keyword &&
      other.source == source &&
      other.page == page &&
      other.category == category;

  @override
  int get hashCode => Object.hash(keyword, source, page, category);
}

class SearchState {
  const SearchState({
    this.keyword = '',
    this.category = SearchCategory.all,
    this.source = MusicSource.all,
    this.page = 1,
    this.loading = false,
    this.loadingMore = false,
    this.error,
    this.loadMoreError,
    this.response,
    this.searchActive = false,
  });

  final String keyword;
  final SearchCategory category;
  final MusicSource source;
  final int page;
  final bool loading;
  final bool loadingMore;
  final String? error;
  final String? loadMoreError;
  final SearchResponse? response;
  final bool searchActive;

  bool get isSearchActive =>
      searchActive || loading || response != null || keyword.trim().isNotEmpty;

  bool get canLoadMore {
    if (loading || loadingMore || category == SearchCategory.all) return false;
    final current = response;
    if (current == null || !current.hasResults) return false;
    return current.allPage <= 0 || page < current.allPage;
  }

  SearchState copyWith({
    SearchCategory? category,
    String? keyword,
    MusicSource? source,
    int? page,
    bool? loading,
    bool? loadingMore,
    Object? error = _sentinel,
    Object? loadMoreError = _sentinel,
    Object? response = _sentinel,
    bool? searchActive,
  }) => SearchState(
    category: category ?? this.category,
    keyword: keyword ?? this.keyword,
    source: source ?? this.source,
    page: page ?? this.page,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    error: identical(error, _sentinel) ? this.error : error as String?,
    loadMoreError: identical(loadMoreError, _sentinel)
        ? this.loadMoreError
        : loadMoreError as String?,
    response: identical(response, _sentinel)
        ? this.response
        : response as SearchResponse?,
    searchActive: searchActive ?? this.searchActive,
  );

  static const _sentinel = Object();
}

class SearchController extends Notifier<SearchState> {
  Object? _activeRequest;
  final Map<SearchQuery, SearchResponse> _responseCache =
      <SearchQuery, SearchResponse>{};
  final Map<SearchCategory, SearchResponse> _accumulatedResponses =
      <SearchCategory, SearchResponse>{};
  int _settingsRevision = 0;
  bool _sourceSelectedInSession = false;
  final Map<SearchCategory, int> _categoryPages = {};
  final Map<SearchQuery, Future<SearchResponse>> _inFlight =
      <SearchQuery, Future<SearchResponse>>{};

  @override
  SearchState build() {
    ref.onDispose(() {
      _activeRequest = null;
      _settingsRevision++;
      _responseCache.clear();
      _accumulatedResponses.clear();
      _inFlight.clear();
    });
    ref.listen<Set<MusicSource>>(effectiveSearchSourcesProvider, (
      previous,
      next,
    ) {
      _activeRequest = Object();
      _settingsRevision++;
      _categoryPages.clear();
      _accumulatedResponses.clear();
      _inFlight.clear();
      _responseCache.removeWhere(
        (query, _) =>
            query.source == MusicSource.all ||
            query.source == MusicSource.am ||
            (query.source != MusicSource.all && !next.contains(query.source)),
      );
      final activeSource = state.isSearchActive
          ? _sourceEnabled(state.source, next)
                ? state.source
                : _defaultSearchSource(next)
          : _defaultSearchSource(next);
      final keyword = state.keyword;
      state = state.copyWith(
        source: activeSource,
        page: 1,
        loading: false,
        loadingMore: false,
        error: null,
        loadMoreError: null,
        response: null,
      );
      if (keyword.trim().isNotEmpty) {
        unawaited(search(keyword: keyword, source: activeSource));
      }
    });
    ref.listen<MusicSource>(
      settingsProvider.select((settings) => settings.defaultSearchSource),
      (previous, next) {
        if (state.isSearchActive || _sourceSelectedInSession) return;
        final source = _defaultSearchSource();
        if (state.source == source) return;
        state = state.copyWith(source: source);
      },
    );
    ref.listen<List<MusicSource>>(
      settingsProvider.select((settings) => settings.discoverySourceOrder),
      (previous, next) {
        if (state.source == MusicSource.all) _activeRequest = Object();
        _settingsRevision++;
        _categoryPages.clear();
        _accumulatedResponses.clear();
        _inFlight.clear();
        _responseCache.removeWhere(
          (query, _) => query.source == MusicSource.all,
        );
        if (state.isSearchActive &&
            state.source == MusicSource.all &&
            state.keyword.trim().isNotEmpty) {
          unawaited(search(keyword: state.keyword, source: MusicSource.all));
        }
      },
    );
    ref.listen<AppleMusicService>(
      settingsProvider.select((settings) => settings.appleMusicService),
      (previous, next) {
        if (previous == next) return;
        final affectsCurrent =
            state.source == MusicSource.am || state.source == MusicSource.all;
        if (affectsCurrent) _activeRequest = Object();
        _settingsRevision++;
        _categoryPages.clear();
        _accumulatedResponses.clear();
        _inFlight.clear();
        _responseCache.removeWhere(
          (query, _) =>
              query.source == MusicSource.am || query.source == MusicSource.all,
        );
        if (state.isSearchActive &&
            affectsCurrent &&
            state.keyword.trim().isNotEmpty) {
          unawaited(search(keyword: state.keyword, source: state.source));
        }
      },
    );
    ref.listen<AppleMusicStorefront>(
      settingsProvider.select((settings) => settings.appleMusicStorefront),
      (previous, next) {
        if (previous == next) return;
        if (ref.read(settingsProvider).appleMusicService !=
            AppleMusicService.ceru) {
          return;
        }
        final affectsCurrent =
            state.source == MusicSource.am || state.source == MusicSource.all;
        if (affectsCurrent) _activeRequest = Object();
        _settingsRevision++;
        _categoryPages.clear();
        _accumulatedResponses.clear();
        _inFlight.clear();
        _responseCache.removeWhere(
          (query, _) =>
              query.source == MusicSource.am || query.source == MusicSource.all,
        );
        if (state.isSearchActive &&
            affectsCurrent &&
            state.keyword.trim().isNotEmpty) {
          unawaited(search(keyword: state.keyword, source: state.source));
        }
      },
    );
    return SearchState(source: _defaultSearchSource());
  }

  void setSource(MusicSource source) {
    final enabled = ref.read(effectiveSearchSourcesProvider);
    if (source != MusicSource.all && !enabled.contains(source)) return;
    _sourceSelectedInSession = true;
    if (source == state.source) return;
    _categoryPages.clear();
    _accumulatedResponses.clear();
    state = state.copyWith(
      source: source,
      loadingMore: false,
      loadMoreError: null,
    );
    if (state.keyword.trim().isNotEmpty) {
      search(keyword: state.keyword, source: source, page: 1);
    }
  }

  void setCategory(SearchCategory category) {
    if (category == state.category) return;
    _categoryPages[state.category] = state.page;
    final currentResponse = state.response;
    if (!state.loading &&
        state.error == null &&
        currentResponse != null &&
        currentResponse.notices.isEmpty) {
      _accumulatedResponses[state.category] = currentResponse;
    }
    final accumulated = _accumulatedResponses[category];
    if (accumulated != null && state.keyword.isNotEmpty) {
      _activeRequest = Object();
      state = state.copyWith(
        category: category,
        page: accumulated.page,
        response: accumulated,
        loading: false,
        loadingMore: false,
        error: null,
        loadMoreError: null,
      );
      return;
    }
    final page = _categoryPages[category] ?? 1;
    state = state.copyWith(
      category: category,
      page: page,
      response: null,
      loadingMore: false,
      error: null,
      loadMoreError: null,
    );
    if (state.keyword.isNotEmpty) {
      unawaited(search(keyword: state.keyword, page: page));
    }
  }

  Future<void> search({
    required String keyword,
    MusicSource? source,
    int page = 1,
  }) async {
    final cleaned = keyword.trim();
    if (cleaned.isEmpty) {
      state = state.copyWith(error: '请输入歌名、歌手或专辑');
      return;
    }

    final activeSource = source ?? state.source;
    if (cleaned != state.keyword || activeSource != state.source) {
      _categoryPages.clear();
      _accumulatedResponses.clear();
    }
    final revision = _settingsRevision;
    final query = SearchQuery(
      keyword: cleaned,
      source: activeSource,
      page: page,
      category: state.category,
    );

    // Identity-only marker: the underlying SDK fan-out doesn't accept a
    // CancelToken, so we just stamp each call with a fresh Object() and
    // discard the result if a newer call has started since.
    final request = Object();
    _activeRequest = request;

    state = state.copyWith(
      keyword: cleaned,
      source: activeSource,
      page: page,
      loading: false,
      loadingMore: false,
      error: null,
      loadMoreError: null,
      searchActive: true,
      response: null,
    );

    final cached = _responseCache[query];
    if (cached != null) {
      _accumulatedResponses[query.category] = cached;
      state = state.copyWith(response: cached);
      return;
    }

    state = state.copyWith(loading: true);
    final existing = _inFlight[query];
    final future =
        existing ??
        Future<SearchResponse>.sync(
          () => ref
              .read(musicApiProvider)
              .searchContent(
                keyword: cleaned,
                source: activeSource,
                category: query.category,
                page: page,
              ),
        );
    if (existing == null) {
      _inFlight[query] = future;
    }
    unawaited(
      AppLogger.write(
        'search',
        '${existing == null ? 'START' : 'JOIN'} keyword="$cleaned" '
            'source=${activeSource.code} page=$page '
            'adapter=${currentNetworkAdapterLabel()}',
      ),
    );
    try {
      final result = await future;
      // Catalog failures are returned as notices, not thrown. Keep them
      // retryable when a user switches categories or submits the query again.
      if (revision == _settingsRevision && result.notices.isEmpty) {
        if (_responseCache.length >= 48) {
          _responseCache.remove(_responseCache.keys.first);
        }
        _responseCache[query] = result;
      }
      if (!identical(request, _activeRequest)) return;
      unawaited(
        AppLogger.write(
          'search',
          'OK keyword="$cleaned" source=${activeSource.code} '
              'page=$page count=${result.list.length}',
        ),
      );
      if (result.notices.isEmpty) {
        _accumulatedResponses[query.category] = result;
      }
      state = state.copyWith(loading: false, response: result, error: null);
    } on DioException catch (e) {
      if (!identical(request, _activeRequest)) return;
      unawaited(
        AppLogger.write(
          'search',
          'FAIL keyword="$cleaned" source=${activeSource.code} '
              'page=$page error=$e',
        ),
      );
      state = state.copyWith(loading: false, error: describeDioError(e));
    } catch (e) {
      if (!identical(request, _activeRequest)) return;
      unawaited(
        AppLogger.write(
          'search',
          'FAIL keyword="$cleaned" source=${activeSource.code} '
              'page=$page error=$e',
        ),
      );
      state = state.copyWith(loading: false, error: e.toString());
    } finally {
      if (existing == null && identical(_inFlight[query], future)) {
        _inFlight.remove(query);
      }
    }
  }

  /// Appends the next page of results in-place for desktop infinite scrolling.
  Future<void> loadMore() async {
    if (!state.canLoadMore || state.keyword.trim().isEmpty) return;
    final currentResponse = state.response;
    if (currentResponse == null) return;

    final cleaned = state.keyword.trim();
    final activeSource = state.source;
    final activeCategory = state.category;
    final nextPage = state.page + 1;
    final revision = _settingsRevision;
    final parentRequest = _activeRequest;
    final query = SearchQuery(
      keyword: cleaned,
      source: activeSource,
      page: nextPage,
      category: activeCategory,
    );

    state = state.copyWith(loadingMore: true, loadMoreError: null);

    try {
      SearchResponse nextResult;
      final cached = _responseCache[query];
      if (cached != null) {
        nextResult = cached;
      } else {
        final existing = _inFlight[query];
        final future =
            existing ??
            Future<SearchResponse>.sync(
              () => ref
                  .read(musicApiProvider)
                  .searchContent(
                    keyword: cleaned,
                    source: activeSource,
                    category: activeCategory,
                    page: nextPage,
                  ),
            );
        if (existing == null) {
          _inFlight[query] = future;
        }
        try {
          nextResult = await future;
          if (revision == _settingsRevision && nextResult.notices.isEmpty) {
            if (_responseCache.length >= 48) {
              _responseCache.remove(_responseCache.keys.first);
            }
            _responseCache[query] = nextResult;
          }
        } finally {
          if (existing == null && identical(_inFlight[query], future)) {
            _inFlight.remove(query);
          }
        }
      }

      if (!identical(parentRequest, _activeRequest) ||
          state.keyword != cleaned ||
          state.source != activeSource ||
          state.category != activeCategory) {
        return;
      }

      final merged = _mergeNextPage(
        current: currentResponse,
        next: nextResult,
        category: activeCategory,
        nextPage: nextPage,
      );
      _categoryPages[activeCategory] = merged.page;
      if (merged.notices.isEmpty) {
        _accumulatedResponses[activeCategory] = merged;
      }
      state = state.copyWith(
        page: merged.page,
        response: merged,
        loadingMore: false,
        loadMoreError: null,
      );
    } on DioException catch (e) {
      if (!identical(parentRequest, _activeRequest)) return;
      state = state.copyWith(
        loadingMore: false,
        loadMoreError: describeDioError(e),
      );
    } catch (e) {
      if (!identical(parentRequest, _activeRequest)) return;
      state = state.copyWith(loadingMore: false, loadMoreError: e.toString());
    }
  }

  SearchResponse _mergeNextPage({
    required SearchResponse current,
    required SearchResponse next,
    required SearchCategory category,
    required int nextPage,
  }) {
    if (category == SearchCategory.songs) {
      final seen = <String>{
        for (final song in current.list) '${song.source.code}:${song.id}',
      };
      final additions = <MusicInfo>[
        for (final song in next.list)
          if (seen.add('${song.source.code}:${song.id}')) song,
      ];
      final exhausted = additions.isEmpty;
      return SearchResponse(
        list: exhausted ? current.list : [...current.list, ...additions],
        catalog: current.catalog,
        notices: [...current.notices, ...next.notices],
        page: exhausted ? current.page : nextPage,
        limit: current.limit,
        allPage: exhausted
            ? current.page
            : (next.allPage > 0 ? next.allPage : nextPage + 1),
        total: next.total > current.total ? next.total : current.total,
        source: current.source,
      );
    }

    final existingItems = current.catalog[category] ?? const <CatalogItem>[];
    final seen = <String>{for (final item in existingItems) item.key};
    final incoming = next.catalog[category] ?? const <CatalogItem>[];
    final additions = <CatalogItem>[
      for (final item in incoming)
        if (seen.add(item.key)) item,
    ];
    final exhausted = additions.isEmpty;
    final nextCatalog = <SearchCategory, List<CatalogItem>>{
      ...current.catalog,
      category: exhausted ? existingItems : [...existingItems, ...additions],
    };
    return SearchResponse(
      list: current.list,
      catalog: nextCatalog,
      notices: [...current.notices, ...next.notices],
      page: exhausted ? current.page : nextPage,
      limit: current.limit,
      allPage: exhausted
          ? current.page
          : (next.allPage > 0 ? next.allPage : nextPage + 1),
      total: next.total > current.total ? next.total : current.total,
      source: current.source,
    );
  }

  void retry() {
    _accumulatedResponses.remove(state.category);
    _responseCache.remove(
      SearchQuery(
        keyword: state.keyword,
        source: state.source,
        page: state.page,
        category: state.category,
      ),
    );
    unawaited(search(keyword: state.keyword, page: state.page));
  }

  void clearError() {
    if (state.error != null) state = state.copyWith(error: null);
  }

  void resetToDiscovery({bool preserveSource = false}) {
    _categoryPages.clear();
    _accumulatedResponses.clear();
    _activeRequest = Object();
    final enabled = ref.read(effectiveSearchSourcesProvider);
    final nextSource = preserveSource && _sourceEnabled(state.source, enabled)
        ? state.source
        : _defaultSearchSource(enabled);
    if (!preserveSource) _sourceSelectedInSession = false;
    state = SearchState(source: nextSource);
  }

  bool _sourceEnabled(MusicSource source, Set<MusicSource> enabled) =>
      source == MusicSource.all || enabled.contains(source);

  MusicSource _defaultSearchSource([Set<MusicSource>? enabledSources]) {
    final settings = ref.read(settingsProvider);
    final enabled =
        enabledSources ??
        ref.read<Set<MusicSource>>(effectiveSearchSourcesProvider);
    return settings.effectiveDefaultSearchSource(enabled);
  }
}

final searchControllerProvider =
    NotifierProvider<SearchController, SearchState>(SearchController.new);
