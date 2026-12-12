import 'dart:async';

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

/// Slow-rotation [Animation] driven by a cadence-capped [Timer.periodic] rather
/// than an unconstrained per-VSync [AnimationController.repeat].
///
/// On high-refresh-rate desktop displays (120–240 Hz), a 24-second vinyl spin
/// moves sub-pixel distances per VSync; capping the update cadence dramatically
/// reduces idle GPU wakeups while keeping rotation visually smooth.
class PeriodicTurnsAnimation {
  PeriodicTurnsAnimation({this.period = const Duration(seconds: 24)});

  static const int _maxStepMicros = 200000;

  final Duration period;
  final ValueNotifier<double> _notifier = ValueNotifier<double>(0.0);
  final Stopwatch _stopwatch = Stopwatch();

  late final Animation<double> animation = Animation<double>.fromValueListenable(
    _notifier,
  );

  Timer? _timer;
  Duration _interval = const Duration(milliseconds: 50);
  double _turns = 0.0;
  int _lastMicros = 0;

  bool get isActive => _timer != null;

  double get value => _turns;

  void sync({required bool active, required Duration interval}) {
    if (!active) {
      if (_timer != null) {
        _captureElapsed();
        _timer?.cancel();
        _timer = null;
        _stopwatch.stop();
      }
      return;
    }
    if (_timer != null && _interval == interval) return;
    if (_timer != null) {
      _captureElapsed();
      _timer?.cancel();
    }
    _interval = interval;
    _stopwatch.start();
    _lastMicros = _stopwatch.elapsedMicroseconds;
    _timer = Timer.periodic(interval, _onTick);
  }

  void _captureElapsed() {
    final now = _stopwatch.elapsedMicroseconds;
    final delta = now - _lastMicros;
    _lastMicros = now;
    if (delta <= 0) return;
    final clamped = delta > _maxStepMicros ? _interval.inMicroseconds : delta;
    _turns = (_turns + clamped / period.inMicroseconds) % 1.0;
  }

  void _onTick(Timer _) {
    final now = _stopwatch.elapsedMicroseconds;
    final rawDelta = now - _lastMicros;
    _lastMicros = now;
    final stepMicros = rawDelta <= 0 || rawDelta > _maxStepMicros
        ? _interval.inMicroseconds
        : rawDelta;
    _turns = (_turns + stepMicros / period.inMicroseconds) % 1.0;
    _notifier.value = _turns;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _stopwatch.stop();
    _notifier.dispose();
  }
}
