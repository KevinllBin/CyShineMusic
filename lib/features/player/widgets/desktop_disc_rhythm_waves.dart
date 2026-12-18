import 'package:bass_player/bass_player.dart' show BassAudioSpectrum;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player_audio_handler.dart';
import '../player_controller.dart';
import 'desktop_disc_rhythm_wave_state.dart';

export 'desktop_disc_rhythm_wave_state.dart'
    show
        DiscRhythmWaveState,
        kVinylInnerRingMaxRatio,
        kVinylInnerRingRestRatio,
        kVinylOuterRingMaxRatio,
        kVinylOuterRingRestRatio;

void _paintVinylConcentricRings(
  Canvas canvas,
  Size size, {
  required double innerLabelRatio,
  required double innerRadiusRatio,
  required double outerRadiusRatio,
  required double innerBrightness,
  required double outerBrightness,
}) {
  if (size.isEmpty) return;
  final center = size.center(Offset.zero);
  final radius = size.shortestSide / 2;
  if (radius <= 0) return;

  final innerLabelRadius = radius * innerLabelRatio;
  if (radius - innerLabelRadius <= 2) return;

  canvas.save();
  canvas.clipPath(
    Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
  );

  // Subtle inner edge separating the album label from the black vinyl band.
  canvas.drawCircle(
    center,
    innerLabelRadius + 0.6,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = Colors.white.withValues(alpha: 0.045),
  );

  void paintRing({
    required double ratio,
    required double brightness,
    required double restAlpha,
    required double peakAlphaBoost,
  }) {
    final r = radius * ratio;
    final b = brightness.clamp(0.0, 1.0);

    // Subtle dark recessed groove immediately inside the circular line.
    if (r > innerLabelRadius + 1.5) {
      canvas.drawCircle(
        center,
        r - 1.0,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..color = Colors.black.withValues(alpha: 0.36),
      );
    }

    // Crisp pure concentric circle line: understated during quiet verses,
    // illuminating cleanly on choruses and high notes.
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0 + 0.35 * b
        ..isAntiAlias = true
        ..color = Colors.white.withValues(
          alpha: (restAlpha + peakAlphaBoost * b).clamp(0.0, 0.36),
        ),
    );
  }

  // Ring 1: inner concentric rhythm circle.
  paintRing(
    ratio: innerRadiusRatio,
    brightness: innerBrightness,
    restAlpha: 0.055,
    peakAlphaBoost: 0.225,
  );

  // Ring 2: outer concentric rhythm circle.
  paintRing(
    ratio: outerRadiusRatio,
    brightness: outerBrightness,
    restAlpha: 0.048,
    peakAlphaBoost: 0.262,
  );

  canvas.restore();
}

/// Static resting state of the two concentric rings inside the black vinyl
/// disc, used by the reflection and shared flying transition disc so the
/// visual appearance stays seamless without running extra tickers.
class DesktopVinylGroovesPainter extends CustomPainter {
  const DesktopVinylGroovesPainter({this.innerRatio = 0.65});

  final double innerRatio;

  @override
  void paint(Canvas canvas, Size size) {
    _paintVinylConcentricRings(
      canvas,
      size,
      innerLabelRatio: innerRatio,
      innerRadiusRatio: kVinylInnerRingRestRatio,
      outerRadiusRatio: kVinylOuterRingRestRatio,
      innerBrightness: 0,
      outerBrightness: 0,
    );
  }

  @override
  bool shouldRepaint(covariant DesktopVinylGroovesPainter oldDelegate) =>
      innerRatio != oldDelegate.innerRatio;
}

/// Renders the two pure concentric circular rhythm lines inside the desktop
/// black vinyl disc, expanding and brightening radially in sync with playback.
class DesktopDiscRhythmWaves extends ConsumerStatefulWidget {
  const DesktopDiscRhythmWaves({
    super.key,
    required this.revealProgress,
    this.innerRatio = 0.65,
    this.spectrumSampler,
    this.child,
  });

  final Animation<double> revealProgress;
  final double innerRatio;
  final BassAudioSpectrum? Function()? spectrumSampler;
  final Widget? child;

  @override
  ConsumerState<DesktopDiscRhythmWaves> createState() =>
      _DesktopDiscRhythmWavesState();
}

class _DesktopDiscRhythmWavesState extends ConsumerState<DesktopDiscRhythmWaves>
    with SingleTickerProviderStateMixin {
  final DiscRhythmWaveState _waveState = DiscRhythmWaveState();
  final _WaveFrameNotifier _frame = _WaveFrameNotifier();
  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  bool _playing = false;
  bool _reduceMotion = false;

  // The shared flying disc paints static grooves until the stage takes over.
  bool get _stageVisible => widget.revealProgress.value >= 1;
  bool get _shouldAnimate => !_reduceMotion && _playing && _stageVisible;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_handleTick);
    _playing = _readPlaying();
    widget.revealProgress.addListener(_syncTicker);
    ref.listenManual(
      playerControllerProvider.select((s) => s.playing && s.track != null),
      (_, next) {
        if (_playing == next) return;
        _playing = next;
        _syncTicker();
      },
    );
    _syncTicker();
  }

  bool _readPlaying() {
    final state = ref.read(playerControllerProvider);
    return state.playing && state.track != null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion == _reduceMotion) return;
    _reduceMotion = reduceMotion;
    if (reduceMotion) {
      _ticker.stop();
      _waveState.reset();
      _frame.notify();
    } else {
      _syncTicker();
    }
  }

  @override
  void didUpdateWidget(covariant DesktopDiscRhythmWaves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealProgress != widget.revealProgress) {
      oldWidget.revealProgress.removeListener(_syncTicker);
      widget.revealProgress.addListener(_syncTicker);
      _syncTicker();
    }
  }

  @override
  void dispose() {
    widget.revealProgress.removeListener(_syncTicker);
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _syncTicker() {
    if (_shouldAnimate) {
      if (!_ticker.isActive) {
        _lastElapsed = Duration.zero;
        _ticker.start();
      }
      return;
    }
    if (_reduceMotion || !_stageVisible) {
      _ticker.stop();
      if (!_waveState.isSettled) {
        _waveState.reset();
        _frame.notify();
      }
      return;
    }
    if (!_waveState.isSettled && !_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _handleTick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? (1.0 / 60.0)
        : (elapsed - _lastElapsed).inMicroseconds /
              Duration.microsecondsPerSecond;
    _lastElapsed = elapsed;
    if (dt <= 0) return;

    final active = _shouldAnimate;
    final sampler =
        widget.spectrumSampler ??
        ref.read(playerAudioHandlerProvider).sampleAudioSpectrum;
    final spectrum = active ? sampler() : null;

    _waveState.step(dt: dt, active: active, spectrum: spectrum);
    _frame.notify();

    if (!active && _waveState.isSettled) {
      _ticker.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      key: const ValueKey('desktop-player-disc-rhythm-waves'),
      painter: _DiscRhythmRingsPainter(
        state: _waveState,
        innerRatio: widget.innerRatio,
        repaint: _frame,
      ),
      child: widget.child,
    );
  }
}

class _WaveFrameNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

class _DiscRhythmRingsPainter extends CustomPainter {
  _DiscRhythmRingsPainter({
    required this.state,
    required this.innerRatio,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final DiscRhythmWaveState state;
  final double innerRatio;

  @override
  void paint(Canvas canvas, Size size) {
    _paintVinylConcentricRings(
      canvas,
      size,
      innerLabelRatio: innerRatio,
      innerRadiusRatio: state.innerRadiusRatio,
      outerRadiusRatio: state.outerRadiusRatio,
      innerBrightness: state.innerBrightness,
      outerBrightness: state.outerBrightness,
    );
  }

  @override
  bool shouldRepaint(covariant _DiscRhythmRingsPainter oldDelegate) =>
      oldDelegate.state != state || oldDelegate.innerRatio != innerRatio;
}
