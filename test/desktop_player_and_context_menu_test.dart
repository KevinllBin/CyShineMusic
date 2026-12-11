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
import 'package:cy_shine_music/core/ui/widgets/prism_environment.dart';
import 'package:cy_shine_music/theme/liquid_glass_mode.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_page.dart';
import 'package:cy_shine_music/features/player/widgets/desktop_player_controls.dart';
import 'package:cy_shine_music/features/search/widgets/search_result_tile.dart';
import 'package:cy_shine_music/features/shell/desktop_volume_provider.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_floating_player_capsule.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_playback_queue_popup.dart';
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
                itemBuilder: (_, i) =>
                    SizedBox(height: 50, child: Text('Item $i')),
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

  testWidgets(
    'right-clicking SongRow and SearchResultTile opens PrismUI context menu',
    (tester) async {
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
    },
  );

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
      expect(
        find.byKey(const ValueKey('desktop-volume-popover')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-volume')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-volume-popover')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-volume-slider')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('desktop-volume-mute-button')),
      );
      await tester.pumpAndSettle();
      expect(container.read(desktopVolumeProvider).muted, isTrue);

      // Dismiss volume popover by tapping outside.
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-volume-popover')),
        findsNothing,
      );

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
      expect(
        find.byKey(const ValueKey('desktop-player-lyrics')),
        findsOneWidget,
      );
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
      expect(
        find.byKey(const ValueKey('desktop-volume-popover')),
        findsOneWidget,
      );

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
      await tester.tapAt(capsuleRect.center, buttons: kSecondaryMouseButton);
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

      // 0. Every capsule button uses a rounded square (no circular ink wells)
      //    and places its tooltip cleanly above the capsule.
      final capsuleInkWells = tester.widgetList<InkWell>(
        find.descendant(
          of: find.byType(DesktopFloatingPlayerCapsule),
          matching: find.byType(InkWell),
        ),
      );
      expect(capsuleInkWells, isNotEmpty);
      for (final inkWell in capsuleInkWells) {
        expect(inkWell.customBorder, isA<RoundedRectangleBorder>());
      }
      final moreButtonCenter = tester.getCenter(
        find.byKey(const ValueKey('desktop-capsule-more')),
      );
      await gesture.moveTo(moreButtonCenter);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final moreTooltipText = find.text('更多操作');
      expect(moreTooltipText, findsOneWidget);
      expect(
        tester.getRect(moreTooltipText).bottom,
        lessThanOrEqualTo(capsuleRect.top - 7.5),
      );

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

      // 3b. Quality button opens an anchored PopupMenu above the capsule
      //     (instead of a side sheet), aligned with volume/more/queue.
      await gesture.moveTo(capsuleRect.center);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('desktop-capsule-quality')));
      await tester.pumpAndSettle();
      final qualityMenuFinder = find.byType(prism.PopupMenu);
      expect(qualityMenuFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('player-quality-sheet')), findsNothing);
      final qualityMenuRect = tester.getRect(qualityMenuFinder);
      expect(qualityMenuRect.bottom, lessThanOrEqualTo(capsuleRect.top - 7.5));
      expect(qualityMenuRect.bottom, closeTo(volumeRect.bottom, 0.5));
      expect(find.text('24.8 MB'), findsOneWidget);
      expect(find.text('7.5 MB'), findsOneWidget);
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

  testWidgets(
    'DesktopPlaybackQueuePopup shows remove button on active row and clears large queues via clearQueue',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final queue = List<DownloadHistoryEntry>.generate(
        550,
        (index) => DownloadHistoryEntry(
          id: 'song-$index',
          musicId: 'm-$index',
          name: 'Song $index',
          singer: 'Artist $index',
          albumName: 'Album $index',
          sourceCode: 'tx',
          qualityCode: 'flac',
          createdAt: DateTime(2026, 1, 1),
          status: DownloadHistoryStatus.completed,
        ),
      );
      const activeIndex = 31;
      late _FakePlayerController fakeController;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith((ref) {
            fakeController = _FakePlayerController(
              ref,
              _sampleState().copyWith(
                playing: false,
                queue: queue,
                queueIndex: activeIndex,
              ),
            );
            return fakeController;
          }),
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
            home: const Scaffold(
              body: Center(child: DesktopPlaybackQueuePopup()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Virtualized list does not build all 550 rows at once.
      expect(find.byType(prism.Card).evaluate().length, lessThan(40));

      // Active row is scrolled into view and shows a remove button instead of
      // a play/equalizer icon.
      final activeRow = find.byKey(
        ValueKey('desktop-queue-row-${queue[activeIndex].id}'),
      );
      expect(activeRow, findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      expect(find.byIcon(Icons.equalizer_rounded), findsNothing);
      final activeRemove = find.byKey(
        ValueKey('desktop-queue-remove-${queue[activeIndex].id}'),
      );
      expect(activeRemove, findsOneWidget);

      await tester.tap(activeRemove);
      await tester.pump();
      expect(fakeController.removedEntries, [queue[activeIndex]]);

      // Clicking clear invokes clearQueue once instead of per-entry removals.
      await tester.tap(find.byKey(const ValueKey('desktop-queue-clear')));
      await tester.pump();
      expect(fakeController.clearQueueCalls, 1);
      expect(fakeController.removedEntries, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopPlayerView centers the CD disc and aligns the first lyric line with it',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final preferences = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));
      final lyrics = KaraokeLyrics([
        for (var index = 0; index < 10; index++)
          KaraokeLyricLine(
            startMs: index * 4000,
            endMs: (index + 1) * 4000,
            text: 'Line ${index + 1} desktop lyrics alignment check',
            translation: '第 ${index + 1} 句桌面歌词对齐测试',
          ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(
                ref,
                _sampleState().copyWith(
                  position: Duration.zero,
                  lyrics: lyrics,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: PlayerPage(
              returnLocation: '/discover',
              progress: const AlwaysStoppedAnimation(1),
              active: true,
              desktop: true,
              onDismissRequested: ([_]) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final discRect = tester.getRect(
        find.byKey(const ValueKey('desktop-player-disc')),
      );
      final lyricsRect = tester.getRect(
        find.byKey(const ValueKey('desktop-player-lyrics')),
      );
      final firstLineRect = tester.getRect(
        find.byKey(const ValueKey('lyric-focus-scale-0')),
      );

      // Left half centers the CD disc at ~25% window width; right half starts
      // cleanly at the 50% midline.
      expect(discRect.center.dx, closeTo(1280 * 0.25, 2));
      expect(lyricsRect.left, closeTo(1280 * 0.5, 2));

      // The first lyric line starts centered vertically with the CD disc rather
      // than pinned near the top of the viewport.
      expect(firstLineRect.center.dy, closeTo(discRect.center.dy, 18));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopCapsuleArcScrubber shows click cursor and seeks along left and right curved edges',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final preferences = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));
      late _FakePlayerController fakeController;
      var dismissed = 0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
            playerControllerProvider.overrideWith(
              (ref) => fakeController = _FakePlayerController(
                ref,
                _sampleState().copyWith(
                  position: const Duration(seconds: 60),
                  duration: const Duration(seconds: 200),
                ),
              ),
            ),
          ],
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: DesktopFloatingPlayerCapsule(
                    inFullPlayer: true,
                    onOpenPlayer: () {},
                    onDismissPlayer: () => dismissed++,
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

      // Hover the left curved arc near 9:30 (below y=14 where the old flat
      // top strip stopped) -> shows seek tooltip and click cursor.
      final leftArcPoint = Offset(capsuleRect.left + 2, capsuleRect.top + 26);
      await gesture.moveTo(leftArcPoint);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-capsule-seek-tooltip')),
        findsOneWidget,
      );
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );

      // Clicking the left arc seeks near the start without dismissing the player.
      await tester.tapAt(leftArcPoint);
      await tester.pump();
      expect(fakeController.seekTargets, isNotEmpty);
      expect(fakeController.seekTargets.last.inSeconds, lessThan(15));
      expect(dismissed, 0);

      // Hover slightly outside the right curved rim -> still shows click cursor
      // and seeks near the end on tap.
      final rightArcPoint = Offset(capsuleRect.right + 3, capsuleRect.top + 24);
      await gesture.moveTo(rightArcPoint);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-capsule-seek-tooltip')),
        findsOneWidget,
      );
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );

      await tester.tapAt(rightArcPoint);
      await tester.pump();
      expect(fakeController.seekTargets.last.inSeconds, greaterThan(185));
      expect(dismissed, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'queue popup, volume popover, and Windows menus share liquid glass, compact corners, and edge-hugging scrollbars',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final preferences = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));
      final queue = [
        for (var i = 0; i < 30; i++)
          DownloadHistoryEntry(
            id: 'q-$i',
            musicId: 'q-$i',
            name: 'Queue Song $i',
            singer: 'Artist $i',
            albumName: 'Album $i',
            sourceCode: 'tx',
            qualityCode: 'flac',
            status: DownloadHistoryStatus.completed,
            createdAt: DateTime.utc(2026, 12, 11),
          ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(
                ref,
                _sampleState().copyWith(queue: queue, queueIndex: 0),
              ),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => Localizations.override(
              context: context,
              delegates: const [PrismChineseStrings.delegate],
              child: PrismEnvironment(
                mode: LiquidGlassMode.standard,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
            home: Scaffold(
              body: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  const SizedBox(
                    height: 360,
                    child: DesktopPlaybackQueuePopup(maxHeight: 340),
                  ),
                  const SizedBox(height: 12),
                  DesktopFloatingPlayerCapsule(
                    inFullPlayer: true,
                    onOpenPlayer: () {},
                    onDismissPlayer: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Queue popup uses PopupGlassCard with liquid glass and Windows 16dp corners.
      final queuePopupRect = tester.getRect(
        find.byKey(const ValueKey('desktop-queue-popup')),
      );
      final queueGlassCard = tester.widget<prism.PopupMenuCard>(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-queue-popup')),
          matching: find.byType(prism.PopupMenuCard),
        ),
      );
      expect(queueGlassCard.glass, isNotNull);
      expect(queueGlassCard.cardRadius, 16);

      // Queue scrollbar hugs the outer right edge of the popup (not inset 16px).
      final queueScrollbarRect = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-queue-popup')),
          matching: find.byType(AppScrollbar),
        ),
      );
      expect(queueScrollbarRect.right, closeTo(queuePopupRect.right, 0.5));

      // Volume popover also uses PopupGlassCard with liquid glass and 16dp corners.
      final capsuleRect = tester.getRect(
        find.byKey(const ValueKey('desktop-floating-player-capsule')),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: capsuleRect.center);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('desktop-capsule-volume')));
      await tester.pumpAndSettle();

      final volumeGlassCard = tester.widget<prism.PopupMenuCard>(
        find.descendant(
          of: find.byKey(const ValueKey('desktop-volume-popover')),
          matching: find.byType(prism.PopupMenuCard),
        ),
      );
      expect(volumeGlassCard.glass, isNotNull);
      expect(volumeGlassCard.cardRadius, 16);

      // Dismiss volume popover, then right-click to inspect PrismUI PopupMenu.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tapAt(capsuleRect.center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      final menuCardFinder = find.descendant(
        of: find.byType(prism.PopupMenu),
        matching: find.byType(prism.PopupMenuCard),
      );
      final menuCardRect = tester.getRect(menuCardFinder);
      final menuScrollRect = tester.getRect(
        find.descendant(
          of: menuCardFinder,
          matching: find.byType(SingleChildScrollView),
        ),
      );
      // Scroll view spans full card width so its scrollbar hugs the card edge.
      expect(menuScrollRect.right, closeTo(menuCardRect.right, 0.5));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'DesktopVolumeNotifier persists volume and mute state across restarts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));
      late _FakePlayerController firstController;
      final firstContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) =>
                firstController = _FakePlayerController(ref, _sampleState()),
          ),
        ],
      );
      addTearDown(firstContainer.dispose);

      firstContainer.read(desktopVolumeProvider.notifier)
        ..setVolume(0.35)
        // Writes are debounced; flush like slider onChangeEnd / dispose does.
        ..commitPersistence();
      expect(
        firstContainer.read(desktopVolumeProvider).volume,
        closeTo(0.35, 1e-6),
      );
      expect(firstController.volumeTargets.last, closeTo(0.35, 1e-6));

      // Fresh container simulating next launch restores 35% and syncs player.
      late _FakePlayerController restoredController;
      final restoredContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) =>
                restoredController = _FakePlayerController(ref, _sampleState()),
          ),
        ],
      );
      addTearDown(restoredContainer.dispose);

      final restored = restoredContainer.read(desktopVolumeProvider);
      expect(restored.volume, closeTo(0.35, 1e-6));
      expect(restored.muted, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(restoredController.volumeTargets.last, closeTo(0.35, 1e-6));

      // Muting persists muted=true and lastNonZeroVolume=0.35 across restarts.
      restoredContainer.read(desktopVolumeProvider.notifier)
        ..toggleMute()
        ..commitPersistence();
      expect(restoredContainer.read(desktopVolumeProvider).muted, isTrue);

      final mutedRestart = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _FakePlayerController(ref, _sampleState()),
          ),
        ],
      );
      addTearDown(mutedRestart.dispose);
      final afterRestart = mutedRestart.read(desktopVolumeProvider);
      expect(afterRestart.muted, isTrue);
      expect(afterRestart.effectiveVolume, 0.0);
      expect(afterRestart.lastNonZeroVolume, closeTo(0.35, 1e-6));

      mutedRestart.read(desktopVolumeProvider.notifier).toggleMute();
      expect(mutedRestart.read(desktopVolumeProvider).muted, isFalse);
      expect(
        mutedRestart.read(desktopVolumeProvider).effectiveVolume,
        closeTo(0.35, 1e-6),
      );
    },
  );

  testWidgets(
    'Clicking desktop CD disc toggles lyrics with staged animation and hover applies 3D tilt + specular glare',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final preferences = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _FakePlayerController(
              ref,
              _sampleState().copyWith(position: Duration.zero),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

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
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final discFinder = find.byKey(const ValueKey('desktop-player-disc'));
      final tiltFinder = find.byKey(const ValueKey('desktop-player-disc-tilt'));
      final glareFinder = find.byKey(
        const ValueKey('desktop-player-disc-glare'),
      );
      final lyricsOpacityFinder = find.byKey(
        const ValueKey('desktop-player-lyrics-opacity'),
      );

      expect(glareFinder, findsOneWidget);
      final discMouse = tester.widget<MouseRegion>(
        find.byKey(const ValueKey('desktop-player-disc-interactive')),
      );
      expect(discMouse.cursor, SystemMouseCursors.click);

      final initialDiscRect = tester.getRect(discFinder);
      expect(initialDiscRect.center.dx, closeTo(1280 * 0.25, 2));
      expect(tester.widget<Opacity>(lyricsOpacityFinder).opacity, 1.0);

      // 1. Hover over the top-left of the CD disc: applies 3D perspective tilt
      //    and subtle counter-parallax shift away from the cursor.
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();

      final topLeftTarget = Offset(
        initialDiscRect.left + initialDiscRect.width * 0.2,
        initialDiscRect.top + initialDiscRect.height * 0.2,
      );
      await gesture.moveTo(topLeftTarget);
      await tester.pumpAndSettle();

      final tiltedMatrix = tester.widget<Transform>(tiltFinder).transform;
      expect(tiltedMatrix.entry(3, 2), greaterThan(0));
      // Counter-parallax pushes slightly right (+x) and down (+y) when cursor
      // is on the top-left edge.
      expect(tiltedMatrix.entry(0, 3), greaterThan(1.0));
      expect(tiltedMatrix.entry(1, 3), greaterThan(1.0));

      // Moving pointer away smoothly resets the tilt back to identity.
      await gesture.moveTo(const Offset(10, 10));
      await tester.pumpAndSettle();
      final neutralMatrix = tester.widget<Transform>(tiltFinder).transform;
      expect(neutralMatrix.entry(0, 3), closeTo(0.0, 0.01));
      expect(neutralMatrix.entry(1, 3), closeTo(0.0, 0.01));

      // 2. Click the CD disc to hide lyrics: lyrics fade out early while the
      //    disc glides smoothly to the 50% horizontal center.
      await tester.tap(discFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 230));
      expect(
        tester.widget<Opacity>(lyricsOpacityFinder).opacity,
        closeTo(0.0, 0.02),
      );
      await tester.pumpAndSettle();

      expect(container.read(desktopPlayerHideLyricsProvider), isTrue);
      final centeredDiscRect = tester.getRect(discFinder);
      expect(centeredDiscRect.center.dx, closeTo(1280 * 0.5, 2));
      expect(centeredDiscRect.width, closeTo(initialDiscRect.width, 0.5));
      expect(tester.widget<Opacity>(lyricsOpacityFinder).opacity, 0.0);

      // Right-clicking the centered disc still opens the context menu without
      // toggling lyrics back on.
      await tester.tapAt(
        centeredDiscRect.center,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      expect(container.read(desktopPlayerHideLyricsProvider), isTrue);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // 3. Click the centered CD disc again: disc slides back to 25% first
      //    while lyrics stay hidden early, then fade back in cleanly.
      await tester.tap(discFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(
        tester.widget<Opacity>(lyricsOpacityFinder).opacity,
        closeTo(0.0, 0.01),
      );
      await tester.pumpAndSettle();

      expect(container.read(desktopPlayerHideLyricsProvider), isFalse);
      final restoredDiscRect = tester.getRect(discFinder);
      expect(restoredDiscRect.center.dx, closeTo(1280 * 0.25, 2));
      expect(tester.widget<Opacity>(lyricsOpacityFinder).opacity, 1.0);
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
    KaraokeLyricLine(
      startMs: 5000,
      endMs: 12000,
      text: 'I am tired of being what you want me to be',
    ),
  ]),
);

class _FakePlayerController extends PlayerController {
  _FakePlayerController(super.ref, PlayerState initial, {MusicInfo? music})
    : _music = music ?? _sampleMusic() {
    state = initial;
  }

  final MusicInfo? _music;
  final List<DownloadHistoryEntry> removedEntries = [];
  final List<Duration> seekTargets = [];
  final List<double> volumeTargets = [];
  int clearQueueCalls = 0;

  @override
  MusicInfo? get currentMusic => _music;

  @override
  Future<void> seek(Duration position) async {
    seekTargets.add(position);
    state = state.copyWith(position: position);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeTargets.add(volume);
  }

  @override
  Future<void> removeQueueEntry(DownloadHistoryEntry entry) async {
    removedEntries.add(entry);
  }

  @override
  Future<void> clearQueue() async {
    clearQueueCalls++;
  }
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
