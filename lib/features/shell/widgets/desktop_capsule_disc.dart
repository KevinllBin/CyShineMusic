import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../player/player_controller.dart';
import '../../player/widgets/spinning_cover_art.dart';
import '../player_transition.dart';
import 'desktop_window_visibility.dart';
import 'periodic_turns_animation.dart';

// The cover is pressed onto the centre label of the record, matching the
// proportion of the large vinyl on the desktop player stage.
const double _kLabelFactor = 0.65;

// Groove ring: a hard dark rim that lifts slightly towards the label.
const _kVinylGradient = RadialGradient(
  colors: [Color(0xFF2E2E31), Color(0xFF1B1B1D), Color(0xFF060607)],
  stops: [0.64, 0.92, 1.0],
);

// Mirror opacity measured down from the disc's lower edge.
const _kReflectionMask = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  stops: [0.0, 0.3, 0.65, 1.0],
  colors: [
    Color(0x38FFFFFF),
    Color(0x24FFFFFF),
    Color(0x0CFFFFFF),
    Color(0x00FFFFFF),
  ],
);

/// Capsule artwork: a small record (or the square cover when square covers
/// are enabled) with a faded mirror image hanging below its lower edge.
///
/// The reflection is painted outside the widget's own [size] box so it can run
/// across the capsule outline onto the page, the same way a cover reflection
/// sits on a glossy shelf. Disc and mirror share one rotation, so the mirror
/// always turns in the opposite direction like a real reflection.
class DesktopCapsuleDisc extends ConsumerStatefulWidget {
  const DesktopCapsuleDisc({
    super.key,
    required this.track,
    required this.size,
    this.squareCornerRadius,
    this.reflectionHeight = 24,
    this.faceOpacity = 1.0,
    this.faceScale = 1.0,
    this.reflectionOpacity = 1.0,
  });

  final PlayerTrack? track;
  final double size;
  final double? squareCornerRadius;
  final double reflectionHeight;
  final double faceOpacity;
  final double faceScale;
  final double reflectionOpacity;

  @override
  ConsumerState<DesktopCapsuleDisc> createState() => _DesktopCapsuleDiscState();
}

class _DesktopCapsuleDiscState extends ConsumerState<DesktopCapsuleDisc> {
  late final PeriodicTurnsAnimation _turns;
  bool _sharedRotation = false;
  bool _windowVisible = true;
  bool _disableAnimations = false;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  bool _tickerModeEnabled = true;

  @override
  void initState() {
    super.initState();
    _turns = PeriodicTurnsAnimation(period: const Duration(seconds: 24));
    _syncRotation();
    ref.listenManual(
      playerControllerProvider.select((s) => s.playing),
      (_, _) => _syncRotation(),
    );
    ref.listenManual(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
      (_, _) => _syncRotation(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sharedRotation = PlayerTransitionScope.maybeOf(context) != null;
    _windowVisible = DesktopWindowVisibility.of(context);
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    final nextTickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(_tickerModeNotifier, nextTickerMode)) {
      _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
      _tickerModeNotifier = nextTickerMode;
      nextTickerMode.addListener(_handleTickerModeChanged);
    }
    _tickerModeEnabled = nextTickerMode.value.enabled;
    _syncRotation();
  }

  void _handleTickerModeChanged() {
    final enabled = _tickerModeNotifier?.value.enabled ?? true;
    if (_tickerModeEnabled == enabled) return;
    _tickerModeEnabled = enabled;
    _syncRotation();
  }

  void _syncRotation() {
    final rotate =
        !_sharedRotation &&
        _windowVisible &&
        _tickerModeEnabled &&
        !_disableAnimations &&
        ref.read(playerControllerProvider).playing &&
        !ref.read(settingsProvider).squareAlbumCoverEnabled;
    _turns.sync(active: rotate, interval: const Duration(milliseconds: 50));
  }

  @override
  void dispose() {
    _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
    _turns.dispose();
    super.dispose();
  }

  Widget _artwork(double size, {required bool square}) {
    final track = widget.track;
    final placeholder = _DiscPlaceholder(size: size, square: square);
    if (track == null) return placeholder;
    return PlayerArtworkImage(
      // Same normalisation as SpinningCoverArt so both share a cache entry.
      url: CoverImageSource.normalizeUrl(track.coverUrl, size: 700),
      bytes: track.coverBytes,
      placeholder: placeholder,
    );
  }

  Widget _face({
    required bool square,
    required Animation<double> turns,
    double blurSigma = 0,
  }) {
    final size = widget.size;
    Widget maybeBlur(Widget child) {
      if (blurSigma <= 0) return child;
      // An isotropic Gaussian blur commutes with rotation and vertical flip, so
      // applying it inside RotationTransition + RepaintBoundary lets the raster
      // cache blur the static artwork once per track instead of every frame.
      return RepaintBoundary(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: blurSigma,
            sigmaY: blurSigma,
            tileMode: TileMode.decal,
          ),
          child: child,
        ),
      );
    }

    if (square) {
      final cornerRadius =
          widget.squareCornerRadius ?? (size * kSquareCoverRadiusFactor);
      return ClipRRect(
        borderRadius: BorderRadius.circular(cornerRadius),
        child: SizedBox.square(
          dimension: size,
          child: maybeBlur(_artwork(size, square: true)),
        ),
      );
    }
    final label = size * _kLabelFactor;
    return DecoratedBox(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: _kVinylGradient,
      ),
      child: Center(
        child: RotationTransition(
          turns: turns,
          child: ClipOval(
            child: SizedBox.square(
              dimension: label,
              child: RepaintBoundary(
                child: maybeBlur(_artwork(label, square: false)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final size = widget.size;
    final turns =
        PlayerTransitionScope.maybeOf(context)?.rotation ?? _turns.animation;
    final face = _face(square: square, turns: turns);
    final reflectionFace = _face(square: square, turns: turns, blurSigma: 0.8);
    final faceOpacity = widget.faceOpacity.clamp(0.0, 1.0);
    final reflectionOpacity = widget.reflectionOpacity.clamp(0.0, 1.0);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Opacity(
                opacity: faceOpacity,
                child: Transform.scale(scale: widget.faceScale, child: face),
              ),
            ),
            if (reflectionOpacity > 0)
              Positioned(
                left: 0,
                top: size,
                width: size,
                height: widget.reflectionHeight,
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: Opacity(
                      opacity: reflectionOpacity,
                      child: ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: _kReflectionMask.createShader,
                        // Stop the clip short of the mask's lower edge so
                        // fractional DPI rounding never leaves an unmasked row
                        // of the mirror.
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              minWidth: size,
                              maxWidth: size,
                              minHeight: size,
                              maxHeight: size,
                              child: Transform.flip(
                                flipY: true,
                                child: reflectionFace,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DiscPlaceholder extends StatelessWidget {
  const _DiscPlaceholder({required this.size, required this.square});

  final double size;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      color: square ? scheme.surfaceContainerHighest : const Color(0xFF3A3A3E),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: size * 0.5,
        color: square
            ? scheme.onSurfaceVariant.withValues(alpha: 0.6)
            : Colors.white54,
      ),
    );
  }
}
