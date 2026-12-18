import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_page.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_bottom_player_bar.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_floating_player_capsule.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_playback_queue_popup.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'DesktopPlayerView renders full-width bottom spectrum behind floating capsule and switches to docked waveform in native mode',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _TestPlayerController(ref, _sampleState(playing: false)),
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
              returnLocation: '/songs',
              progress: const AlwaysStoppedAnimation(1),
              active: true,
              desktop: true,
              onDismissRequested: ([_]) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Floating capsule mode: full-width bottom spectrum is anchored at bottom edge.
      final capsuleWaveFinder = find.byKey(
        const ValueKey('desktop-capsule-player-waveform'),
      );
      expect(capsuleWaveFinder, findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-bottom-player-waveform')),
        findsNothing,
      );
      final waveRect = tester.getRect(capsuleWaveFinder);
      expect(waveRect.left, closeTo(0, 0.5));
      expect(waveRect.right, closeTo(1280, 0.5));
      expect(waveRect.bottom, closeTo(720, 0.5));
      expect(waveRect.height, closeTo(kDesktopBottomWaveHeight, 0.5));

      // Switching to docked native bar moves waveform to the docked bar without duplicating it.
      await container
          .read(settingsProvider.notifier)
          .setNavigationMode(AppNavigationMode.native);
      await tester.pumpAndSettle();

      expect(capsuleWaveFinder, findsNothing);
      expect(
        find.byKey(const ValueKey('desktop-bottom-player-waveform')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopPlaybackQueuePopup rows have transparent resting backgrounds and highlight only on hover',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      final queue = [
        for (var i = 0; i < 6; i++)
          DownloadHistoryEntry(
            id: 'hover-$i',
            musicId: 'hover-$i',
            name: 'Queue Track $i',
            singer: 'Artist $i',
            albumName: 'Album $i',
            sourceCode: 'tx',
            qualityCode: 'flac',
            status: DownloadHistoryStatus.completed,
            createdAt: DateTime.utc(2026, 12, 12),
          ),
      ];

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _TestPlayerController(
              ref,
              _sampleState(playing: false).copyWith(queue: queue, queueIndex: 1),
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
            home: const Scaffold(
              body: Center(child: DesktopPlaybackQueuePopup()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Color rowFill(String id) => tester
          .widget<prism.Card>(find.byKey(ValueKey('desktop-queue-row-$id')))
          .color!;

      // Resting state: both inactive and active rows have zero background fill.
      expect(rowFill('hover-0').a, 0.0);
      expect(rowFill('hover-1').a, 0.0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();

      // Hovering an inactive row reveals its subtle highlight fill.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('desktop-queue-row-hover-0'))),
      );
      await tester.pumpAndSettle();
      expect(rowFill('hover-0').a, greaterThan(0.0));
      expect(rowFill('hover-1').a, 0.0);

      // Hovering the active row clears the previous row and highlights the active row.
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('desktop-queue-row-hover-1'))),
      );
      await tester.pumpAndSettle();
      expect(rowFill('hover-0').a, 0.0);
      expect(rowFill('hover-1').a, greaterThan(0.0));

      // Moving away restores transparent backgrounds on all rows.
      await mouse.moveTo(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(rowFill('hover-0').a, 0.0);
      expect(rowFill('hover-1').a, 0.0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopFloatingPlayerCapsule keeps square album cover cleanly inside the curved left cap without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _TestPlayerController(ref, _sampleState(playing: false)),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(settingsProvider.notifier)
          .setSquareAlbumCoverEnabled(true);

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
      final coverRect = tester.getRect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
      );
      final titleRect = tester.getRect(find.text('我的秘密'));

      // Square cover is vertically centered and strictly inside the 32dp left cap.
      expect(coverRect.width, 44);
      expect(coverRect.height, 44);
      expect(coverRect.center.dy, closeTo(capsuleRect.center.dy, 0.5));
      expect(coverRect.right + 8, lessThanOrEqualTo(titleRect.left));

      const cornerRadius = 8.0;
      final capRadius = capsuleRect.height / 2;
      final capCenter = Offset(
        capsuleRect.left + capRadius,
        capsuleRect.center.dy,
      );
      final topLeftArcCenter = Offset(
        coverRect.left + cornerRadius,
        coverRect.top + cornerRadius,
      );
      final bottomLeftArcCenter = Offset(
        coverRect.left + cornerRadius,
        coverRect.bottom - cornerRadius,
      );
      final maxDist =
          math.max(
            (topLeftArcCenter - capCenter).distance,
            (bottomLeftArcCenter - capCenter).distance,
          ) +
          cornerRadius;
      // Clean margin (>= 7dp) between rounded cover corner and pill outline.
      expect(capRadius - maxDist, greaterThan(7.0));
      expect(tester.takeException(), isNull);
    },
  );
}

PlayerState _sampleState({required bool playing}) => PlayerState(
  track: const PlayerTrack(
    id: 'tx:secret:remote',
    kind: PlayerTrackKind.remote,
    title: '我的秘密',
    artist: 'G.E.M.邓紫棋',
    album: 'MySecret',
    sourceLabel: 'QQ',
    qualityLabel: 'flac',
    remoteUrl: 'https://audio.example/secret.flac',
  ),
  playing: playing,
  position: const Duration(seconds: 83),
  duration: const Duration(minutes: 4, seconds: 12),
);

class _TestPlayerController extends PlayerController {
  _TestPlayerController(super.ref, PlayerState initial) {
    state = initial;
  }
}
