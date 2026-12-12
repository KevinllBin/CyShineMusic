import 'dart:async';

import 'package:bass_player/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_page.dart';
import 'package:cy_shine_music/features/player/widgets/desktop_disc_rhythm_waves.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('analyzeBassFftMagnitudes', () {
    test('returns silent spectrum for empty or non-finite input', () {
      final empty = analyzeBassFftMagnitudes(const []);
      expect(empty.bass, 0);
      expect(empty.mid, 0);
      expect(empty.treble, 0);
      expect(empty.level, 0);
      expect(empty.bands, hasLength(BassAudioSpectrum.bandCount));

      final noisy = List<double>.filled(512, double.nan);
      noisy[1] = -0.5;
      noisy[2] = double.infinity;
      final sanitized = analyzeBassFftMagnitudes(noisy);
      expect(sanitized.bass, 0);
      expect(sanitized.mid, 0);
      expect(sanitized.treble, 0);
      expect(sanitized.level, 0);
    });

    test('separates bass, mid, and treble frequency energy accurately', () {
      final bassBins = List<double>.filled(512, 0.0);
      bassBins[1] = 0.25;
      bassBins[2] = 0.22;
      bassBins[3] = 0.16;
      final bassSpectrum = analyzeBassFftMagnitudes(bassBins);
      expect(bassSpectrum.bass, greaterThan(0.45));
      expect(bassSpectrum.mid, lessThan(0.05));
      expect(bassSpectrum.treble, lessThan(0.01));
      expect(bassSpectrum.level, greaterThan(0.2));

      final trebleBins = List<double>.filled(512, 0.0);
      for (var i = 50; i < 195; i++) {
        trebleBins[i] = 0.08;
      }
      final trebleSpectrum = analyzeBassFftMagnitudes(trebleBins);
      expect(trebleSpectrum.bass, 0);
      expect(trebleSpectrum.treble, greaterThan(0.45));
    });
  });

  group('DiscRhythmWaveState', () {
    test(
      'expands two concentric circles strictly inside the black vinyl band on beats and settles on pause',
      () {
        final state = DiscRhythmWaveState();
        expect(state.isSettled, isTrue);
        expect(state.innerRadiusRatio, kVinylInnerRingRestRatio);
        expect(state.outerRadiusRatio, kVinylOuterRingRestRatio);

        final quiet = BassAudioSpectrum(
          bass: 0.10,
          mid: 0.12,
          treble: 0.08,
          level: 0.10,
          bands: List<double>.filled(BassAudioSpectrum.bandCount, 0.10),
        );
        for (var i = 0; i < 20; i++) {
          state.step(dt: 1 / 60, active: true, spectrum: quiet);
        }
        expect(state.isSettled, isFalse);
        // Quiet verses keep brightness dim so the rings stay understated.
        expect(state.innerBrightness, lessThan(0.05));
        expect(state.outerBrightness, lessThan(0.05));
        final quietInner = state.innerRadiusRatio;
        final quietOuter = state.outerRadiusRatio;

        final chorus = BassAudioSpectrum(
          bass: 0.86,
          mid: 0.72,
          treble: 0.68,
          level: 0.78,
          bands: List<double>.generate(
            BassAudioSpectrum.bandCount,
            (i) => i < 4 ? 0.86 : 0.68,
          ),
        );
        for (var i = 0; i < 12; i++) {
          state.step(dt: 1 / 60, active: true, spectrum: chorus);
        }

        // Both concentric circles expand radially outward and illuminate on
        // choruses / high notes while staying strictly inside the vinyl band.
        expect(state.innerRadiusRatio, greaterThan(quietInner));
        expect(state.outerRadiusRatio, greaterThan(quietOuter));
        expect(
          state.innerRadiusRatio,
          inInclusiveRange(kVinylInnerRingRestRatio, kVinylInnerRingMaxRatio),
        );
        expect(
          state.outerRadiusRatio,
          inInclusiveRange(kVinylOuterRingRestRatio, kVinylOuterRingMaxRatio),
        );
        expect(state.innerRadiusRatio, lessThan(state.outerRadiusRatio));
        expect(state.outerRadiusRatio, lessThan(1.0));
        expect(state.innerBrightness, greaterThan(0.45));
        expect(state.outerBrightness, greaterThan(0.55));

        // Pausing smoothly returns both circles to their resting vinyl radii.
        for (var i = 0; i < 180; i++) {
          state.step(dt: 1 / 60, active: false, spectrum: null);
        }
        expect(state.isSettled, isTrue);
        expect(state.innerRadiusRatio, kVinylInnerRingRestRatio);
        expect(state.outerRadiusRatio, kVinylOuterRingRestRatio);
        expect(state.innerBrightness, 0);
        expect(state.outerBrightness, 0);
      },
    );
  });

  testWidgets(
    'DesktopPlayerView renders inner concentric rhythm rings in circular vinyl mode and hides them in square cover mode',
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
      final ringsFinder = find.byKey(
        const ValueKey('desktop-player-disc-rhythm-waves'),
      );
      expect(ringsFinder, findsOneWidget);
      // The rings live strictly inside the vinyl disc bounds (zero external overflow).
      final discRect = tester.getRect(discFinder);
      final ringsRect = tester.getRect(ringsFinder);
      expect(ringsRect.left, greaterThanOrEqualTo(discRect.left));
      expect(ringsRect.top, greaterThanOrEqualTo(discRect.top));
      expect(ringsRect.right, lessThanOrEqualTo(discRect.right));
      expect(ringsRect.bottom, lessThanOrEqualTo(discRect.bottom));
      expect(ringsRect.center, discRect.center);

      // Switching to square album cover removes the vinyl rhythm rings cleanly.
      await container
          .read(settingsProvider.notifier)
          .setSquareAlbumCoverEnabled(true);
      await tester.pumpAndSettle();

      expect(ringsFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DesktopDiscRhythmWaves animates while playing and settles cleanly when paused',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      addTearDown(() => unawaited(audioHandler.disposeHandler()));

      late _TestPlayerController controller;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith((ref) {
            controller = _TestPlayerController(
              ref,
              _sampleState(playing: true),
            );
            return controller;
          }),
        ],
      );
      addTearDown(container.dispose);

      var sampleCalls = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox.square(
                  dimension: 280,
                  child: DesktopDiscRhythmWaves(
                    revealProgress: const AlwaysStoppedAnimation(1),
                    spectrumSampler: () {
                      sampleCalls++;
                      return BassAudioSpectrum(
                        bass: sampleCalls.isEven ? 0.85 : 0.25,
                        mid: 0.55,
                        treble: 0.35,
                        level: 0.65,
                        bands: List<double>.filled(
                          BassAudioSpectrum.bandCount,
                          0.5,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(sampleCalls, greaterThan(0));

      // Pause playback -> rings return to resting radii and stop ticking.
      controller.setPlaying(false);
      await tester.pumpAndSettle();
      final settledCalls = sampleCalls;
      await tester.pump(const Duration(milliseconds: 100));
      expect(sampleCalls, settledCalls);
      expect(tester.takeException(), isNull);
    },
  );
}

PlayerState _sampleState({required bool playing}) => PlayerState(
  track: const PlayerTrack(
    id: 'tx:numb:remote',
    kind: PlayerTrackKind.remote,
    title: 'Numb',
    artist: 'Linkin Park',
    album: 'Meteora',
    sourceLabel: 'QQ',
    qualityLabel: 'flac',
    remoteUrl: 'https://audio.example/numb.flac',
  ),
  playing: playing,
  position: const Duration(seconds: 42),
  duration: const Duration(minutes: 3, seconds: 7),
);

class _TestPlayerController extends PlayerController {
  _TestPlayerController(super.ref, PlayerState initial) {
    state = initial;
  }

  void setPlaying(bool playing) {
    state = state.copyWith(playing: playing);
  }
}
