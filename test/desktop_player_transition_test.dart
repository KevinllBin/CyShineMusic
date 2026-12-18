import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/services/desktop_window_service.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/widgets/lyrics_panel.dart';
import 'package:cy_shine_music/features/shell/desktop_app_shell.dart';
import 'package:cy_shine_music/features/shell/player_pull_scope.dart';
import 'package:cy_shine_music/features/shell/player_transition.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_player_transition_layer.dart';
import 'package:cy_shine_music/features/shell/widgets/player_surface_clipper.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'DesktopPlayerMotion tightens surface corners quickly and keeps disc growth in lockstep with the card',
    () {
      const capsule = Rect.fromLTWH(240, 712, 800, 64);
      const viewport = Size(1280, 800);
      expect(DesktopPlayerMotion.surface(capsule, viewport, 0).tlRadiusX, 32);
      final midSurface = DesktopPlayerMotion.surface(capsule, viewport, 0.5);
      expect(midSurface.tlRadiusX, lessThan(12));
      expect(midSurface.tlRadiusX, greaterThan(4));
      expect(DesktopPlayerMotion.surface(capsule, viewport, 1).tlRadiusX, 0);

      const smallDisc = Rect.fromLTWH(248, 720, 48, 48);
      const largeDisc = Rect.fromLTWH(154, 206, 332, 332);
      expect(DesktopPlayerMotion.cover(smallDisc, largeDisc, 0), smallDisc);
      expect(DesktopPlayerMotion.cover(smallDisc, largeDisc, 1), largeDisc);
      final midDisc = DesktopPlayerMotion.cover(smallDisc, largeDisc, 0.5);
      // Stays substantially scaled and lifted alongside the card (exact linear
      // midpoint is y=558) rather than lagging behind at p^2 (y=651, w=119).
      expect(midDisc.width, greaterThan(165));
      expect(midDisc.center.dy, lessThan(580));
    },
  );

  testWidgets(
    'DesktopAppShell expands player from capsule with shared disc flight, depth scale, pinned title bar, and clean reverse on Esc',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final router = _buildTestRouter();
      addTearDown(router.dispose);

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

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            builder: buildPrismTestEnvironment,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // At rest in shell: capsule + concentric disc visible, shared flying disc
      // is offstage, and main page content has full unscaled bounds.
      final capsuleFinder = find.byKey(
        const ValueKey('desktop-floating-player-capsule'),
      );
      final capsuleRect = tester.getRect(capsuleFinder);
      final initialContentRect = tester.getRect(
        find.byKey(const ValueKey('test-home-content')),
      );
      expect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsNothing,
      );

      await tester.tapAt(capsuleRect.center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('定时关闭'), findsOneWidget);
      // Startup prewarms the player layer offstage, so right-clicking keeps it
      // hidden rather than revealing it.
      expect(find.byKey(const ValueKey('desktop-player-view')), findsNothing);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // Tap the capsule to expand the player.
      await tester.tapAt(capsuleRect.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 70));

      // Mid-open: player surface clips to an intermediate rounded rect between
      // capsule and full viewport, shared flying disc is visible on screen,
      // main content recedes slightly for depth, and player title bar stays
      // pinned at top=0 (no vertical slide ghosting).
      final openClip = tester.widget<ClipPath>(
        find.byKey(const ValueKey('desktop-player-surface-clip')),
      );
      expect(openClip.clipBehavior, Clip.antiAlias);
      final openSurface = (openClip.clipper! as PlayerSurfaceClipper).surface;
      expect(openSurface.top, lessThan(capsuleRect.top));
      expect(openSurface.top, greaterThan(0));
      expect(openSurface.tlRadiusX, greaterThan(0));
      expect(openSurface.tlRadiusX, lessThan(capsuleRect.height / 2));

      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsOneWidget,
      );

      final midContentRect = tester.getRect(
        find.byKey(const ValueKey('test-home-content')),
      );
      expect(midContentRect.width, lessThan(initialContentRect.width));

      final collapseBtnRect = tester.getRect(
        find.byKey(const ValueKey('desktop-player-collapse-button')),
      );
      expect(collapseBtnRect.top, lessThan(12));
      expect(collapseBtnRect.left, closeTo(0, 0.5));
      expect(collapseBtnRect.height, closeTo(36, 0.5));
      expect(collapseBtnRect.width, closeTo(46, 0.5));

      // Lyrics stay completely hidden while the card & vinyl disc are still
      // expanding, and keep the exact same State instance across the whole
      // entrance so reaching t == 1 never remounts/flashes the lyrics list.
      final lyricsFinder = find.byKey(const ValueKey('desktop-player-lyrics'));
      final lyricsOpacityMid = tester.widget<Opacity>(
        find
            .ancestor(of: lyricsFinder, matching: find.byType(Opacity))
            .first,
      );
      expect(lyricsOpacityMid.opacity, 0.0);
      final lyricsStateBeforeSettle = tester.state(find.byType(LyricsPanel));

      // Settle fully open (both spring and second-stage lyrics glide).
      await tester.pumpAndSettle();
      final settledOpenClip = tester.widget<ClipPath>(
        find.byKey(const ValueKey('desktop-player-surface-clip')),
      );
      expect(settledOpenClip.clipBehavior, Clip.none);
      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('desktop-player-disc')), findsOneWidget);
      final lyricsOpacitySettled = tester.widget<Opacity>(
        find
            .ancestor(of: lyricsFinder, matching: find.byType(Opacity))
            .first,
      );
      expect(lyricsOpacitySettled.opacity, 1.0);
      expect(
        identical(
          lyricsStateBeforeSettle,
          tester.state(find.byType(LyricsPanel)),
        ),
        isTrue,
      );

      // Resize window while in full player, then press Esc to verify fresh
      // capsule/disc endpoint capture during collapse.
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      final resizedCapsuleRect = tester.getRect(capsuleFinder);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));

      final closeClip = tester.widget<ClipPath>(
        find.byKey(const ValueKey('desktop-player-surface-clip')),
      );
      expect(closeClip.clipBehavior, Clip.antiAlias);
      final closeSurface = (closeClip.clipper! as PlayerSurfaceClipper).surface;
      expect(closeSurface.top, greaterThan(0));
      expect(closeSurface.top, lessThan(resizedCapsuleRect.top));
      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsOneWidget,
      );

      // Settle fully closed: player overlay unmounts to free off-player GPU
      // textures and lyric listeners.
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-player-view'), skipOffstage: false),
        findsNothing,
      );
      // Once unmounted, right-clicking the capsule opens the menu without
      // warming or mounting the player view.
      await tester.tapAt(
        resizedCapsuleRect.center,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('定时关闭'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktop-player-view'), skipOffstage: false),
        findsNothing,
      );
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsNothing,
      );

      // Interrupt mid-open with Esc: should reverse cleanly back to shell.
      await tester.tapAt(resizedCapsuleRect.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktop-player-view'), skipOffstage: false),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('desktop-capsule-concentric-disc')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('desktop-player-shared-disc')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopAppShell pauses animations and live position renders while hidden to tray and refreshes on restore',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        DesktopWindowService.setWindowVisibleForTesting(true);
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final router = _buildTestRouter(initialLocation: '/player');
      addTearDown(router.dispose);

      late _FakePlayerController controller;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith((ref) {
            controller = _FakePlayerController(
              ref,
              _sampleState().copyWith(playing: true),
            );
            return controller;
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
          child: MaterialApp.router(
            builder: buildPrismTestEnvironment,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final transition = PlayerTransitionScope.maybeOf(
        tester.element(find.byKey(const ValueKey('desktop-player-view'))),
      )!;
      final turnsBefore = transition.rotation.value;
      await tester.pump(const Duration(milliseconds: 120));
      expect(transition.rotation.value, greaterThan(turnsBefore));
      expect(find.text('00:42 / 03:07'), findsOneWidget);

      // Hide window to tray: tickers disable, rotation stops, and live position
      // updates stop scheduling frames (pumpAndSettle completes cleanly even
      // while playing == true).
      DesktopWindowService.setWindowVisibleForTesting(false);
      await tester.pumpAndSettle();

      final hiddenTurns = transition.rotation.value;
      controller.setPosition(const Duration(minutes: 1, seconds: 25));
      await tester.pump(const Duration(milliseconds: 250));
      expect(transition.rotation.value, hiddenTurns);
      expect(
        TickerMode.valuesOf(
          tester.element(find.byKey(const ValueKey('desktop-player-view'))),
        ).enabled,
        isFalse,
      );
      // Capsule time stays frozen while hidden instead of repainting in tray.
      expect(find.text('00:42 / 03:07'), findsOneWidget);

      // Restore window from tray: UI immediately re-renders fresh playback time
      // and resumes rotation.
      DesktopWindowService.setWindowVisibleForTesting(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        TickerMode.valuesOf(
          tester.element(find.byKey(const ValueKey('desktop-player-view'))),
        ).enabled,
        isTrue,
      );
      expect(find.text('01:25 / 03:07'), findsOneWidget);
      expect(transition.rotation.value, greaterThan(hiddenTurns));

      // Pause playback before teardown so no timers remain active.
      controller.setPlaying(false);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}

GoRouter _buildTestRouter({String initialLocation = '/songs'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (context, state, child) => DesktopAppShell(
          location: state.uri.path,
          routeLocation: state.uri.toString(),
          playerReturnLocation: state.extra is String
              ? state.extra as String
              : '/songs',
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/songs',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SizedBox.expand(
                key: ValueKey('test-home-content'),
                child: ColoredBox(color: Colors.transparent),
              ),
            ),
          ),
          GoRoute(
            path: '/player',
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              opaque: false,
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              transitionsBuilder: (_, _, _, child) => child,
              child: PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) PlayerPullScope.maybeOf(context)?.onClose();
                },
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    ],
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
  ]),
);

class _FakePlayerController extends PlayerController {
  _FakePlayerController(super.ref, PlayerState initial) {
    state = initial;
  }

  void setPosition(Duration position) {
    state = state.copyWith(position: position);
  }

  void setPlaying(bool playing) {
    state = state.copyWith(playing: playing);
  }

  @override
  MusicInfo? get currentMusic => MusicInfo.fromJson({
    'id': 'tx_numb',
    'name': 'Numb',
    'singer': 'Linkin Park',
    'source': 'tx',
    'meta': {'songId': 1, 'albumName': 'Meteora'},
  });
}
