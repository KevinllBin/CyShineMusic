import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/shell/shell_route_utils.dart';
import 'package:cy_shine_music/features/shell/widgets/shell_header.dart';
import 'package:cy_shine_music/features/shell/widgets/toolbar_metrics.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  testWidgets('section headers show back arrows for navigable child routes', (
    tester,
  ) async {
    for (final entry in <String, String>{
      '/settings/sources': '音源管理',
      '/settings/equalizer': '均衡器',
      '/playlists': '歌单管理',
      '/downloads': '下载',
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
