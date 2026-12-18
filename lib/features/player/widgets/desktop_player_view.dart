import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/settings_store.dart';
import '../../shell/player_transition.dart';
import '../../shell/widgets/desktop_bottom_player_bar.dart';
import '../../shell/widgets/desktop_floating_player_capsule.dart';
import '../../shell/widgets/desktop_window_visibility.dart';
import '../player_controller.dart';
import 'desktop_disc_rhythm_waves.dart';
import 'desktop_interactive_disc.dart';
import 'desktop_player_controls.dart';
import 'lyrics_panel.dart';
import 'spinning_cover_art.dart';
import 'track_change_switcher.dart';

const double _kDesktopStageAnchor = 0.50;
const SpringDescription _kLyricsToggleSpring = SpringDescription(
  mass: 1,
  stiffness: 190,
  damping: 22,
);
const Duration _kLyricsHideDuration = Duration(milliseconds: 220);
const Duration _kLyricsShowDuration = Duration(milliseconds: 620);

/// Immersive desktop player stage:
/// - Default: vinyl disc (or rounded square cover) centered horizontally at
///   25% of the window and vertically on [_kDesktopStageAnchor], with synced
///   karaoke lyrics occupying the right half.
/// - Clicking the disc smoothly hides the lyrics and glides the disc (and its
///   reflection) onto the 50% horizontal center with a subtle spring settle;
///   clicking again returns the disc to 25% before revealing the lyrics.
/// - Hovering the disc applies a smooth 3D perspective tilt, counter-parallax,
///   and soft specular highlight glare.
/// - Bottom: uses the selected desktop playback bar. The capsule remains the
///   default, while the optional full-width bar is mounted inline here when
///   this view owns the bottom controls.
class DesktopPlayerView extends ConsumerStatefulWidget {
  const DesktopPlayerView({
    super.key,
    required this.onDismissRequested,
    this.onToggleQueue,
    this.showBottomCapsule = true,
    this.progress = const AlwaysStoppedAnimation<double>(1),
    this.lyricsProgress,
  });

  final void Function([String? target]) onDismissRequested;
  final VoidCallback? onToggleQueue;
  final bool showBottomCapsule;
  final Animation<double> progress;
  final Animation<double>? lyricsProgress;

  @override
  ConsumerState<DesktopPlayerView> createState() => _DesktopPlayerViewState();
}

class _DesktopPlayerViewState extends ConsumerState<DesktopPlayerView>
    with TickerProviderStateMixin {
  late final AnimationController _discSlideController;
  late final AnimationController _lyricsFadeController;
  final _discTransform = ValueNotifier<Matrix4>(Matrix4.identity());

  @override
  void initState() {
    super.initState();
    final initialHidden = ref.read(desktopPlayerHideLyricsProvider);
    _discSlideController = AnimationController.unbounded(
      vsync: this,
      value: initialHidden ? 1.0 : 0.0,
    );
    _lyricsFadeController = AnimationController(
      vsync: this,
      value: initialHidden ? 0.0 : 1.0,
    );
  }

  @override
  void dispose() {
    _discSlideController.dispose();
    _lyricsFadeController.dispose();
    _discTransform.dispose();
    super.dispose();
  }

  void _animateLyricsHidden(bool hidden) {
    final targetSlide = hidden ? 1.0 : 0.0;
    final targetFade = hidden ? 0.0 : 1.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _discSlideController.value = targetSlide;
      _lyricsFadeController.value = targetFade;
      return;
    }
    final velocity = _discSlideController.velocity;
    unawaited(
      _discSlideController.animateWith(
        SpringSimulation(
          _kLyricsToggleSpring,
          _discSlideController.value,
          targetSlide,
          velocity,
        ),
      ),
    );
    if (hidden) {
      unawaited(
        _lyricsFadeController.animateTo(
          targetFade,
          duration: _kLyricsHideDuration,
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      unawaited(
        _lyricsFadeController.animateTo(
          targetFade,
          duration: _kLyricsShowDuration,
          curve: Curves.linear,
        ),
      );
    }
  }

  void _toggleLyricsHidden() {
    final notifier = ref.read(desktopPlayerHideLyricsProvider.notifier);
    notifier.state = !notifier.state;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(desktopPlayerHideLyricsProvider, (previous, next) {
      if (previous != next) {
        _animateLyricsHidden(next);
      }
    });

    final track = ref.watch(playerControllerProvider.select((s) => s.track));
    final loading = ref.watch(
      playerControllerProvider.select((s) => s.loading),
    );
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final showTranslation = ref.watch(desktopPlayerShowTranslationProvider);
    final hideLyrics = ref.watch(desktopPlayerHideLyricsProvider);
    final docked = ref.watch(
      settingsProvider.select(
        (s) => s.navigationMode == AppNavigationMode.native,
      ),
    );

    return Stack(
      key: const ValueKey('desktop-player-view'),
      fit: StackFit.expand,
      children: [
        Padding(
          padding: EdgeInsets.only(
            top: docked ? 40 : 48,
            bottom: docked ? kDesktopBottomPlayerBarHeight : 104,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stageWidth = constraints.maxWidth;
              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: prism.ContextMenuArea(
                      useRootNavigator: true,
                      itemsBuilder: (menuContext) =>
                          buildDesktopPlayerMenuItems(
                            context: menuContext,
                            ref: ref,
                          ),
                      child: RepaintBoundary(
                        child: _DesktopVinylStage(
                          track: track,
                          loading: loading,
                          square: square,
                          progress: widget.progress,
                          slideProgress: _discSlideController,
                          discTransform: _discTransform,
                          lyricsHidden: hideLyrics,
                          onToggleLyrics: _toggleLyricsHidden,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    // Keep the lyric column visually lighter than the vinyl
                    // stage. The max width prevents a wide monitor from
                    // turning the right half into an oversized text canvas.
                    left: stageWidth * 0.5 + 8,
                    right: 52,
                    top: 24,
                    bottom: 38,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: AnimatedBuilder(
                          animation: Listenable.merge([
                            widget.lyricsProgress ?? widget.progress,
                            _lyricsFadeController,
                          ]),
                          child: KeyedSubtree(
                            key: const ValueKey('desktop-player-lyrics'),
                            child: LyricsPanel(
                              horizontalPadding: 16,
                              scrollAnchor: _kDesktopStageAnchor,
                              centerFirstLine: true,
                              showTranslationOverride: showTranslation,
                              showTranslationToggle: false,
                            ),
                          ),
                          builder: (context, child) {
                            final staged = widget.lyricsProgress;
                            final double stageOpacity;
                            final double stageOffsetY;
                            if (staged != null) {
                              final t = staged.value.clamp(0.0, 1.0);
                              stageOpacity = PlayerMotion.interval(
                                t,
                                0.0,
                                0.78,
                              );
                              final travel =
                                  staged.status == AnimationStatus.reverse
                                  ? 14.0
                                  : 64.0;
                              stageOffsetY = (1 - t) * travel;
                            } else {
                              final t = PlayerMotion.interval(
                                widget.progress.value,
                                0.26,
                                0.88,
                              );
                              stageOpacity = t;
                              stageOffsetY = (1 - t) * 18.0;
                            }

                            final fadeValue = _lyricsFadeController.value.clamp(
                              0.0,
                              1.0,
                            );
                            final hiding =
                                _lyricsFadeController.status ==
                                AnimationStatus.reverse;
                            final double toggleOpacity;
                            final double toggleOffsetX;
                            if (hiding) {
                              toggleOpacity = fadeValue;
                              toggleOffsetX = (1 - fadeValue) * 22.0;
                            } else {
                              final reveal = PlayerMotion.interval(
                                fadeValue,
                                0.44,
                                1.0,
                              );
                              final eased = Curves.easeOutCubic.transform(
                                reveal,
                              );
                              toggleOpacity = eased;
                              toggleOffsetX = (1 - eased) * 18.0;
                            }

                            final combinedOpacity =
                                (stageOpacity * toggleOpacity).clamp(0.0, 1.0);
                            // Keep IgnorePointer + Opacity + Transform
                            // permanently mounted so the lyric scroll state
                            // survives the reveal and hide animations.
                            return IgnorePointer(
                              ignoring: combinedOpacity <= 0.01,
                              child: Opacity(
                                key: const ValueKey(
                                  'desktop-player-lyrics-opacity',
                                ),
                                opacity: combinedOpacity,
                                child: Transform.translate(
                                  offset: Offset(toggleOffsetX, stageOffsetY),
                                  child: child,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        if (!docked)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: kDesktopBottomWaveHeight,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: widget.progress,
                builder: (context, _) {
                  if (widget.progress.value < 1 ||
                      !DesktopWindowVisibility.of(context)) {
                    return const SizedBox.shrink();
                  }
                  return const RepaintBoundary(
                    child: DesktopBottomSpectrum(
                      waveformKey: ValueKey('desktop-capsule-player-waveform'),
                    ),
                  );
                },
              ),
            ),
          ),
        if (widget.showBottomCapsule)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Padding(
              padding: EdgeInsets.only(bottom: docked ? 0 : 24),
              child: Center(
                child: DesktopFloatingPlayerCapsule(
                  docked: docked,
                  inFullPlayer: true,
                  onOpenPlayer: () {},
                  onDismissPlayer: () => widget.onDismissRequested(),
                  onToggleQueue: widget.onToggleQueue,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DesktopVinylStage extends StatelessWidget {
  const _DesktopVinylStage({
    required this.track,
    required this.loading,
    required this.square,
    required this.progress,
    required this.slideProgress,
    required this.discTransform,
    required this.lyricsHidden,
    required this.onToggleLyrics,
  });

  final PlayerTrack? track;
  final bool loading;
  final bool square;
  final Animation<double> progress;
  final Animation<double> slideProgress;
  final ValueNotifier<Matrix4> discTransform;
  final bool lyricsHidden;
  final VoidCallback onToggleLyrics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stageWidth = constraints.maxWidth;
        final stageHeight = constraints.maxHeight;
        final colWidth = stageWidth * 0.5;
        final discSize = math
            .min(colWidth * 0.52, stageHeight * 0.58)
            .clamp(220.0, 480.0);
        final discTop = (stageHeight * _kDesktopStageAnchor - discSize / 2)
            .clamp(0.0, math.max(0.0, stageHeight - discSize))
            .toDouble();
        final trackKey = track?.id ?? 'empty';
        // Shadows are rendered by DesktopInteractiveDisc so they track the 3D
        // tilt angle cleanly without doubling up.
        final discFace = TrackChangeSwitcher(
          transitionKey: 'desktop-stage-disc:$trackKey',
          alignment: Alignment.center,
          incomingOffset: const Offset(0, 0.14),
          // The incoming record starts oversized and rises from below. The
          // outgoing record keeps its first frame at rest, then eases upward
          // while settling to 80% before its fade completes.
          scaleBegin: 1.5,
          outgoingScaleEnd: 0.8,
          expand: true,
          duration: const Duration(milliseconds: 300),
          child: _buildDisc(discSize, animateRings: true),
        );
        // Apply the isotropic blur inside SpinningCoverArt's cached artwork
        // boundary so rotating frames never rerun a 332x332 Gaussian blur pass.
        final reflectionDisc = TrackChangeSwitcher(
          transitionKey: 'desktop-stage-disc-reflection:$trackKey',
          alignment: Alignment.topCenter,
          incomingOffset: const Offset(0, 0.14),
          scaleBegin: 1.5,
          outgoingScaleEnd: 0.8,
          expand: true,
          duration: const Duration(milliseconds: 300),
          child: _buildDisc(discSize, blurSigma: 0.8, animateRings: false),
        );
        const reflectionGap = 2.0;
        final reflectionHeight = (discSize * 0.62).floorToDouble();

        final reflectionContent = IgnorePointer(
          child: RepaintBoundary(
            child: ValueListenableBuilder<Matrix4>(
              valueListenable: discTransform,
              child: _StageReflectionVisibility(
                progress: progress,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.28, 0.62, 0.88, 1.0],
                    colors: [
                      Color(0x5CFFFFFF),
                      Color(0x30FFFFFF),
                      Color(0x0EFFFFFF),
                      Color(0x00FFFFFF),
                      Color(0x00FFFFFF),
                    ],
                  ).createShader(bounds),
                  // Inset the inner clip from the bottom edge of the
                  // ShaderMask layer while the gradient reaches 0 by stop
                  // 0.88, so fractional-DPI rounding can never leave an
                  // unmasked 1px row.
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minWidth: discSize,
                        maxWidth: discSize,
                        minHeight: discSize,
                        maxHeight: discSize,
                        child: Transform.flip(
                          flipY: true,
                          child: reflectionDisc,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              builder: (context, transform, child) {
                // Follow the projected lower rim, including its vertical travel
                // as the disc tilts or is pressed.
                final rim = Offset(0, discSize / 2);
                return Transform.translate(
                  offset: MatrixUtils.transformPoint(transform, rim) - rim,
                  child: child,
                );
              },
            ),
          ),
        );

        const discHoverPadding = 18.0;
        final discContent = DesktopInteractiveDisc(
          size: discSize,
          hoverPadding: discHoverPadding,
          square: square,
          transformNotifier: discTransform,
          tooltip: lyricsHidden ? '显示歌词' : '隐藏歌词',
          onTap: onToggleLyrics,
          discWrapper: (disc) => PlayerCoverAnchor(
            expanded: true,
            child: AnimatedBuilder(
              animation: progress,
              child: disc,
              builder: (context, child) {
                final t = PlayerMotion.interval(progress.value, 0.22, 0.82);
                return Opacity(opacity: t, child: child);
              },
            ),
          ),
          child: KeyedSubtree(
            key: const ValueKey('desktop-player-disc'),
            child: discFace,
          ),
        );

        return AnimatedBuilder(
          animation: slideProgress,
          builder: (context, _) {
            final centerFactor = 0.25 + 0.25 * slideProgress.value;
            final discLeft = stageWidth * centerFactor - discSize / 2;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: discLeft - 8,
                  top: discTop + discSize + reflectionGap,
                  width: discSize + 16,
                  height: reflectionHeight,
                  child: reflectionContent,
                ),
                Positioned(
                  left: discLeft - discHoverPadding,
                  top: discTop - discHoverPadding,
                  width: discSize + discHoverPadding * 2,
                  height: discSize + discHoverPadding * 2,
                  child: discContent,
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDisc(
    double discSize, {
    double blurSigma = 0,
    required bool animateRings,
  }) {
    final current = track;
    if (square) {
      return SizedBox.square(
        dimension: discSize,
        child: current == null
            ? _EmptyDisc(size: discSize, square: true, loading: loading)
            : SpinningCoverArt(
                track: current,
                size: discSize,
                blurSigma: blurSigma,
                animateArtwork: false,
                placeholder: _EmptyDisc(
                  size: discSize,
                  square: true,
                  loading: loading,
                ),
                boxShadow: const [],
              ),
      );
    }

    final innerCoverSize = discSize * 0.65;
    final innerCover = Center(
      child: ClipOval(
        child: SizedBox.square(
          dimension: innerCoverSize,
          child: current == null
              ? _EmptyDisc(
                  size: innerCoverSize,
                  square: false,
                  loading: loading,
                )
              : SpinningCoverArt(
                  track: current,
                  size: innerCoverSize,
                  blurSigma: blurSigma,
                  animateArtwork: false,
                  placeholder: _EmptyDisc(
                    size: innerCoverSize,
                    square: false,
                    loading: loading,
                  ),
                ),
        ),
      ),
    );
    return Container(
      width: discSize,
      height: discSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          colors: [
            Color(0xFF141416),
            Color(0xFF101012),
            Color(0xFF070709),
            Color(0xFF040406),
          ],
          stops: [0.64, 0.78, 0.90, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.06),
          width: 1.0,
        ),
      ),
      child: animateRings
          ? DesktopDiscRhythmWaves(revealProgress: progress, child: innerCover)
          : CustomPaint(
              painter: const DesktopVinylGroovesPainter(innerRatio: 0.65),
              child: innerCover,
            ),
    );
  }
}

class _StageReflectionVisibility extends StatelessWidget {
  const _StageReflectionVisibility({
    required this.progress,
    required this.child,
  });

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final transition = PlayerTransitionScope.maybeOf(context);
    if (transition != null) {
      return AnimatedBuilder(
        animation: transition,
        child: child,
        builder: (context, child) =>
            Opacity(opacity: transition.flying ? 0 : 1, child: child),
      );
    }
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) {
        final t = PlayerMotion.interval(progress.value, 0.22, 0.82);
        return Opacity(opacity: t, child: child);
      },
    );
  }
}

class _EmptyDisc extends StatelessWidget {
  const _EmptyDisc({
    required this.size,
    required this.square,
    required this.loading,
  });

  final double size;
  final bool square;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square
            ? BorderRadius.circular(size * kSquareCoverRadiusFactor)
            : null,
      ),
      alignment: Alignment.center,
      child: loading
          ? const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white70,
              ),
            )
          : const Icon(Icons.album_rounded, size: 56, color: Colors.white38),
    );
  }
}
