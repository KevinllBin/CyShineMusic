import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/playlist_info.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/discovery/online_playlist_detail_page.dart';
import 'package:cy_shine_music/features/playlists/playlist_detail_page.dart';
import 'package:cy_shine_music/features/playlists/playlist_models.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

const _wideLayoutKey = ValueKey('playlist-wide-layout');
const _infoPaneKey = ValueKey('playlist-wide-info-pane');
const _headerKey = ValueKey('immersive-playlist-header');
const _playAllKey = ValueKey('playlist-play-all');
const _favoriteKey = ValueKey('playlist-favorite');
const _skeletonKey = ValueKey('detail-track-skeleton');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('local detail switches to the wide two-pane layout at 1024x600', (
    tester,
  ) async {
    await _useViewport(tester, const Size(1024, 600));
    await _pumpLocalDetail(
      tester,
      playlist: _localPlaylist(),
      carPadMode: true,
    );

    expect(find.byKey(_wideLayoutKey), findsOneWidget);
    expect(find.byKey(_infoPaneKey), findsOneWidget);
    expect(find.byKey(_headerKey), findsNothing);
    expect(find.byKey(_playAllKey), findsOneWidget);
    // 非在线导入歌单没有「取消收藏」。
    expect(find.byKey(_favoriteKey), findsNothing);
    expect(find.text('First song'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('local detail keeps the immersive header on phones', (
    tester,
  ) async {
    await _useViewport(tester, const Size(390, 844));
    await _pumpLocalDetail(tester, playlist: _localPlaylist());

    expect(find.byKey(_headerKey), findsOneWidget);
    expect(find.byKey(_wideLayoutKey), findsNothing);
    expect(find.byKey(_playAllKey), findsOneWidget);
    expect(find.byKey(_favoriteKey), findsNothing);
    // 「添加到下一首播放」已从歌单行移除。
    expect(find.byIcon(Icons.playlist_add_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfavorite flow confirms, deletes and returns to /playlists', (
    tester,
  ) async {
    await _useViewport(tester, const Size(390, 844));
    final container = _newContainer(
      await _seedPreferences(_localPlaylist(online: true)),
    );
    final router = GoRouter(
      initialLocation: '/playlists/fav',
      routes: [
        GoRoute(
          path: '/playlists',
          builder: (_, _) => const Scaffold(body: Text('Playlist list stub')),
        ),
        GoRoute(
          path: '/playlists/:id',
          builder: (_, state) =>
              PlaylistDetailPage(playlistId: state.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          builder: buildPrismTestEnvironment,
          theme: _theme(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(_favoriteKey), findsOneWidget);
    expect(find.text('取消收藏'), findsOneWidget);

    // 取消分支：歌单保留、停在详情页。
    await tester.tap(find.byKey(_favoriteKey));
    await tester.pumpAndSettle();
    expect(find.text('取消收藏这个歌单？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(container.read(localPlaylistsProvider), hasLength(1));
    expect(router.routeInformationProvider.value.uri.path, '/playlists/fav');

    // 确认分支：删除并回到歌单列表。
    await tester.tap(find.byKey(_favoriteKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '取消收藏'),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(localPlaylistsProvider), isEmpty);
    expect(router.routeInformationProvider.value.uri.path, '/playlists');
    expect(find.text('Playlist list stub'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('online detail renders wide skeleton then data at 1024x600', (
    tester,
  ) async {
    await _useViewport(tester, const Size(1024, 600));
    SharedPreferences.setMockInitialValues({'car_pad_mode_enabled': true});
    final fake = _FakePlaylistApi(delayDetail: true);
    final container = _newContainer(
      await SharedPreferences.getInstance(),
      musicApi: fake,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: _theme(),
          home: const OnlinePlaylistDetailPage(
            source: MusicSource.kw,
            playlistId: '1',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(_wideLayoutKey), findsOneWidget);
    expect(find.byKey(_headerKey), findsNothing);
    expect(find.byKey(_skeletonKey), findsNWidgets(8));
    expect(find.byKey(_playAllKey), findsOneWidget);

    fake.completeDetail();
    await tester.pumpAndSettle();

    expect(find.byKey(_wideLayoutKey), findsOneWidget);
    expect(find.byKey(_skeletonKey), findsNothing);
    expect(find.text('Online track'), findsOneWidget);
    expect(find.byKey(_favoriteKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide info pane stacks play/favorite onto two rows', (
    tester,
  ) async {
    await _useViewport(tester, const Size(1024, 600));
    SharedPreferences.setMockInitialValues({'car_pad_mode_enabled': true});
    final container = _newContainer(
      await SharedPreferences.getInstance(),
      musicApi: _FakePlaylistApi(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: _theme(),
          home: const OnlinePlaylistDetailPage(
            source: MusicSource.kw,
            playlistId: '1',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 340dp 左列放不下两个并排按钮：收藏按钮换行，且都占满整行宽。
    final playRect = tester.getRect(find.byKey(_playAllKey));
    final favoriteRect = tester.getRect(find.byKey(_favoriteKey));
    expect(favoriteRect.top, greaterThanOrEqualTo(playRect.bottom));
    expect(favoriteRect.width, playRect.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone width keeps play/favorite on one row', (tester) async {
    await _useViewport(tester, const Size(390, 844));
    final container = _newContainer(
      await SharedPreferences.getInstance(),
      musicApi: _FakePlaylistApi(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: _theme(),
          home: const OnlinePlaylistDetailPage(
            source: MusicSource.kw,
            playlistId: '1',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final playRect = tester.getRect(find.byKey(_playAllKey));
    final favoriteRect = tester.getRect(find.byKey(_favoriteKey));
    expect(favoriteRect.top, playRect.top);
    expect(favoriteRect.left, greaterThan(playRect.right));
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail skeleton rows match the real row geometry on phones', (
    tester,
  ) async {
    await _useViewport(tester, const Size(390, 844));
    final fake = _FakePlaylistApi(delayDetail: true);
    final container = _newContainer(
      await SharedPreferences.getInstance(),
      musicApi: fake,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: _theme(),
          home: const OnlinePlaylistDetailPage(
            source: MusicSource.kw,
            playlistId: '1',
          ),
        ),
      ),
    );
    await tester.pump();

    final skeletons = find.byKey(_skeletonKey);
    // The lazy list only builds nearby rows; two rows suffice to check geometry.
    expect(skeletons, findsAtLeastNWidgets(2));
    final size = tester.getSize(skeletons.first);
    expect(size.height, 62);
    // SliverPadding 左右各 12，与数据行同宽。
    expect(size.width, 390 - 24);
    expect(
      tester.getTopLeft(skeletons.at(1)).dy -
          tester.getTopLeft(skeletons.first).dy,
      63,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Windows online detail automatically uses full-width Scheme A hero and table without CarPad mode',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useViewport(tester, const Size(1440, 900));
      final fake = _FakePlaylistApi();
      final container = _newContainer(
        await SharedPreferences.getInstance(),
        musicApi: fake,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            theme: _theme(),
            home: const OnlinePlaylistDetailPage(
              source: MusicSource.kw,
              playlistId: '1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktop-playlist-hero-layout')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-playlist-hero-banner')),
        findsOneWidget,
      );
      expect(find.byKey(_wideLayoutKey), findsNothing);
      expect(find.byKey(_headerKey), findsNothing);
      // Table columns are rendered cleanly on desktop.
      expect(find.text('#'), findsOneWidget);
      expect(find.text('标题'), findsOneWidget);
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('时长'), findsOneWidget);
      expect(find.text('Online track'), findsOneWidget);
      expect(find.text('Test album'), findsOneWidget);
      expect(find.text('03:30'), findsOneWidget);

      // Track row hover surface stretches edge-to-edge across the full desktop
      // viewport width while keeping columns aligned with the sticky header.
      final trackRow = find.byKey(const ValueKey('kw:online-1'));
      expect(trackRow, findsOneWidget);
      final trackRowRect = tester.getRect(trackRow);
      expect(trackRowRect.left, closeTo(0, 0.5));
      expect(trackRowRect.right, closeTo(1440, 0.5));
      expect(trackRowRect.width, closeTo(1440, 1.0));
      expect(
        tester.getRect(find.text('Test album')).left,
        closeTo(tester.getRect(find.text('专辑')).left, 1.0),
      );
      expect(
        tester.getRect(find.text('03:30')).right,
        closeTo(tester.getRect(find.text('时长')).right, 1.0),
      );

      // Uses native Flutter buttons across the page while retaining Prism list,
      // search, and press-surface primitives.
      expect(find.byType(prism.SliverPrismList), findsOneWidget);
      expect(find.byType(prism.SearchField), findsOneWidget);
      expect(find.byType(prism.FilledButton), findsNothing);
      expect(find.byType(prism.IconButton), findsNothing);
      expect(find.byType(FilledButton), findsAtLeastNWidgets(2));
      expect(find.byType(IconButton), findsAtLeastNWidgets(1));
      expect(find.byType(prism.PressSurface), findsAtLeastNWidgets(1));
      expect(find.byIcon(Icons.queue_play_next_rounded), findsNothing);
      expect(find.byIcon(Icons.playlist_add_rounded), findsNothing);
      expect(find.byIcon(Icons.download_rounded), findsNothing);

      // Inline search filters tracks directly without opening a top-bar overlay.
      await tester.enterText(
        find.byKey(const ValueKey('desktop-playlist-inline-search')),
        'no-such-song',
      );
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的歌曲'), findsOneWidget);

      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Online track'), findsOneWidget);

      // Inline batch mode uses PrismUI Checkbox and native Material batch pills.
      await tester.tap(
        find.byKey(const ValueKey('desktop-playlist-batch-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(prism.Checkbox), findsOneWidget);
      expect(find.byType(prism.FilledButton), findsNothing);
      expect(find.text('已选 0 首'), findsOneWidget);
      expect(find.text('批量下载'), findsOneWidget);
      final selectAllButton = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('全选'),
          matching: find.byType(FilledButton),
        ),
      );
      final selectAllTextStyle = selectAllButton.style?.textStyle?.resolve({});
      expect(selectAllTextStyle?.fontFamilyFallback, AppTheme.fontFallback);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 首'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows online detail left-aligns batch load-all notice with track heading',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useViewport(tester, const Size(1440, 900));
      final fake = _FakePlaylistApi(totalTrackCount: 68);
      final container = _newContainer(
        await SharedPreferences.getInstance(),
        musicApi: fake,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            theme: _theme(),
            home: const OnlinePlaylistDetailPage(
              source: MusicSource.kw,
              playlistId: '1',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('desktop-playlist-batch-toggle')),
      );
      await tester.pumpAndSettle();

      final statusFinder = find.text('当前可选 1 / 68 首');
      final loadAllFinder = find.text('加载全部');
      final headingFinder = find.text('歌曲  1/68');

      expect(statusFinder, findsOneWidget);
      expect(loadAllFinder, findsOneWidget);
      expect(headingFinder, findsOneWidget);
      expect(
        find.ancestor(of: loadAllFinder, matching: find.byType(TextButton)),
        findsOneWidget,
      );
      expect(find.byType(prism.FilledButton), findsNothing);
      expect(find.byType(prism.IconButton), findsNothing);

      final statusRect = tester.getRect(statusFinder);
      final loadAllRect = tester.getRect(loadAllFinder);
      final headingRect = tester.getRect(headingFinder);

      // Left edge of "当前可选 ..." aligns flush with "歌曲  1/68" below it.
      expect(statusRect.left, closeTo(headingRect.left, 1.0));
      // "加载全部" stays on the left right next to the status text instead of
      // being pushed to the right side of the window.
      expect(loadAllRect.left, greaterThan(statusRect.right));
      expect(loadAllRect.left - statusRect.right, lessThan(40));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows local playlist detail automatically uses Scheme A hero, multi-column table, and inline search',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await _useViewport(tester, const Size(1440, 900));
      await _pumpLocalDetail(
        tester,
        playlist: _localPlaylist(online: true),
        carPadMode: false,
      );

      expect(
        find.byKey(const ValueKey('desktop-playlist-hero-layout')),
        findsOneWidget,
      );
      expect(find.byKey(_wideLayoutKey), findsNothing);
      expect(find.byKey(_playAllKey), findsOneWidget);
      expect(find.byKey(_favoriteKey), findsOneWidget);
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('时长'), findsOneWidget);
      expect(find.text('First song'), findsOneWidget);
      expect(find.text('第二首'), findsOneWidget);

      final firstRow = find.byKey(
        const ValueKey('desktop-local-track-music:kw:track-1'),
      );
      expect(firstRow, findsOneWidget);
      final firstRowRect = tester.getRect(firstRow);
      expect(firstRowRect.left, closeTo(0, 0.5));
      expect(firstRowRect.right, closeTo(1440, 0.5));
      expect(firstRowRect.width, closeTo(1440, 1.0));
      expect(
        tester.getRect(find.text('Test album').first).left,
        closeTo(tester.getRect(find.text('专辑')).left, 1.0),
      );
      expect(
        tester.getRect(find.text('03:30').first).right,
        closeTo(tester.getRect(find.text('时长')).right, 1.0),
      );

      // Inline search filters local tracks live.
      await tester.enterText(
        find.byKey(const ValueKey('desktop-playlist-inline-search')),
        '第二首',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-local-track-music:kw:track-1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-local-track-music:kw:track-2')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

ThemeData _theme() {
  return ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
  );
}

Future<void> _useViewport(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
}

ProviderContainer _newContainer(SharedPreferences prefs, {MusicApi? musicApi}) {
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      if (musicApi != null) musicApiProvider.overrideWithValue(musicApi),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<SharedPreferences> _seedPreferences(
  LocalPlaylist playlist, {
  bool carPadMode = false,
}) async {
  SharedPreferences.setMockInitialValues({
    localPlaylistsStorageKey: [jsonEncode(playlist.toJson())],
    if (carPadMode) 'car_pad_mode_enabled': true,
  });
  return SharedPreferences.getInstance();
}

Future<ProviderContainer> _pumpLocalDetail(
  WidgetTester tester, {
  required LocalPlaylist playlist,
  bool carPadMode = false,
}) async {
  final container = _newContainer(
    await _seedPreferences(playlist, carPadMode: carPadMode),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: buildPrismTestEnvironment,
        theme: _theme(),
        home: PlaylistDetailPage(playlistId: playlist.id),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

LocalPlaylist _localPlaylist({bool online = false}) {
  return LocalPlaylist(
    id: online ? 'fav' : 'plain',
    name: online ? '收藏的歌单' : '本地歌单',
    tracks: [
      PlaylistTrack.fromMusicInfo(_music('track-1', 'First song')),
      PlaylistTrack.fromMusicInfo(_music('track-2', '第二首')),
    ],
    createdAt: DateTime.utc(2026, 8, 1),
    updatedAt: DateTime.utc(2026, 8, 1),
    originPlaylistId: online ? 'origin-1' : null,
    originSourceCode: online ? MusicSource.kw.code : null,
  );
}

MusicInfo _music(String id, String name) {
  return MusicInfo.fromJson({
    'id': id,
    'name': name,
    'singer': 'Test artist',
    'source': MusicSource.kw.code,
    'interval': '03:30',
    'meta': {
      'songId': id,
      'albumName': 'Test album',
      'qualitys': [
        {'type': Quality.k320.code, 'size': '1024'},
      ],
    },
  });
}

class _FakePlaylistApi extends MusicApi {
  _FakePlaylistApi({this.delayDetail = false, this.totalTrackCount = 1});

  final bool delayDetail;
  final int totalTrackCount;
  final Completer<PlaylistInfo> _detail = Completer<PlaylistInfo>();

  PlaylistInfo get _playlist => PlaylistInfo(
    id: '1',
    name: '在线歌单',
    source: MusicSource.kw,
    creator: '在线作者',
    description: '在线歌单简介',
    playCount: 1200,
    trackCount: totalTrackCount,
    tracks: [_music('online-1', 'Online track')],
  );

  void completeDetail() => _detail.complete(_playlist);

  @override
  Future<PlaylistInfo> parsePlaylist({
    required String input,
    MusicSource source = MusicSource.all,
    int? maxTracks,
  }) {
    return delayDetail ? _detail.future : Future.value(_playlist);
  }
}
