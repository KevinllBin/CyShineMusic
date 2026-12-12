import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/services/desktop_window_service.dart';
import '../../core/ui/artwork_colors.dart';
import 'flowing_light_pipeline.dart';
import 'flowing_light_spec.dart';

class FlowingLightBackground extends StatefulWidget {
  const FlowingLightBackground({
    super.key,
    required this.imageProvider,
    required this.backgroundColor,
    required this.brightness,
    this.artworkColors,
    this.running = false,
    this.revealProgress,
  });

  final ImageProvider<Object> imageProvider;
  final Color backgroundColor;
  final Brightness brightness;
  final ArtworkColors? artworkColors;

  /// Whether the motion is allowed to advance: the flowing-light setting is on
  /// and something is actually playing.
  final bool running;

  /// Continuous motion waits until the player is fully open. A newly selected
  /// cover is prepared immediately, including while the player is hidden.
  final Animation<double>? revealProgress;

  @override
  State<FlowingLightBackground> createState() => _FlowingLightBackgroundState();
}

class _FlowingLightBackgroundState extends State<FlowingLightBackground>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// Drives painting without rebuilding: a new frame lands ~24 times a second
  /// and only the painter needs to hear about it.
  final ValueNotifier<_Frames> _frames = ValueNotifier(const _Frames());

  /// Drives composition at the exact 24 FPS target cadence rather than waking
  /// Flutter's per-VSync ticker at 120–240 Hz on high-refresh desktop monitors.
  Timer? _frameTimer;
  final Stopwatch _frameStopwatch = Stopwatch();
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: kFlowingLightArtworkFade,
  );
  late final CurvedAnimation _fadeCurve = CurvedAnimation(
    parent: _fade,
    curve: const Cubic(0, 0, 0.3, 1),
  );

  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  ui.Image? _artwork;
  Color _baseColor = const Color(0xFF000000);

  /// The frame fed back into the next composition. Always the same object as
  /// `_frames.value.current`, so it is never disposed on its own.
  ui.Image? _history;

  FlowingLightSpec? _spec;
  Duration _clock = Duration.zero;
  int _lastTickMicros = 0;
  int _artworkGeneration = 0;
  bool _needsCompose = false;
  bool _reduceMotion = false;
  bool _windowVisible = DesktopWindowService.isWindowVisibleSync;
  bool _appLifecycleVisible = true;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  bool _tickerModeEnabled = true;

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  bool get _surfaceVisible => _windowVisible && _appLifecycleVisible;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appLifecycleVisible = _isLifecycleVisible(
      WidgetsBinding.instance.lifecycleState,
    );
    _windowVisible = DesktopWindowService.isWindowVisibleSync;
    DesktopWindowService.windowVisibleListenable.addListener(
      _handleWindowVisibilityChanged,
    );
    _fade.addStatusListener(_onFadeStatus);
    widget.revealProgress?.addListener(_onRevealChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final nextTickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(_tickerModeNotifier, nextTickerMode)) {
      _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
      _tickerModeNotifier = nextTickerMode;
      nextTickerMode.addListener(_handleTickerModeChanged);
    }
    _tickerModeEnabled = nextTickerMode.value.enabled;
    _subscribeToArtwork();
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isLifecycleVisible(state);
    if (_appLifecycleVisible == visible) return;
    _appLifecycleVisible = visible;
    _onVisibilityStateChanged();
  }

  void _handleWindowVisibilityChanged() {
    final visible = DesktopWindowService.isWindowVisibleSync;
    if (_windowVisible == visible) return;
    _windowVisible = visible;
    _onVisibilityStateChanged();
  }

  void _handleTickerModeChanged() {
    final enabled = _tickerModeNotifier?.value.enabled ?? true;
    if (_tickerModeEnabled == enabled) return;
    _tickerModeEnabled = enabled;
    _onVisibilityStateChanged();
  }

  void _onVisibilityStateChanged() {
    if (!mounted) return;
    if (_surfaceVisible && _needsCompose && _artwork != null && _spec != null) {
      _compose();
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant FlowingLightBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revealProgress != oldWidget.revealProgress) {
      oldWidget.revealProgress?.removeListener(_onRevealChanged);
      widget.revealProgress?.addListener(_onRevealChanged);
      _onRevealChanged();
    }
    if (widget.imageProvider != oldWidget.imageProvider) {
      _subscribeToArtwork();
    }
    if (widget.running != oldWidget.running) _syncTicker();
  }

  void _subscribeToArtwork() {
    final stream = widget.imageProvider.resolve(
      createLocalImageConfiguration(context),
    );
    if (_imageStream?.key == stream.key) return;

    final previous = _imageListener;
    if (previous != null) _imageStream?.removeListener(previous);

    final generation = ++_artworkGeneration;
    final listener = ImageStreamListener((imageInfo, synchronousCall) {
      try {
        if (!mounted || generation != _artworkGeneration) return;
        unawaited(_adoptArtwork(imageInfo.image.clone(), generation));
      } finally {
        imageInfo.dispose();
      }
    }, onError: (Object error, StackTrace? stackTrace) {});
    _imageStream = stream;
    _imageListener = listener;
    stream.addListener(listener);
  }

  bool get _compositionAllowed {
    final reveal = widget.revealProgress;
    return reveal == null || reveal.value >= kFlowingLightRevealThreshold;
  }

  void _onRevealChanged() {
    if (_compositionAllowed) {
      if (_frames.value.outgoing != null && !_fade.isCompleted) {
        _fade.forward();
      }
    } else if (widget.revealProgress?.value == 0) {
      // A parked player must already contain its current cover when reopened.
      _fade.value = 1;
    } else if (_fade.isAnimating) {
      _fade.stop(canceled: false);
    }
    _syncTicker();
  }

  Future<void> _adoptArtwork(ui.Image image, int generation) async {
    final Color baseColor;
    try {
      final colors =
          widget.artworkColors ??
          await loadArtworkColors(widget.imageProvider, requestGroup: 'player');
      baseColor = colors?.baseColor ?? const Color(0xFF000000);
    } catch (_) {
      image.dispose();
      return;
    }
    if (!mounted || generation != _artworkGeneration) {
      image.dispose();
      return;
    }

    final displayed = _frames.value.current;
    final alreadyFading = _frames.value.outgoing;
    final ui.Image? outgoing = displayed ?? alreadyFading;
    final ui.Image? superseded = displayed != null ? alreadyFading : null;
    final outgoingSpec = displayed != null
        ? _frames.value.spec
        : _frames.value.outgoingSpec ?? _frames.value.spec;
    final animate =
        outgoing != null &&
        _surfaceVisible &&
        _compositionAllowed &&
        !_reduceMotion;

    _artwork?.dispose();
    _artwork = image;
    _baseColor = baseColor;
    // Not disposed: it is the same object as `displayed`, which now becomes the
    // outgoing layer and is released when the fade ends.
    _history = null;
    _clock = Duration.zero;
    _needsCompose = true;
    _frames.value = _Frames(
      outgoing: animate ? outgoing : null,
      outgoingSpec: outgoingSpec,
      spec: _frames.value.spec,
    );

    // One prepared still frame is cheap enough to compose on a cover change
    // while the window is visible, but defer GPU blur work while hidden to
    // tray or backgrounded and compose immediately upon restore.
    if (_surfaceVisible) {
      _compose();
    }
    if (!animate) {
      _fade.value = 1;
      _disposeLater(outgoing);
    } else {
      _fade.forward(from: 0);
    }
    _disposeLater(superseded);
    _syncTicker();
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final outgoing = _frames.value.outgoing;
    if (outgoing == null) return;
    _frames.value = _frames.value.withoutOutgoing();
    _disposeLater(outgoing);
    _syncTicker();
  }

  bool get _motionAllowed =>
      _surfaceVisible &&
      _tickerModeEnabled &&
      _compositionAllowed &&
      widget.running &&
      !_reduceMotion &&
      _fade.isCompleted;

  /// The reveal listener wakes the frame timer after the transition finishes.
  bool get _tickerWanted {
    if (!_surfaceVisible ||
        !_tickerModeEnabled ||
        !_compositionAllowed ||
        _artwork == null ||
        _spec == null) {
      return false;
    }
    // Compose the incoming cover once, then cross-fade two static frames.
    // Resume drifting after the handoff instead of blurring throughout it.
    return _needsCompose || _motionAllowed;
  }

  void _syncTicker() {
    if (_tickerWanted) {
      if (_frameTimer == null) {
        _frameStopwatch
          ..reset()
          ..start();
        _lastTickMicros = 0;
        _frameTimer = Timer.periodic(kFlowingLightFrameInterval, _onTimerStep);
      }
    } else if (_frameTimer != null) {
      _frameTimer?.cancel();
      _frameTimer = null;
      _frameStopwatch.stop();
    }
  }

  void _onTimerStep(Timer _) {
    if (!mounted || !_surfaceVisible || !_compositionAllowed) {
      _syncTicker();
      return;
    }
    final nowMicros = _frameStopwatch.elapsedMicroseconds;
    final rawDeltaMicros = nowMicros - _lastTickMicros;
    _lastTickMicros = nowMicros;

    if (_motionAllowed) {
      final delta = rawDeltaMicros <= 0
          ? kFlowingLightFrameInterval
          : Duration(microseconds: rawDeltaMicros);
      if (delta <= _kResumeGap) {
        _clock += delta;
      }
    }

    if (_needsCompose || _motionAllowed) {
      _compose();
      _syncTicker();
    }
  }

  void _compose() {
    final artwork = _artwork;
    final spec = _spec;
    if (artwork == null || spec == null) return;
    _needsCompose = false;

    final ui.Image frame;
    try {
      frame = composeFlowingLightFrame(
        artwork: artwork,
        baseColor: _baseColor,
        spec: spec,
        clock: _clock,
        history: _history,
      );
    } catch (_) {
      // Leave whatever is already on screen. A backdrop is decoration; a raster
      // failure here should never take the player down with it.
      return;
    }

    // The outgoing frame was composed under its own spec and keeps painting
    // with it, so a resize mid-fade cannot crop it against the wrong geometry.
    //
    // Retire whatever was on screen rather than whatever was serving as
    // history: a spec change clears the latter early, and keying the dispose
    // off it would leak that frame.
    final retired = _frames.value.current;
    _history = frame;
    _frames.value = _frames.value.withCurrent(frame, spec);
    _disposeLater(retired);
  }

  void _disposeLater(ui.Image? image) {
    if (image == null) return;
    // The frame currently being built may still reference it.
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  @override
  void dispose() {
    _artworkGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    DesktopWindowService.windowVisibleListenable.removeListener(
      _handleWindowVisibilityChanged,
    );
    _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
    final listener = _imageListener;
    if (listener != null) _imageStream?.removeListener(listener);
    widget.revealProgress?.removeListener(_onRevealChanged);
    _frameTimer?.cancel();
    _frameTimer = null;
    _frameStopwatch.stop();
    _fade.removeStatusListener(_onFadeStatus);
    _fadeCurve.dispose();
    _fade.dispose();
    _artwork?.dispose();
    _frames.value.current?.dispose();
    _frames.value.outgoing?.dispose();
    _frames.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
          return ColoredBox(color: widget.backgroundColor);
        }

        final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
        final spec = FlowingLightSpec.forViewport(
          physicalWidth: math.max(1, (width * devicePixelRatio).round()),
          physicalHeight: math.max(1, (height * devicePixelRatio).round()),
          devicePixelRatio: devicePixelRatio,
          dark: widget.brightness == Brightness.dark,
        );
        // Mutating state during build, matching this file's previous shape: the
        // painter reads the spec off the frame bundle rather than off the
        // widget, so nothing built here depends on it and no rebuild is owed.
        if (_spec != spec) {
          _spec = spec;
          _history = null;
          _needsCompose = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_surfaceVisible && _needsCompose) _compose();
            _syncTicker();
          });
        }

        return ClipRect(
          key: const ValueKey('flowing-light-background'),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: widget.backgroundColor),
              CustomPaint(
                key: const ValueKey('flowing-light-image'),
                painter: _FlowingLightPainter(
                  frames: _frames,
                  fade: _fadeCurve,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Longest tick delta still treated as continuous motion rather than a resume.
const Duration _kResumeGap = Duration(milliseconds: 100);

/// What the painter needs, bundled so a single notifier drives it.
@immutable
class _Frames {
  const _Frames({this.current, this.outgoing, this.outgoingSpec, this.spec});

  /// The newest composed frame.
  final ui.Image? current;

  final ui.Image? outgoing;

  final FlowingLightSpec? outgoingSpec;
  final FlowingLightSpec? spec;

  _Frames withCurrent(ui.Image image, FlowingLightSpec composedWith) {
    return _Frames(
      current: image,
      outgoing: outgoing,
      outgoingSpec: outgoingSpec ?? spec,
      spec: composedWith,
    );
  }

  _Frames withoutOutgoing() => _Frames(current: current, spec: spec);
}

class _FlowingLightPainter extends CustomPainter {
  _FlowingLightPainter({required this.frames, required this.fade})
    : super(repaint: Listenable.merge([frames, fade]));

  final ValueListenable<_Frames> frames;
  final Animation<double> fade;

  @override
  void paint(Canvas canvas, Size size) {
    final bundle = frames.value;
    final outgoing = bundle.outgoing;
    final outgoingSpec = bundle.outgoingSpec ?? bundle.spec;
    if (outgoing != null && outgoingSpec != null) {
      paintFlowingLightFrame(canvas, size, outgoing, outgoingSpec, opacity: 1);
    }

    final current = bundle.current;
    final spec = bundle.spec;
    if (current == null || spec == null) return;
    paintFlowingLightFrame(
      canvas,
      size,
      current,
      spec,
      opacity: outgoing == null ? 1 : fade.value,
    );
  }

  @override
  bool shouldRepaint(covariant _FlowingLightPainter oldDelegate) =>
      oldDelegate.frames != frames || oldDelegate.fade != fade;
}
