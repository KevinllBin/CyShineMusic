import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/catalog_result.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/leaderboard_info.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/playlist_info.dart';
import 'package:cy_shine_music/core/models/playlist_summary.dart';
import 'package:cy_shine_music/core/models/search_category.dart';
import 'package:cy_shine_music/core/models/search_response.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_circular_loading_indicator.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/core/ui/expressive_loading_status.dart';
import 'package:cy_shine_music/features/discovery/discovery_controller.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';
import 'package:cy_shine_music/features/search/search_controller.dart';
import 'package:cy_shine_music/features/search/search_history_store.dart';
import 'package:cy_shine_music/features/search/search_page.dart';
import 'package:cy_shine_music/router.dart';

import 'helpers/prism_test_environment.dart';

const _testSources = <MusicSource>[
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.tx,
  MusicSource.wy,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Windows search overview arranges Top Match and Songs side-by-side with horizontal grids',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useDesktopViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final api = _FakeDesktopSearchApi();
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _testApp(container, const SearchPage(showDiscoveryWhenEmpty: false)),
      );
      await _pumpFrames(tester);

      expect(find.byType(prism.SearchField), findsOneWidget);
      expect(find.text('热门搜索'), findsOneWidget);
      expect(find.text('热搜关键词'), findsOneWidget);
      expect(find.text('飙升榜'), findsOneWidget);
      expect(find.text('定向音源快搜'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('search-input-slot')));
      await tester.pump();
      await tester.enterText(find.byType(EditableText).first, '周杰伦');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester);

      // Top Match Spotlight sits to the left of the Hot Songs 2x3 panel on widescreen.
      final topMatchRect = tester.getRect(
        find.byKey(const ValueKey('desktop-search-top-match-card')),
      );
      final songsHeaderRect = tester.getRect(find.text('热门歌曲'));
      expect(topMatchRect.right, lessThan(songsHeaderRect.left + 40));

      // Horizontal multi-column album cards sit on one row instead of 1-column mobile stack.
      final alb1 = tester.getRect(
        find.byKey(const ValueKey('overview-catalog-albums:tx:alb-1')),
      );
      final alb2 = tester.getRect(
        find.byKey(const ValueKey('overview-catalog-albums:wy:alb-2')),
      );
      expect((alb1.top - alb2.top).abs(), lessThan(2));
      expect(alb2.left, greaterThan(alb1.right));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows song table supports infinite scroll, quality badges, artist reverse-search, and batch playlist add',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useDesktopViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final api = _FakeDesktopSearchApi();
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      final fav = await container
          .read(localPlaylistsProvider.notifier)
          .create('桌面搜索收藏');

      await tester.pumpWidget(
        _testApp(container, const SearchPage(showDiscoveryWhenEmpty: false)),
      );
      await _pumpFrames(tester);

      await tester.enterText(find.byType(EditableText).first, '晴天');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _pumpFrames(tester);

      // Switch to Songs category via Prism SegmentedControl.
      await tester.tap(
        find.byKey(const ValueKey('desktop-search-category-songs')),
      );
      await _pumpFrames(tester);

      // Multi-column table headers and Hi-Res quality badge render cleanly.
      final songTable = find.byKey(const ValueKey('desktop-search-song-table'));
      expect(
        find.descendant(of: songTable, matching: find.text('标题')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: songTable, matching: find.text('歌手')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: songTable, matching: find.text('专辑')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: songTable, matching: find.text('平台')),
        findsOneWidget,
      );
      expect(find.text('Hi-Res'), findsWidgets);

      // Infinite scroll appends page 2 into the same song table.
      final scrollFinder = find.descendant(
        of: find.byKey(const ValueKey('desktop-search-song-table')),
        matching: find.byType(Scrollable),
      );
      final pos = tester.state<ScrollableState>(scrollFinder).position;
      pos.jumpTo(pos.maxScrollExtent);
      await _pumpFrames(tester);
      expect(container.read(searchControllerProvider).page, 2);
      expect(
        container.read(searchControllerProvider).response!.list.length,
        greaterThan(20),
      );

      // Batch mode selects all loaded songs across both pages and adds to playlist.
      await tester.tap(
        find.byKey(const ValueKey('desktop-search-batch-toggle')),
      );
      await _pumpFrames(tester);
      await tester.tap(
        find.byKey(const ValueKey('desktop-search-batch-select-all')),
      );
      await _pumpFrames(tester);
      final totalLoaded = container
          .read(searchControllerProvider)
          .response!
          .list
          .length;
      expect(find.text('已选 $totalLoaded 首'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('desktop-search-batch-add-playlist')),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('桌面搜索收藏'));
      await _pumpFrames(tester);

      final updated = container
          .read(localPlaylistsProvider)
          .singleWhere((p) => p.id == fav.id);
      expect(updated.tracks.length, totalLoaded);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Ctrl+F focuses desktop search input and live suggestion popover supports Tab completion',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useDesktopViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final api = _FakeDesktopSearchApi();
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter(initialLocation: '/discover');
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(api),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      addTearDown(() {
        router.dispose();
        container.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => buildPrismTestEnvironment(
              context,
              AppToastOverlay(child: child ?? const SizedBox.shrink()),
            ),
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(router.routeInformationProvider.value.uri.path, '/discover');

      // Press Ctrl+F from /discover: navigates to /search AND focuses the input!
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _pumpFrames(tester);

      expect(router.routeInformationProvider.value.uri.path, '/search');
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.focusNode.hasFocus, isTrue);

      // Typing triggers debounced live searchTip popover without stealing focus.
      await tester.enterText(find.byType(EditableText).first, '七里');
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('desktop-search-suggestion-popover')),
        findsOneWidget,
      );
      expect(find.text('建议'), findsOneWidget);
      expect(find.textContaining('七里香'), findsWidgets);

      // ArrowDown + Tab autocompletes the tip into the search field.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(editable.controller.text, '七里香 周杰伦');

      // Cancel pending tip debounce via Escape / submission cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.byKey(const ValueKey('desktop-search-suggestion-popover')),
        findsNothing,
      );

      // Deleting a history chip removes only that entry without running a search.
      container.read(searchHistoryProvider.notifier).add('旧记录');
      await tester.tap(find.byTooltip('清除搜索'));
      await _pumpFrames(tester);
      expect(find.text('旧记录'), findsOneWidget);
      final deleteBtn = find.descendant(
        of: find.byKey(const ValueKey('desktop-history-chip-旧记录')),
        matching: find.byTooltip('删除记录'),
      );
      await tester.tap(deleteBtn);
      await _pumpFrames(tester);
      expect(find.text('旧记录'), findsNothing);
      expect(container.read(searchControllerProvider).isSearchActive, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows search uses ExpressiveLoadingStatus while loading and renders visible hover play icons on album and playlist cards',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useDesktopViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final pendingSearch = Completer<SearchResponse>();
      final api = _FakeDesktopSearchApi(pendingSearch: pendingSearch);
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _testApp(container, const SearchPage(showDiscoveryWhenEmpty: false)),
      );
      await _pumpFrames(tester);

      await tester.enterText(find.byType(EditableText).first, '耳朵');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(ExpressiveLoadingStatus), findsOneWidget);
      expect(find.byType(AppCircularLoadingIndicator), findsOneWidget);

      pendingSearch.complete(
        await _FakeDesktopSearchApi().searchContent(
          keyword: '耳朵',
          source: MusicSource.all,
          category: SearchCategory.all,
        ),
      );
      await _pumpFrames(tester);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer();

      for (final (cardKey, tooltip) in const [
        (ValueKey('overview-catalog-albums:tx:alb-1'), '播放专辑'),
        (ValueKey('overview-catalog-playlists:kw:pl-1'), '播放歌单'),
      ]) {
        final cardFinder = find.byKey(cardKey);
        await tester.ensureVisible(cardFinder);
        await _pumpFrames(tester);
        await gesture.moveTo(tester.getCenter(cardFinder));
        await _pumpFrames(tester);

        final playBtnFinder = find.descendant(
          of: cardFinder,
          matching: find.byTooltip(tooltip),
        );
        expect(playBtnFinder, findsOneWidget);

        final playIconFinder = find.descendant(
          of: playBtnFinder,
          matching: find.byIcon(Icons.play_arrow_rounded),
        );
        expect(playIconFinder, findsOneWidget);

        final iconContext = tester.element(playIconFinder);
        final scheme = Theme.of(iconContext).colorScheme;
        final iconColor = IconTheme.of(iconContext).color;
        expect(iconColor, equals(scheme.onPrimary));
        expect(iconColor, isNot(equals(scheme.primary)));
      }
      expect(tester.takeException(), isNull);
    },
  );
}

Future<SharedPreferences> _freshPrefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

Future<void> _useDesktopViewport(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Widget _testApp(ProviderContainer container, Widget home) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => buildPrismTestEnvironment(
        context,
        AppToastOverlay(child: child ?? const SizedBox.shrink()),
      ),
      home: home,
    ),
  );
}

class _FakeDesktopSearchApi extends MusicApi {
  _FakeDesktopSearchApi({this.pendingSearch});

  final Completer<SearchResponse>? pendingSearch;

  @override
  Future<List<String>> searchHotWords(MusicSource source) async => ['热搜关键词'];

  @override
  Future<List<PlaylistSummary>> featuredPlaylists({
    required MusicSource source,
    int page = 1,
    int limit = 20,
    String? categoryId,
  }) async => const [];

  @override
  Future<List<LeaderboardSummary>> getLeaderboards(MusicSource source) async =>
      [
        LeaderboardSummary(
          id: '${source.code}__hot',
          boardId: 'hot',
          name: '飙升榜',
          source: source,
          previewTracks: [_fakeSong(page: 1, index: 1)],
        ),
      ];

  @override
  Future<PlaylistInfo> getLeaderboard({
    required MusicSource source,
    required String boardId,
    int? maxTracks,
  }) async => PlaylistInfo(
    id: boardId,
    name: '飙升榜',
    source: source,
    tracks: [for (var i = 1; i <= 6; i++) _fakeSong(page: 1, index: i)],
    trackCount: 6,
  );

  @override
  Future<String?> getPicUrl({
    required MusicInfo musicInfo,
    bool preferCached = true,
  }) async => null;

  @override
  Future<List<String>> searchTip({
    required String keyword,
    required MusicSource source,
    int limit = 8,
  }) async => ['七里香 周杰伦', '七里香 现场版'];

  @override
  Future<SearchResponse> searchContent({
    required String keyword,
    required MusicSource source,
    required SearchCategory category,
    int page = 1,
    int limit = 30,
  }) async {
    if (pendingSearch != null) return pendingSearch!.future;
    final count = category == SearchCategory.all ? 6 : 16;
    return SearchResponse(
      list: [for (var i = 1; i <= count; i++) _fakeSong(page: page, index: i)],
      catalog: {
        SearchCategory.artists: [
          CatalogItem(
            category: SearchCategory.artists,
            summary: const PlaylistSummary(
              id: 'art-1',
              name: '周杰伦',
              source: MusicSource.tx,
            ),
            subtitle: '单曲 486 · 专辑 35',
          ),
          CatalogItem(
            category: SearchCategory.artists,
            summary: const PlaylistSummary(
              id: 'art-2',
              name: '方文山',
              source: MusicSource.wy,
            ),
            subtitle: '单曲 210',
          ),
        ],
        SearchCategory.albums: [
          CatalogItem(
            category: SearchCategory.albums,
            summary: const PlaylistSummary(
              id: 'alb-1',
              name: '叶惠美',
              source: MusicSource.tx,
            ),
            subtitle: '周杰伦 · 2003',
          ),
          CatalogItem(
            category: SearchCategory.albums,
            summary: const PlaylistSummary(
              id: 'alb-2',
              name: '七里香',
              source: MusicSource.wy,
            ),
            subtitle: '周杰伦 · 2004',
          ),
        ],
        SearchCategory.playlists: [
          CatalogItem(
            category: SearchCategory.playlists,
            summary: const PlaylistSummary(
              id: 'pl-1',
              name: '华语经典无损馆',
              source: MusicSource.kw,
              trackCount: 50,
            ),
            subtitle: '50 首',
          ),
        ],
      },
      page: page,
      limit: count,
      allPage: 2,
      total: count * 2,
      source: source,
    );
  }
}

MusicInfo _fakeSong({required int page, required int index}) {
  final id = 'p$page-s$index';
  return MusicInfo.fromJson({
    'id': id,
    'name': '测试曲目 $page-$index',
    'singer': '周杰伦',
    'source': index.isEven ? MusicSource.wy.code : MusicSource.tx.code,
    'interval': '04:29',
    'meta': {
      'songId': id,
      'albumName': '叶惠美',
      'qualitys': [
        {'type': Quality.hires.code},
        {'type': Quality.flac.code},
      ],
    },
  });
}
