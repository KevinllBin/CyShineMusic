import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/settings_store.dart';
import '../../shell/player_transition.dart';
import '../../shell/widgets/desktop_floating_player_capsule.dart';
import '../player_controller.dart';
import 'desktop_player_controls.dart';
import 'lyrics_panel.dart';
import 'spinning_cover_art.dart';

const double _kDesktopStageAnchor = 0.50;

/// Immersive desktop player stage:
/// - Left half: vinyl disc (or rounded square cover) centered horizontally at
///   25% of the window and vertically on [_kDesktopStageAnchor], with a tall,
///   crisp mirrored reflection hanging below without shifting the disc upward.
/// - Right half: full-height synced karaoke lyrics starting at the midline,
///   with the active line (including the very first line) anchored on the same
///   [_kDesktopStageAnchor] baseline as the disc center.
/// - Bottom: uses the single unified [DesktopFloatingPlayerCapsule] (mounted
///   once in [DesktopAppShell] when inside the shell, or inline when standalone).
class DesktopPlayerView extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerControllerProvider.select((s) => s.track));
    final loading = ref.watch(
      playerControllerProvider.select((s) => s.loading),
    );
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final showTranslation = ref.watch(desktopPlayerShowTranslationProvider);

    return Stack(
      key: const ValueKey('desktop-player-view'),
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 48, 0, 104),
          child: Row(
            children: [
              Expanded(
                flex: 1,
                child: prism.ContextMenuArea(
                  useRootNavigator: true,
                  itemsBuilder: (menuContext) => buildDesktopPlayerMenuItems(
                    context: menuContext,
                    ref: ref,
                  ),
                  child: _DesktopVinylStage(
                    track: track,
                    loading: loading,
                    square: square,
                    progress: progress,
                  ),
                ),
              ),
              Expanded(
                flex: 1,
                child: Padding(
                  padding: const EdgeInsets.only(right: 52),
                  child: AnimatedBuilder(
                    animation: lyricsProgress ?? progress,
                    child: KeyedSubtree(
                      key: const ValueKey('desktop-player-lyrics'),
                      child: LyricsPanel(
                        horizontalPadding: 12,
                        scrollAnchor: _kDesktopStageAnchor,
                        centerFirstLine: true,
                        showTranslationOverride: showTranslation,
                        showTranslationToggle: false,
                      ),
                    ),
                    builder: (context, child) {
                      final staged = lyricsProgress;
                      final double opacity;
                      final double offsetY;
                      if (staged != null) {
                        final t = staged.value.clamp(0.0, 1.0);
                        opacity = PlayerMotion.interval(t, 0.0, 0.78);
                        final travel = staged.status == AnimationStatus.reverse
                            ? 14.0
                            : 64.0;
                        offsetY = (1 - t) * travel;
                      } else {
                        final t = PlayerMotion.interval(
                          progress.value,
                          0.26,
                          0.88,
                        );
                        opacity = t;
                        offsetY = (1 - t) * 18.0;
                      }
                      // Keep IgnorePointer + Opacity + Transform permanently
                      // mounted with identical tree shape so reaching t == 1
                      // never destroys and remounts LyricsPanel / scroll state.
                      return IgnorePointer(
                        ignoring: opacity <= 0.01,
                        child: Opacity(
                          opacity: opacity,
                          child: Transform.translate(
                            offset: Offset(0, offsetY),
                            child: child,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showBottomCapsule)
          Positioned(
            left: 24,
            right: 24,
            bottom: 24,
            child: Center(
              child: DesktopFloatingPlayerCapsule(
                inFullPlayer: true,
                onOpenPlayer: () {},
                onDismissPlayer: () => onDismissRequested(),
                onToggleQueue: onToggleQueue,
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
  });

  final PlayerTrack? track;
  final bool loading;
  final bool square;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final colWidth = constraints.maxWidth;
        final stageHeight = constraints.maxHeight;
        final discSize = math
            .min(colWidth * 0.52, stageHeight * 0.58)
            .clamp(220.0, 460.0);
        final discLeft = (colWidth - discSize) / 2;
        final discTop = (stageHeight * _kDesktopStageAnchor - discSize / 2)
            .clamp(0.0, math.max(0.0, stageHeight - discSize))
            .toDouble();
        final disc = _buildDisc(discSize, includeShadow: true);
        // Use a shadow-free copy for the reflection so no outer BoxShadow gets
        // clipped into a dark rectangle beneath the circular vinyl disc.
        final reflectionDisc = _buildDisc(discSize, includeShadow: false);
        const reflectionGap = 2.0;
        final reflectionHeight = (discSize * 0.62).floorToDouble();

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: discLeft - 8,
              top: discTop + discSize + reflectionGap,
              width: discSize + 16,
              height: reflectionHeight,
              child: IgnorePointer(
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
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: 0.8,
                              sigmaY: 0.8,
                              tileMode: TileMode.decal,
                            ),
                            child: Transform.flip(
                              flipY: true,
                              child: reflectionDisc,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: discLeft,
              top: discTop,
              width: discSize,
              height: discSize,
              child: PlayerCoverAnchor(
                expanded: true,
                child: AnimatedBuilder(
                  animation: progress,
                  child: KeyedSubtree(
                    key: const ValueKey('desktop-player-disc'),
                    child: disc,
                  ),
                  builder: (context, child) {
                    final t = PlayerMotion.interval(progress.value, 0.22, 0.82);
                    return Opacity(opacity: t, child: child);
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDisc(double discSize, {required bool includeShadow}) {
    final current = track;
    if (square) {
      return SizedBox.square(
        dimension: discSize,
        child: current == null
            ? _EmptyDisc(size: discSize, square: true, loading: loading)
            : SpinningCoverArt(
                track: current,
                size: discSize,
                placeholder: _EmptyDisc(
                  size: discSize,
                  square: true,
                  loading: loading,
                ),
                boxShadow: includeShadow
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.34),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : const [],
              ),
      );
    }

    final innerCoverSize = discSize * 0.65;
    return Container(
      width: discSize,
      height: discSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          colors: [
            Color(0xFF0A0A0C),
            Color(0xFF141418),
            Color(0xFF09090B),
            Color(0xFF050507),
          ],
          stops: [0.62, 0.76, 0.90, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.05),
          width: 1.0,
        ),
        boxShadow: includeShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.34),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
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
                  placeholder: _EmptyDisc(
                    size: innerCoverSize,
                    square: false,
                    loading: loading,
                  ),
                ),
        ),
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
