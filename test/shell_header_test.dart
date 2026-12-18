import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/shell/shell_route_utils.dart';
import 'package:cy_shine_music/features/shell/widgets/library_view_menu.dart';
import 'package:cy_shine_music/features/shell/widgets/shell_header.dart';
import 'package:cy_shine_music/features/shell/widgets/toolbar_metrics.dart';
import 'package:cy_shine_music/features/songs/songs_toolbar_state.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  testWidgets('section headers show back arrows for navigable child routes', (
    tester,
  ) async {
    for (final entry in <String, String>{
      '/settings/sources': '音源管理',
      '/settings/equalizer': '均衡器',
      '/playlists': '歌单管理',
      '/downloads': '下载管理',
      '/songs/search': '搜索本地歌曲',
      '/discover/leaderboards/kw': '排行榜',
    }.entries) {
      await _pumpHeader(tester, entry.key);
      final backArrow = entry.key == '/discover/leaderboards/kw'
          ? findsNothing
          : findsOneWidget;
      expect(find.text(entry.value), findsOneWidget);
      expect(find.byTooltip('返回上一页'), backArrow);
      expect(find.byTooltip('返回上一页'), backArrow);
      expect(find.byTooltip('返回歌曲列表'), findsNothing);
    }
  });

  test('playlist detail routes own their immersive chrome', () {
    expect(isImmersivePlaylistDetailLocation('/playlists/example'), isTrue);
    expect(
      isImmersivePlaylistDetailLocation('/discover/playlists/kw/example'),
      isTrue,
    );
    expect(isImmersivePlaylistDetailLocation('/playlists/import'), isFalse);
    expect(isImmersivePlaylistDetailLocation('/songs'), isFalse);
  });

  testWidgets('playlist import retains its parent-navigation arrow', (
    tester,
  ) async {
    await _pumpHeader(tester, '/playlists/import');

    expect(find.text('导入歌单'), findsOneWidget);
    expect(find.byTooltip('返回上一页'), findsOneWidget);
    expect(find.byTooltip('返回上一页'), findsOneWidget);
  });

  test('toolbar highlights logical parent sections for child routes', () {
    expect(toolbarIndexFor('/settings/sources'), 3);
    expect(toolbarIndexFor('/songs/search'), 1);
    expect(toolbarIndexFor('/playlists/example'), 1);
  });

  test('standalone /search is a valid player return location', () {
    expect(isPlayerReturnLocation('/search'), isTrue);
  });

  testWidgets(
    'Windows SongsHeader shows static title, search, and standalone shuffle without playlist dropdown, manager, or overflow menu',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      var shuffled = 0;
      final searchController = TextEditingController();
      final searchFocusNode = FocusNode();
      addTearDown(() {
        searchController.dispose();
        searchFocusNode.dispose();
      });

      await _pumpHeader(
        tester,
        '/songs',
        overrides: [
          songsToolbarStateProvider.overrideWith(
            (ref) => SongsToolbarState(
              owner: Object(),
              songCount: 12,
              searchController: searchController,
              searchFocusNode: searchFocusNode,
              onSearch: () {},
              onCloseSearch: () {},
              onSearchChanged: (_) {},
              onOpenPlaylists: () {},
              onShuffle: () => shuffled++,
            ),
          ),
        ],
      );

      expect(find.text('歌曲'), findsOneWidget);
      expect(find.byType(LibraryViewMenu), findsNothing);
      expect(find.byTooltip('歌单管理'), findsNothing);
      expect(find.byKey(const ValueKey('songs-overflow-menu')), findsNothing);
      expect(find.byTooltip('搜索本地歌曲'), findsOneWidget);
      expect(find.byKey(const ValueKey('songs-header-shuffle')), findsOneWidget);
      expect(find.byTooltip('随机播放'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('songs-header-shuffle')));
      await tester.pump();
      expect(shuffled, 1);
    },
  );

  testWidgets(
    'Mobile SongsHeader retains library picker, playlist management, and overflow menu',
    (tester) async {
      final searchController = TextEditingController();
      final searchFocusNode = FocusNode();
      addTearDown(() {
        searchController.dispose();
        searchFocusNode.dispose();
      });

      await _pumpHeader(
        tester,
        '/songs',
        overrides: [
          songsToolbarStateProvider.overrideWith(
            (ref) => SongsToolbarState(
              owner: Object(),
              songCount: 12,
              searchController: searchController,
              searchFocusNode: searchFocusNode,
              onSearch: () {},
              onCloseSearch: () {},
              onSearchChanged: (_) {},
              onOpenPlaylists: () {},
              onShuffle: () {},
            ),
          ),
        ],
      );

      expect(find.byType(LibraryViewMenu), findsOneWidget);
      expect(find.byTooltip('歌单管理'), findsOneWidget);
      expect(find.byKey(const ValueKey('songs-overflow-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('songs-header-shuffle')), findsNothing);
    },
  );
}

Future<void> _pumpHeader(
  WidgetTester tester,
  String location, {
  List<Override> overrides = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        ...overrides,
      ],
      child: MaterialApp(
        builder: buildPrismTestEnvironment,
        home: Scaffold(
          body: ShellHeader(
            location: location,
            playlistBackLocation: '/playlists',
          ),
        ),
      ),
    ),
  );
}
