import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/leaderboard_info.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/playlist_info.dart';
import 'package:cy_shine_music/core/models/playlist_summary.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/features/discovery/discovery_controller.dart';
import 'package:cy_shine_music/features/discovery/discovery_page.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/search/search_page.dart';
import 'package:cy_shine_music/features/shell/desktop_app_shell.dart';
import 'package:cy_shine_music/features/shell/widgets/shell_header.dart';
import 'package:cy_shine_music/router.dart';

import 'helpers/prism_test_environment.dart';

const _testSources = <MusicSource>[
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.tx,
  MusicSource.wy,
  MusicSource.mg,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'desktop root redirects to /discover without overlapping ShellHeader',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final fake = _FakeDesktopDiscoveryApi();
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter();
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(fake),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      addTearDown(() {
        container.dispose();
        router.dispose();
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
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.path, '/discover');
      expect(find.byType(DesktopAppShell), findsOneWidget);
      expect(find.byType(DiscoveryPage), findsOneWidget);
      expect(find.byType(ShellHeader), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop /search hides ShellHeader so no CyshineMusic title overlaps SearchPage',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useViewport(tester, const Size(1440, 900));
      final prefs = await _freshPrefs();
      final fake = _FakeDesktopDiscoveryApi();
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter(initialLocation: '/search');
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(fake),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      addTearDown(() {
        container.dispose();
        router.dispose();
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
      await tester.pumpAndSettle();

      expect(router.routeInformationProvider.value.uri.path, '/search');
      expect(find.byType(DesktopAppShell), findsOneWidget);
      expect(find.byType(SearchPage), findsOneWidget);
      expect(find.byType(ShellHeader), findsNothing);
      expect(
        find.byKey(const ValueKey('desktop-search-title')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop discovery fills wide screens with uniform cards and multi-column leaderboards',
    (tester) async {
      await _useViewport(tester, const Size(1680, 1200));
      final prefs = await _freshPrefs();
      final fake = _FakeDesktopDiscoveryApi();
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _appWithContainer(container, const DiscoveryPage()),
      );
      await tester.pumpAndSettle();

      // Leaderboards span across 5 columns on a 1680px canvas (not capped at 960px).
      final boardRects = [
        for (var i = 1; i <= 5; i++)
          tester.getRect(find.byKey(ValueKey('leaderboard-preview-kw:$i'))),
      ];
      expect(boardRects.map((r) => r.top.round()).toSet(), hasLength(1));
      expect(boardRects.last.right, greaterThan(1600));

      // Playlist cards fill the full screen width (8+ columns on 1680px) with
      // strictly uniform width & height (no random aspect-ratio sizes).
      final cardRects = [
        for (var i = 1; i <= 16; i++)
          tester.getRect(find.byKey(ValueKey('discovery-card-kw:$i'))),
      ];
      final uniqueColumns = cardRects.map((r) => r.left.round()).toSet();
      expect(uniqueColumns.length, greaterThanOrEqualTo(8));
      expect(
        cardRects.map((r) => r.right).reduce((a, b) => a > b ? a : b),
        greaterThan(1600),
      );

      final firstSize = cardRects.first.size;
      for (final rect in cardRects) {
        expect(rect.width, closeTo(firstSize.width, 0.5));
        expect(rect.height, closeTo(firstSize.height, 0.5));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop inline platform tabs, category pills, refresh, and right-click preview work smoothly',
    (tester) async {
      await _useViewport(tester, const Size(1440, 960));
      final prefs = await _freshPrefs();
      final fake = _FakeDesktopDiscoveryApi();
      final container = ProviderContainer(
        overrides: [
          discoverySourcesProvider.overrideWithValue(_testSources),
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicApiProvider.overrideWithValue(fake),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _appWithContainer(container, const DiscoveryPage()),
      );
      await tester.pumpAndSettle();

      expect(container.read(selectedDiscoverySourceProvider), MusicSource.kw);
      expect(find.byType(prism.SegmentedControl<MusicSource>), findsOneWidget);
      expect(find.byType(prism.TonalButtonGroup), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-discovery-order-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-discovery-refresh-button')),
        findsOneWidget,
      );
      expect(find.byType(prism.Chip), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('desktop-discovery-category-new')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-discovery-category-hot')),
        findsOneWidget,
      );

      // Switch platform via inline header pill to Kugou (5 categories).
      await tester.tap(
        find.byKey(const ValueKey('desktop-discovery-source-kg')),
      );
      await tester.pumpAndSettle();
      expect(container.read(selectedDiscoverySourceProvider), MusicSource.kg);
      expect(
        find.byKey(const ValueKey('desktop-discovery-category-8')),
        findsOneWidget,
      );

      final boardBefore = tester.element(
        find.byKey(const ValueKey('leaderboard-preview-kg:1')),
      );

      // Switch category via inline pill; leaderboard stays mounted in place.
      await tester.tap(
        find.byKey(const ValueKey('desktop-discovery-category-6')),
      );
      await tester.pumpAndSettle();
      expect(
        container.read(selectedDiscoveryCategoryProvider(MusicSource.kg)),
        '6',
      );
      expect(
        tester.element(find.byKey(const ValueKey('leaderboard-preview-kg:1'))),
        same(boardBefore),
      );

      // Switch to NetEase (single category) -> category pills hide cleanly.
      await tester.tap(
        find.byKey(const ValueKey('desktop-discovery-source-wy')),
      );
      await tester.pumpAndSettle();
      expect(container.read(selectedDiscoverySourceProvider), MusicSource.wy);
      expect(
        find.byKey(const ValueKey('desktop-discovery-category-hot')),
        findsNothing,
      );

      // Click desktop refresh button.
      final callsBefore = fake.featuredCalls;
      await tester.tap(
        find.byKey(const ValueKey('desktop-discovery-refresh-button')),
      );
      await tester.pumpAndSettle();
      expect(fake.featuredCalls, greaterThan(callsBefore));

      // Right-click a playlist card -> opens PlaylistPreviewDialog.
      final cardCenter = tester.getCenter(
        find.byKey(const ValueKey('discovery-card-wy:1')),
      );
      await tester.tapAt(cardCenter, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.byType(prism.FloatingDialog), findsOneWidget);
      expect(find.text('查看完整歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _useViewport(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<SharedPreferences> _freshPrefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

Widget _appWithContainer(ProviderContainer container, Widget home) {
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

class _FakeDesktopDiscoveryApi extends MusicApi {
  @override
  Future<List<String>> searchHotWords(MusicSource source) async => const [];

  int featuredCalls = 0;

  @override
  Future<List<PlaylistSummary>> featuredPlaylists({
    required MusicSource source,
    int page = 1,
    int limit = 30,
    String? categoryId,
  }) async {
    featuredCalls++;
    final start = (page - 1) * limit + 1;
    final count = page == 1 ? 20 : 0;
    return [
      for (var i = start; i < start + count; i++)
        PlaylistSummary(
          id: '$i',
          name: '${source.label}歌单 $i',
          source: source,
          creator: '${source.label}达人',
          trackCount: 25,
          playCount: 12000 + i * 100,
        ),
    ];
  }

  @override
  Future<List<LeaderboardSummary>> getLeaderboards(MusicSource source) async {
    return [
      for (var i = 1; i <= 6; i++)
        LeaderboardSummary(
          id: '${source.code}__$i',
          boardId: '$i',
          name: '${source.label}热榜 $i',
          source: source,
          updateFrequency: '每日更新',
        ),
    ];
  }

  @override
  Future<LeaderboardSummary> getLeaderboardPreview(
    LeaderboardSummary board, {
    int limit = 3,
  }) async {
    return board.copyWith(
      previewTracks: [
        for (var i = 1; i <= limit; i++) _music(board.source, i, '热歌 $i'),
      ],
    );
  }

  @override
  Future<PlaylistInfo> parsePlaylist({
    required String input,
    MusicSource source = MusicSource.all,
    int? maxTracks,
  }) async {
    return PlaylistInfo(
      id: input,
      name: '${source.label}歌单 $input',
      source: source,
      creator: '${source.label}达人',
      trackCount: 5,
      tracks: [for (var i = 1; i <= 5; i++) _music(source, i, '预览曲目 $i')],
    );
  }
}

MusicInfo _music(MusicSource source, int id, String name) {
  return MusicInfo.fromJson({
    'id': '${source.code}_$id',
    'name': name,
    'singer': '歌手 $id',
    'source': source.code,
    'interval': '03:20',
    'meta': {
      'songId': id,
      'albumName': '测试专辑',
      'qualitys': [
        {'type': Quality.k320.code, 'size': '8.00M'},
      ],
    },
  });
}
