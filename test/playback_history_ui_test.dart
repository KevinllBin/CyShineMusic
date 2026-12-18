import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/history/playback_history_page.dart';
import 'package:cy_shine_music/features/history/playback_history_store.dart';
import 'package:cy_shine_music/features/history/widgets/history_helpers.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';

import 'helpers/prism_test_environment.dart';

List<String> _encodedSampleHistory(DateTime now) {
  final entries = [
    PlaybackHistoryEntry(
      id: 'song:wy:1',
      type: PlaybackHistoryType.song,
      itemId: 'wy:1',
      name: '晴天',
      artist: '周杰伦',
      albumName: '叶惠美',
      sourceCode: MusicSource.wy.code,
      playedAt: now.subtract(const Duration(minutes: 15)),
      qualityCode: 'flac',
      musicJson: const {
        'id': '1',
        'name': '晴天',
        'singer': '周杰伦',
        'albumName': '叶惠美',
        'source': 'wy',
      },
    ),
    PlaybackHistoryEntry(
      id: 'song:tx:2',
      type: PlaybackHistoryType.song,
      itemId: 'tx:2',
      name: '稻香',
      artist: '周杰伦',
      albumName: '魔杰座',
      sourceCode: MusicSource.tx.code,
      playedAt: now.subtract(const Duration(days: 1, hours: 2)),
      qualityCode: '320k',
      musicJson: const {
        'id': '2',
        'name': '稻香',
        'singer': '周杰伦',
        'albumName': '魔杰座',
        'source': 'tx',
      },
    ),
    PlaybackHistoryEntry(
      id: 'collection:album:wy:a1',
      type: PlaybackHistoryType.album,
      itemId: 'a1',
      name: '叶惠美',
      sourceCode: MusicSource.wy.code,
      playedAt: now.subtract(const Duration(minutes: 30)),
      route: '/discover/albums/wy/a1',
    ),
    PlaybackHistoryEntry(
      id: 'collection:artist:tx:ar1',
      type: PlaybackHistoryType.artist,
      itemId: 'ar1',
      name: '陈奕迅',
      sourceCode: MusicSource.tx.code,
      playedAt: now.subtract(const Duration(days: 3)),
      route: '/discover/artists/tx/ar1',
    ),
  ];
  return [for (final e in entries) jsonEncode(e.toJson())];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('groupHistoryByDate buckets entries into recency sections', () {
    final now = DateTime(2026, 6, 15, 14, 30);
    final entries = [
      PlaybackHistoryEntry(
        id: '1',
        type: PlaybackHistoryType.song,
        itemId: '1',
        name: 'Today Song',
        sourceCode: 'wy',
        playedAt: DateTime(2026, 6, 15, 9, 0),
      ),
      PlaybackHistoryEntry(
        id: '2',
        type: PlaybackHistoryType.song,
        itemId: '2',
        name: 'Yesterday Song',
        sourceCode: 'wy',
        playedAt: DateTime(2026, 6, 14, 21, 0),
      ),
      PlaybackHistoryEntry(
        id: '3',
        type: PlaybackHistoryType.song,
        itemId: '3',
        name: 'Recent Song',
        sourceCode: 'wy',
        playedAt: DateTime(2026, 6, 11, 10, 0),
      ),
      PlaybackHistoryEntry(
        id: '4',
        type: PlaybackHistoryType.song,
        itemId: '4',
        name: 'Earlier Song',
        sourceCode: 'wy',
        playedAt: DateTime(2026, 5, 1, 10, 0),
      ),
    ];

    final groups = groupHistoryByDate(entries, now: now);
    expect(
      groups.map((g) => g.bucket).toList(),
      equals([
        HistoryRecencyBucket.today,
        HistoryRecencyBucket.yesterday,
        HistoryRecencyBucket.last7Days,
        HistoryRecencyBucket.earlier,
      ]),
    );
    expect(formatHistoryTime(entries[0].playedAt, now: now), '09:00');
    expect(
      formatHistoryTime(entries[1].playedAt, now: now, compact: false),
      '昨天 21:00',
    );
    expect(formatHistoryTime(entries[3].playedAt, now: now), '05-01 10:00');
    expect(matchesHistoryQuery(entries[0], 'today'), isTrue);
    expect(matchesHistoryQuery(entries[0], 'missing'), isFalse);
  });

  testWidgets('Mobile PlaybackHistoryPage groups songs, filters collections, and searches', (
    tester,
  ) async {
    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({
      'playback_history_v1': _encodedSampleHistory(now),
    });
    final prefs = await SharedPreferences.getInstance();
    final audioHandler = PlayerAudioHandler();
    addTearDown(() => unawaited(audioHandler.disposeHandler()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
        child: const MaterialApp(
          builder: buildPrismTestEnvironment,
          home: PlaybackHistoryPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('播放历史'), findsOneWidget);
    expect(find.byTooltip('返回上一页'), findsNothing);
    expect(find.text('歌曲 2'), findsOneWidget);
    expect(find.text('内容 2'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('无损'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-play-all-button')), findsOneWidget);

    // Search filters songs.
    await tester.tap(find.byTooltip('搜索播放历史'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('header-search-field')),
      '叶惠美',
    );
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('稻香'), findsNothing);

    await tester.tap(find.byTooltip('取消'));
    await tester.pumpAndSettle();
    expect(find.text('稻香'), findsOneWidget);

    // Switch to collections tab and filter with Prism Chips.
    await tester.tap(find.text('内容 2'));
    await tester.pumpAndSettle();
    expect(find.text('叶惠美'), findsOneWidget);
    expect(find.text('陈奕迅'), findsOneWidget);

    await tester.tap(find.text('专辑 1'));
    await tester.pumpAndSettle();
    expect(find.text('叶惠美'), findsOneWidget);
    expect(find.text('陈奕迅'), findsNothing);

    await tester.tap(find.text('歌单'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('没有匹配的播放记录'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('陈奕迅'), findsOneWidget);

    // Clear all confirmation dialog.
    await tester.tap(find.byKey(const ValueKey('history-clear-button')));
    await tester.pumpAndSettle();
    expect(find.text('清空播放历史？'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('还没有浏览过内容'), findsOneWidget);
    // Let the Toastification auto-dismiss timer finish cleanly.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
    'Desktop PlaybackHistoryPage renders multi-column song table and collection grid',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        'playback_history_v1': _encodedSampleHistory(now),
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
          ],
          child: const MaterialApp(
            builder: buildPrismTestEnvironment,
            home: PlaybackHistoryPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('desktop-history-title')), findsOneWidget);
      expect(find.byKey(const ValueKey('history-search-field')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-history-song-table')),
        findsOneWidget,
      );
      expect(find.text('标题'), findsOneWidget);
      expect(find.text('歌手'), findsOneWidget);
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('来源'), findsOneWidget);
      expect(find.text('播放时间'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);

      await tester.tap(find.text('内容 2'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-history-collection-grid')),
        findsOneWidget,
      );
      expect(find.text('叶惠美'), findsOneWidget);
      expect(find.text('陈奕迅'), findsOneWidget);
    },
  );
}
