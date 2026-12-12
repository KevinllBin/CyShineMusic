import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:bass_player/bass_player.dart' show BassAudioSpectrum;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../player/player_audio_handler.dart';
import '../../player/player_controller.dart';
import '../../player/widgets/desktop_player_controls.dart';
import 'desktop_window_visibility.dart';

// The 72dp row sits under the progress line. The spectrum overlays the stage.
const double kDesktopBottomProgressHeight = 2;
const double kDesktopBottomPlayerBarHeight = 72 + kDesktopBottomProgressHeight;
const double kDesktopBottomWaveHitHeight = 28;
// Leave room for light above the bars without extending the seek area.
const double kDesktopBottomWaveHeight = kDesktopBottomWaveHitHeight + 24;

class DesktopBottomPlayerSurface extends StatelessWidget {
  const DesktopBottomPlayerSurface({
    super.key,
    required this.color,
    required this.immersion,
  });

  final Color color;
  final double immersion;

  @override
  Widget build(BuildContext context) {
    // Once expanded, let the already blurred album backdrop show through.
    if (immersion >= 1) return const SizedBox.expand();
    final glass =
        DesktopWindowVisibility.of(context) &&
        prism.LiquidGlassScope.of(context);
    return ClipRect(
      child: BackdropFilter(
        enabled: glass && immersion == 0,
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: ColoredBox(
          color: color.withValues(
            alpha: (glass && immersion == 0 ? 0.72 : 1.0) * (1 - immersion),
          ),
        ),
      ),
    );
  }
}

/// The docked bar shares its seek action and preview subtitle with the capsule.
/// Only this strip subscribes to live progress.
class DesktopBottomPlayerProgress extends ConsumerStatefulWidget {
  const DesktopBottomPlayerProgress({
    super.key,
    required this.color,
    required this.inFullPlayer,
    required this.immersion,
    required this.enabled,
    required this.dragFraction,
    required this.onDragChanged,
    required this.onSeek,
  });

  final Color color;
  final bool inFullPlayer;
  final double immersion;
  final bool enabled;
  final double? dragFraction;
  final ValueChanged<double?> onDragChanged;
  final void Function(double, Duration) onSeek;

  @override
  ConsumerState<DesktopBottomPlayerProgress> createState() =>
      _DesktopBottomPlayerProgressState();
}

class _DesktopBottomPlayerProgressState
    extends ConsumerState<DesktopBottomPlayerProgress> {
  double? _hover;

  @override
  Widget build(BuildContext context) {
    final visible = DesktopWindowVisibility.of(context);
    final times = visible
        ? ref.watch(
            playerControllerProvider.select((s) => (s.position, s.duration)),
          )
        : (Duration.zero, Duration.zero);
    final (position, duration) = times;
    final canSeek = widget.enabled && duration.inMilliseconds > 0;
    final progress =
        widget.dragFraction ??
        (duration.inMilliseconds > 0
            ? (position.inMilliseconds / duration.inMilliseconds).clamp(
                0.0,
                1.0,
              )
            : 0.0);
    final pointer = canSeek ? widget.dragFraction ?? _hover : null;
    final trackTop = widget.inFullPlayer ? kDesktopBottomWaveHitHeight : 0.0;
    final ink = widget.color;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        double fraction(Offset point) =>
            (point.dx / math.max(1.0, width)).clamp(0.0, 1.0);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            if (widget.inFullPlayer && visible && widget.immersion >= 1)
              const Positioned(
                top: kDesktopBottomWaveHitHeight - kDesktopBottomWaveHeight,
                left: 0,
                right: 0,
                height: kDesktopBottomWaveHeight,
                child: RepaintBoundary(child: DesktopBottomSpectrum()),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: trackTop,
              height: kDesktopBottomProgressHeight,
              child: ColoredBox(
                color: ink.withValues(alpha: 0.055),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress,
                  child: ColoredBox(
                    color: ink.withValues(alpha: pointer == null ? 0.36 : 0.75),
                  ),
                ),
              ),
            ),
            if (canSeek)
              Positioned.fill(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onHover: (e) =>
                      setState(() => _hover = fraction(e.localPosition)),
                  onExit: (_) => setState(() => _hover = null),
                  child: GestureDetector(
                    key: const ValueKey('desktop-bottom-player-seek'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) =>
                        widget.onSeek(fraction(d.localPosition), duration),
                    onHorizontalDragStart: (d) =>
                        widget.onDragChanged(fraction(d.localPosition)),
                    onHorizontalDragUpdate: (d) =>
                        widget.onDragChanged(fraction(d.localPosition)),
                    onHorizontalDragEnd: (d) {
                      widget.onDragChanged(null);
                      widget.onSeek(fraction(d.localPosition), duration);
                    },
                    onHorizontalDragCancel: () => widget.onDragChanged(null),
                  ),
                ),
              ),
            if (pointer != null) ...[
              Positioned(
                top: trackTop - 2.5,
                left: (width * pointer - 3.5).clamp(
                  0.0,
                  math.max(0.0, width - 7),
                ),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ink,
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(dimension: 7),
                  ),
                ),
              ),
              Positioned(
                top: -28,
                left: (width * pointer - 32).clamp(
                  0.0,
                  math.max(0.0, width - 64),
                ),
                child: IgnorePointer(
                  child: Container(
                    width: 64,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      formatDesktopPlayerTime(duration * pointer),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class DesktopBottomSpectrum extends ConsumerStatefulWidget {
  const DesktopBottomSpectrum({super.key, this.waveformKey});

  final Key? waveformKey;

  @override
  ConsumerState<DesktopBottomSpectrum> createState() =>
      _DesktopBottomSpectrumState();
}

class _DesktopBottomSpectrumState extends ConsumerState<DesktopBottomSpectrum>
    with SingleTickerProviderStateMixin {
  final _motion = _SpectrumEnvelope();
  late final Ticker _ticker = createTicker(_tick);
  Duration? _lastTick;
  bool _enabled = false;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      playerControllerProvider.select(
        (s) => (s.track?.id, s.playing && !s.buffering && !s.loading),
      ),
      (previous, next) {
        if (previous?.$1 != next.$1) _motion.reset();
        _playing = next.$1 != null && next.$2;
        _syncTicker();
      },
      fireImmediately: true,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        DesktopWindowVisibility.of(context) &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (!_enabled) _motion.reset();
    _syncTicker();
  }

  void _syncTicker() {
    if (!_enabled || (!_playing && _motion.peak == 0)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _lastTick = null;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    // Limit the FFT and glow work on high refresh rate displays. The envelope
    // uses elapsed seconds so a faster display never speeds up the decay.
    final dt = _lastTick == null
        ? 1 / 60
        : (elapsed - _lastTick!).inMicroseconds /
              Duration.microsecondsPerSecond;
    if (dt < 0.015) return;
    _lastTick = elapsed;
    final sample = _playing
        ? ref.read(playerAudioHandlerProvider).sampleAudioSpectrum()
        : null;
    _motion.advance(dt.clamp(0.0, 0.05), sample);
    if (!_playing && _motion.peak == 0) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      key:
          widget.waveformKey ??
          const ValueKey('desktop-bottom-player-waveform'),
      painter: _SpectrumPainter(_motion),
    );
  }
}

class _SpectrumEnvelope extends ChangeNotifier {
  static const _count = BassAudioSpectrum.bandCount;
  final heights = List<double>.filled(_count, 0);
  final _average = List<double>.filled(_count, 0);
  final _held = List<double>.filled(_count, 0);
  final _holdTime = List<double>.filled(_count, 0);
  double peak = 0;
  bool _primed = false;

  void reset() {
    for (final values in [heights, _average, _held, _holdTime]) {
      values.fillRange(0, _count, 0);
    }
    _primed = false;
    peak = 0;
    notifyListeners();
  }

  void advance(double dt, BassAudioSpectrum? spectrum) {
    final bands = spectrum?.bands;
    final previousPeak = peak;
    final averageStep = 1 - math.exp(-dt / 0.85);
    final release = 1 - math.exp(-dt / (bands == null ? 0.095 : 0.18));
    peak = 0;
    for (var i = 0; i < _count; i++) {
      final raw = bands != null && i < bands.length ? bands[i] : 0.0;
      final value = raw.isFinite ? raw.clamp(0.0, 1.0) : 0.0;
      if (!_primed) _average[i] = value;
      // Lift sudden changes above each band's recent level, with extra
      // headroom for vocal harmonics that would get lost in the bass.
      final high = i / (_count - 1);
      final rise = math.max(0.0, value - _average[i] - 0.025);
      _average[i] += (value - _average[i]) * averageStep;
      final drive = value * (1.25 + high * 0.55) + rise * (1.6 + high * 0.6);
      // Round off the strongest peaks instead of pinning the entire chorus.
      final target = drive <= 0.68
          ? drive
          : 1.0 - 0.32 * math.exp(-(drive - 0.68) / 0.32);

      // Let even a short transient reach the crest before the slower release.
      if (bands == null || target >= _held[i] || _holdTime[i] <= 0) {
        _held[i] = target;
        _holdTime[i] = 0.055;
      }
      _holdTime[i] -= dt;
      final attack = 1 - math.exp(-dt * (11 + 14 * _held[i]));
      final delta = _held[i] - heights[i];
      heights[i] += delta * (delta > 0 ? attack : release);
      if (heights[i] < 0.003) heights[i] = 0;
      peak = math.max(peak, heights[i]);
    }
    _primed = bands != null;
    if (previousPeak > 0 || peak > 0) notifyListeners();
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.motion) : super(repaint: motion);
  final _SpectrumEnvelope motion;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || motion.peak == 0) return;
    const pitch = 8.0;
    const radius = Radius.circular(2);
    final count = (size.width / pitch).floor();
    final startX = (size.width - count * pitch + pitch) / 2;
    final bands = motion.heights;
    final bars = Path();
    final glow = Path()..moveTo(0, size.height + 20);
    for (var i = 0; i < count; i++) {
      final x = startX + pitch * i;
      final t = x / size.width;
      // Keep low and high peaks visible inside the fading ends.
      final index = ((t - 0.08) / 0.84).clamp(0.0, 1.0) * (bands.length - 1);
      final left = index.floor();
      final right = math.min(left + 1, bands.length - 1);
      final blend = (1 - math.cos((index - left) * math.pi)) / 2;
      final value = bands[left] + (bands[right] - bands[left]) * blend;
      final edge = (math.min(t, 1 - t) / 0.14).clamp(0.0, 1.0);
      final top = size.height - kDesktopBottomWaveHitHeight * value * edge;
      glow.lineTo(x, top);
      bars.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x - 2, top, x + 2, size.height),
          radius,
        ),
      );
    }
    glow
      ..lineTo(size.width, size.height + 20)
      ..close();

    // Blur the silhouette once. The individual 4dp bars stay crisp, and
    // the light fades out at the sides and above the peaks.
    final fade = const LinearGradient(
      colors: [
        Color(0x00FFFFFF),
        Colors.white,
        Colors.white,
        Color(0x00FFFFFF),
      ],
      stops: [0, 0.20, 0.80, 1],
    ).createShader(Offset.zero & size);
    final strength = motion.peak;
    final opacity = (strength * 6).clamp(0.0, 1.0);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(
      glow,
      Paint()
        ..shader = fade
        ..color = Colors.white.withValues(
          alpha: opacity * (0.13 + strength * 0.14),
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );
    canvas.drawPath(
      bars,
      Paint()
        ..shader = fade
        ..color = Colors.white.withValues(
          alpha: opacity * (0.22 + strength * 0.09),
        ),
    );
    canvas.restore();
    fade.dispose();
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) =>
      motion != oldDelegate.motion;
}
