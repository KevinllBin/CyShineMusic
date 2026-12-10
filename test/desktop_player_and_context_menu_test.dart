import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_scrollbar.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_page.dart';
import 'package:cy_shine_music/features/search/widgets/search_result_tile.dart';
import 'package:cy_shine_music/features/shell/desktop_volume_provider.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_floating_player_capsule.dart';
import 'package:cy_shine_music/features/songs/widgets/song_row.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'AppScrollbar hugs the right viewport edge without duplicating the desktop scrollbar',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppScrollbar(
              controller: controller,
              child: ListView.builder(
                controller: controller,
                itemCount: 30,
                itemBuilder: (_, i) => SizedBox(height: 50, child: Text('Item $i')),
              ),
            ),
          ),
        ),
      );

      final theme = tester.widget<ScrollbarTheme>(find.byType(ScrollbarTheme));
      expect(theme.data.crossAxisMargin, lessThanOrEqualTo(2));
      expect(find.byType(Scrollbar), findsOneWidget);
      expect(
        find.byWidgetPredicate((widget) => widget is RawScrollbar),
        findsOneWidget,
      );
    },
  );

  testWidgets('right-clicking SongRow and SearchResultTile opens PrismUI context menu', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    var songPlayed = 0;
    var songAddNext = 0;
    var onlineAdded = 0;

    final entry = DownloadHistoryEntry(
      id: 'song-1',
      musicId: 'song-1',
      name: 'Numb',
      singer: 'Linkin Park',
      albumName: 'Meteora',
      sourceCode: 'tx',
      qualityCode: 'flac',
      status: DownloadHistoryStatus.completed,
      createdAt: DateTime.utc(2026, 12, 9),
    );
    final music = MusicInfo.fromJson({
      'id': 'tx_1',
      'name': 'In The End',
      'singer': 'Linkin Park',
      'source': 'tx',
      'meta': {
        'songId': 1,
        'albumName': 'Hybrid Theory',
        'qualitys': [
          {'type': 'flac', 'size': '28.0 MB'},
        ],
      },
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          home: Scaffold(
            body: Column(
              children: [
                SongRow(
                  entry: entry,
                  artworkVersion: null,
                  playing: false,
                  batchMode: false,
                  selected: false,
                  onToggleSelected: () {},
                  onAddNext: () => songAddNext++,
                  onAddToPlaylist: () {},
                  onPlay: () => songPlayed++,
                  onDelete: () {},
                ),
                SearchResultTile(
                  music: music,
                  onDownload: () {},
                  onPlay: () {},
                  onAddToPlaylist: () => onlineAdded++,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Right-click SongRow -> PrismUI PopupMenu opens with '立即播放' & '下一首播放'.
    await tester.tapAt(
      tester.getCenter(find.text('Numb')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.byType(prism.PopupMenu), findsOneWidget);
    expect(find.text('立即播放'), findsOneWidget);
    expect(find.text('下一首播放'), findsOneWidget);
    await tester.tap(find.text('下一首播放'));
    await tester.pumpAndSettle();
    expect(songAddNext, 1);
    expect(songPlayed, 0);

    // Right-click SearchResultTile -> PrismUI PopupMenu opens with '添加到歌单'.
    await tester.tapAt(
      tester.getCenter(find.text('In The End')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.byType(prism.PopupMenu), findsOneWidget);
    expect(find.text('添加到歌单'), findsOneWidget);
    await tester.tap(find.text('添加到歌单'));
    await tester.pumpAndSettle();
    expect(onlineAdded, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'DesktopFloatingPlayerCapsule is larger, uses click-to-open volume popover, and opens context menu on right-click',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _FakePlayerController(ref, _sampleState()),
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      var queueToggled = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: DesktopFloatingPlayerCapsule(
                    onOpenPlayer: () {},
                    onDismissPlayer: () {},
                    onToggleQueue: () => queueToggled++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final capsuleSize = tester.getSize(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
      );
      expect(capsuleSize.width, greaterThanOrEqualTo(640));
      expect(capsuleSize.height, 64);

      // Concentric vinyl disc is centered inside the left semicircle of the pill.
      final capsuleRect = tester.getRect(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
      );
      final discRect = tester.getRect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
      );
      expect(discRect.width, 48);
      expect(discRect.height, 48);
      expect(
        discRect.center.dx - capsuleRect.left,
        closeTo(capsuleRect.height / 2, 0.5),
      );
      expect(discRect.center.dy, closeTo(capsuleRect.center.dy, 0.5));

      // Hover over the capsule to reveal controls and click volume popover.
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();

      // Volume popover opens on click (not inline hover).
      expect(find.byKey(const ValueKey('desktop-volume-popover')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-volume')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-volume-popover')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-volume-slider')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('desktop-volume-mute-button')));
      await tester.pumpAndSettle();
      expect(container.read(desktopVolumeProvider).muted, isTrue);

      // Dismiss volume popover by tapping outside.
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-volume-popover')), findsNothing);

      // Right-clicking capsule opens streamlined PrismUI context menu.
      await tester.tapAt(
        tester.getCenter(find.text('Numb')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      expect(find.text('切换音质'), findsOneWidget);
      expect(find.text('添加到歌单'), findsOneWidget);
      expect(find.text('下载歌曲'), findsOneWidget);
      expect(find.text('定时关闭'), findsOneWidget);
      expect(find.text('歌曲选项与外观'), findsOneWidget);
      expect(find.text('继续播放'), findsNothing);
      expect(find.text('上一首'), findsNothing);
      expect(find.text('下一首'), findsNothing);
      expect(find.text('播放模式'), findsNothing);
      expect(find.text('播放队列'), findsNothing);
      expect(find.text('展开全屏播放页'), findsNothing);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(queueToggled, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Desktop PlayerPage renders vinyl + lyrics without scrollbar + unified capsule with hover seek tooltip',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _FakePlayerController(ref, _sampleState()),
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      var queueToggled = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: PlayerPage(
              returnLocation: '/discover',
              progress: const AlwaysStoppedAnimation(1),
              active: true,
              desktop: true,
              onDismissRequested: ([_]) {},
              onToggleQueue: () => queueToggled++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('desktop-player-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-player-lyrics')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
        findsNothing,
      );
      expect(find.text('Numb'), findsOneWidget);

      // Lyrics scroll configuration disables scrollbars on desktop.
      final lyricsScrollConfig = tester.widget<ScrollConfiguration>(
        find
            .descendant(
              of: find.byKey(const ValueKey('desktop-player-lyrics')),
              matching: find.byType(ScrollConfiguration),
            )
            .first,
      );
      expect(
        lyricsScrollConfig.behavior.buildScrollbar(
          tester.element(find.byKey(const ValueKey('desktop-player-lyrics'))),
          const SizedBox.shrink(),
          const ScrollableDetails.vertical(),
        ),
        isA<SizedBox>(),
      );

      // Hover over the bottom capsule to reveal controls.
      final capsuleFinder = find.byKey(
        const ValueKey('desktop-floating-player-capsule'),
      );
      final capsuleRect = tester.getRect(capsuleFinder);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();

      // Click volume button inside the unified capsule -> opens volume popover.
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-volume')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('desktop-volume-popover')), findsOneWidget);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // Hover along top border of the capsule -> shows floating seek time tooltip.
      await gesture.moveTo(Offset(capsuleRect.left + 120, capsuleRect.top));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-capsule-seek-tooltip')),
        findsOneWidget,
      );

      // Click queue button inside the capsule.
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-queue')));
      await tester.pumpAndSettle();
      expect(queueToggled, 1);

      // Right-click the player capsule -> opens streamlined PrismUI context menu.
      await tester.tapAt(
        capsuleRect.center,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      expect(find.text('切换音质'), findsOneWidget);
      expect(find.text('添加到歌单'), findsOneWidget);
      expect(find.text('下载歌曲'), findsOneWidget);
      expect(find.text('定时关闭'), findsOneWidget);
      expect(find.text('歌曲选项与外观'), findsOneWidget);
      expect(find.text('收起播放页'), findsNothing);
      expect(find.text('隐藏歌词翻译'), findsNothing);
      expect(find.text('播放队列'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopFloatingPlayerCapsule positions volume, queue, and compact more menu consistently above the capsule',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final queue = [
        for (var i = 0; i < 40; i++)
          DownloadHistoryEntry(
            id: 'queue-$i',
            musicId: 'queue-$i',
            name: 'Track $i',
            singer: 'Artist $i',
            albumName: 'Album $i',
            sourceCode: 'tx',
            qualityCode: 'flac',
            status: DownloadHistoryStatus.completed,
            createdAt: DateTime.utc(2026, 12, 9),
          ),
      ];
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _FakePlayerController(
              ref,
              _sampleState().copyWith(queue: queue, queueIndex: 1),
            ),
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: DesktopFloatingPlayerCapsule(
                    onOpenPlayer: () {},
                    onDismissPlayer: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final capsuleRect = tester.getRect(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
      );
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();

      // 1. Volume popover sits cleanly above the capsule.
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-volume')));
      await tester.pumpAndSettle();
      final volumeRect = tester.getRect(
        find.byKey(const ValueKey('desktop-volume-popover')),
      );
      expect(volumeRect.bottom, lessThanOrEqualTo(capsuleRect.top - 7.5));
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // 2. Playback queue popup sits above the capsule aligned with volume.
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-queue')));
      await tester.pumpAndSettle();
      final queueRect = tester.getRect(
        find.byKey(const ValueKey('desktop-queue-popup')),
      );
      expect(queueRect.bottom, lessThanOrEqualTo(capsuleRect.top - 7.5));
      expect(queueRect.bottom, closeTo(volumeRect.bottom, 0.5));
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // 3. More (`...`) menu sits above the capsule aligned with volume and
      //    only exposes sleep timer + song options & appearance.
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-more')));
      await tester.pumpAndSettle();
      final moreMenuFinder = find.byType(prism.PopupMenu);
      expect(moreMenuFinder, findsOneWidget);
      final moreMenuRect = tester.getRect(moreMenuFinder);
      expect(moreMenuRect.bottom, lessThanOrEqualTo(capsuleRect.top - 7.5));
      expect(moreMenuRect.bottom, closeTo(volumeRect.bottom, 0.5));
      expect(find.text('定时关闭'), findsOneWidget);
      expect(find.text('歌曲选项与外观'), findsOneWidget);
      expect(find.text('继续播放'), findsNothing);
      expect(find.text('暂停播放'), findsNothing);
      expect(find.text('上一首'), findsNothing);
      expect(find.text('下一首'), findsNothing);
      expect(find.text('播放模式'), findsNothing);
      expect(find.text('播放队列'), findsNothing);
      expect(find.text('切换音质'), findsNothing);
      expect(find.text('添加到歌单'), findsNothing);
      expect(find.text('下载歌曲'), findsNothing);
      expect(find.text('展开全屏播放页'), findsNothing);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // 4. On a shorter desktop window, the tall queue popup shrinks to fit
      //    above the capsule instead of falling back on top of it.
      tester.view.physicalSize = const Size(1000, 560);
      await tester.pumpAndSettle();
      final shortCapsuleRect = tester.getRect(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
      );
      await gesture.moveTo(shortCapsuleRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-queue')));
      await tester.pumpAndSettle();
      final shortQueueRect = tester.getRect(
        find.byKey(const ValueKey('desktop-queue-popup')),
      );
      expect(shortQueueRect.top, greaterThanOrEqualTo(15.5));
      expect(
        shortQueueRect.bottom,
        lessThanOrEqualTo(shortCapsuleRect.top - 7.5),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

PlayerState _sampleState() => const PlayerState(
  track: PlayerTrack(
    id: 'tx:numb:remote',
    kind: PlayerTrackKind.remote,
    title: 'Numb',
    artist: 'Linkin Park',
    album: 'Meteora',
    sourceLabel: 'QQ',
    qualityLabel: 'flac',
    availableQualityOptions: [
      QualityOption(type: Quality.flac, size: '24.8 MB'),
      QualityOption(type: Quality.k320, size: '7.5 MB'),
    ],
    remoteUrl: 'https://audio.example/numb.flac',
  ),
  playing: false,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3, seconds: 7),
  lyrics: KaraokeLyrics([
    KaraokeLyricLine(startMs: 0, endMs: 5000, text: 'Numb - Linkin Park'),
    KaraokeLyricLine(startMs: 5000, endMs: 12000, text: 'I am tired of being what you want me to be'),
  ]),
);

class _FakePlayerController extends PlayerController {
  _FakePlayerController(super.ref, PlayerState initial, {MusicInfo? music})
    : _music = music ?? _sampleMusic() {
    state = initial;
  }

  final MusicInfo? _music;

  @override
  MusicInfo? get currentMusic => _music;
}

MusicInfo _sampleMusic() => MusicInfo.fromJson({
  'id': 'tx_numb',
  'name': 'Numb',
  'singer': 'Linkin Park',
  'source': 'tx',
  'meta': {
    'songId': 1,
    'albumName': 'Meteora',
    'qualitys': [
      {'type': 'flac', 'size': '24.8 MB'},
      {'type': '320k', 'size': '7.5 MB'},
    ],
  },
});
