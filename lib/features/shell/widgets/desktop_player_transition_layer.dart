import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../player/player_controller.dart';
import '../../player/player_page.dart';
import '../../player/widgets/desktop_disc_rhythm_waves.dart';
import '../../player/widgets/spinning_cover_art.dart';
import '../player_transition.dart';
import 'desktop_title_bar.dart';
import 'player_surface_clipper.dart';

const double _kVinylLabelFactor = 0.65;
const double _kDepthMaxScaleDelta = 0.015;
const double _kReflectionGap = 2.0;
const double _kReflectionHeightFactor = 0.62;

const _kFlyingReflectionMask = LinearGradient(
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
);

/// Desktop-tuned morphing geometry:
/// - [surface] expands symmetrically from the floating capsule into the full
///   window while tightening its corner radius quickly (`pow(1 - p, 1.85)`) so
///   the emerging canvas reads as a sleek desktop card rather than a puffy pill.
/// - [cover] keeps the vinyl disc rising and scaling in lockstep with the
///   expanding card along a subtle organic arc instead of lagging behind it.
abstract final class DesktopPlayerMotion {
  static RRect surface(Rect start, Size viewport, double progress) {
    final p = progress.clamp(0.0, 1.0);
    final end = Offset.zero & viewport;
    final rect = Rect.lerp(start, end, p)!;
    // A docked player fills the bottom edge and has square corners.
    if (p >= 1 ||
        start.isEmpty ||
        viewport.isEmpty ||
        start.width >= viewport.width - 0.5) {
      return RRect.fromRectAndRadius(rect, Radius.zero);
    }
    final startRadius = start.shortestSide / 2;
    final radius = startRadius * math.pow(1 - p, 1.85).toDouble();
    return RRect.fromRectAndRadius(rect, Radius.circular(radius)).scaleRadii();
  }

  static Rect cover(Rect start, Rect end, double progress) {
    final p = progress.clamp(0.0, 1.0);
    final horizontal = 1 - math.pow(1 - p, 1.45).toDouble();
    final vertical = math.pow(p, 1.08).toDouble();
    final sizeT = math.pow(p, 1.15).toDouble();
    return Rect.fromCenter(
      center: Offset(
        start.center.dx + (end.center.dx - start.center.dx) * horizontal,
        start.center.dy + (end.center.dy - start.center.dy) * vertical,
      ),
      width: start.width + (end.width - start.width) * sizeT,
      height: start.height + (end.height - start.height) * sizeT,
    );
  }
}

/// Subtle push-back micro-scale applied to the desktop shell's content canvas
/// while the player blooms out of the bottom capsule, reinforcing foreground /
/// background depth without disturbing the frameless title bar or Mica sidebar.
class DesktopShellDepthContent extends StatelessWidget {
  const DesktopShellDepthContent({
    super.key,
    required this.progress,
    required this.child,
  });

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) {
        final p = progress.value;
        final depth = p <= 0 ? 0.0 : PlayerMotion.interval(p, 0.0, 0.85);
        // Keep Transform.scale permanently in the tree so toggling between 1.0
        // and <1.0 never reparents or resets stateful page content below.
        return Transform.scale(
          scale: 1.0 - _kDepthMaxScaleDelta * depth,
          alignment: Alignment.center,
          child: child,
        );
      },
    );
  }
}

/// Ultra-light depth scrim placed between the desktop shell workspace and the
/// expanding player portal so the light workspace stays airy while gaining
/// foreground/background separation.
class DesktopShellDepthScrim extends StatelessWidget {
  const DesktopShellDepthScrim({
    super.key,
    required this.progress,
    required this.dark,
  });

  final Animation<double> progress;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      key: const ValueKey('desktop-shell-depth-scrim'),
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: progress,
          builder: (context, _) {
            final p = progress.value;
            if (p <= 0) return const SizedBox.shrink();
            final depth = PlayerMotion.interval(p, 0.0, 0.72);
            final maxAlpha = dark ? 0.16 : 0.05;
            return ColoredBox(
              color: Colors.black.withValues(alpha: maxAlpha * depth),
            );
          },
        ),
      ),
    );
  }
}

/// Capsule-to-window morphing player layer for the desktop shell.
///
/// Expands cleanly from the exact outline of the bottom floating capsule into
/// the full window with sleek tightening corners, keeps the frameless caption
/// bar pinned at `top: 0`, and softly melts back into the capsule pill during
/// the closing tail.
class DesktopPlayerSurfaceOverlay extends StatelessWidget {
  const DesktopPlayerSurfaceOverlay({
    super.key,
    required this.mounted,
    required this.transition,
    required this.lyricsProgress,
    required this.isPlayer,
    required this.settlingClosed,
    required this.returnLocation,
    required this.titleBarHeight,
    required this.capsuleFillColor,
    required this.onDismissRequested,
  });

  final bool mounted;
  final PlayerTransition transition;
  final Animation<double> lyricsProgress;
  final bool isPlayer;
  final bool settlingClosed;
  final String returnLocation;
  final double titleBarHeight;
  final Color capsuleFillColor;
  final void Function([String? target]) onDismissRequested;

  @override
  Widget build(BuildContext context) {
    if (!mounted) {
      return const Positioned(
        key: ValueKey('desktop-shell-player'),
        left: 0,
        top: 0,
        width: 0,
        height: 0,
        child: SizedBox.shrink(),
      );
    }
    return Positioned.fill(
      key: const ValueKey('desktop-shell-player'),
      child: AnimatedBuilder(
        animation: transition,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PlayerPage(
              returnLocation: returnLocation,
              progress: transition.progress,
              lyricsProgress: lyricsProgress,
              active: isPlayer,
              desktop: true,
              showBottomCapsule: false,
              onDismissRequested: onDismissRequested,
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: DesktopTitleBar(
                height: titleBarHeight,
                foregroundColor: Colors.white.withValues(alpha: 0.85),
                leading: _PlayerCollapseButton(
                  progress: transition.progress,
                  onPressed: onDismissRequested,
                ),
              ),
            ),
          ],
        ),
        builder: (context, child) {
          final p = transition.progress.value;
          final visible = p > 0 || isPlayer;
          final interactive = visible && !settlingClosed;
          final surface = DesktopPlayerMotion.surface(
            transition.sourceSurface,
            transition.viewport,
            p,
          );
          // On open, ramp opacity immediately so the flowing-light canvas rises
          // crisply from the pill; on close, gently melt translucent over the
          // final 30% so the shrinking card dissolves seamlessly into the pill.
          final surfaceOpacity = !visible
              ? 0.0
              : settlingClosed
              ? PlayerMotion.interval(p, 0.0, 0.30)
              : PlayerMotion.interval(p, 0.0, 0.08);
          final rimOpacity = p > 0 && p < 1
              ? (1 - PlayerMotion.interval(p, 0.74, 0.96)) * surfaceOpacity
              : 0.0;
          return Offstage(
            offstage: !visible,
            child: IgnorePointer(
              ignoring: !interactive,
              child: ExcludeSemantics(
                excluding: !interactive,
                child: TickerMode(
                  enabled: visible,
                  child: Opacity(
                    opacity: surfaceOpacity,
                    child: CustomPaint(
                      painter: rimOpacity > 0
                          ? _DesktopSurfaceShadowPainter(
                              surface: surface,
                              opacity: rimOpacity,
                            )
                          : null,
                      foregroundPainter: rimOpacity > 0
                          ? _DesktopSurfaceRimPainter(
                              surface: surface,
                              opacity: rimOpacity,
                            )
                          : null,
                      child: ClipPath(
                        key: const ValueKey('desktop-player-surface-clip'),
                        clipBehavior: p >= 1 ? Clip.none : Clip.antiAlias,
                        clipper: PlayerSurfaceClipper(surface, null, 0),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: capsuleFillColor),
                            child!,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlayerCollapseButton extends StatelessWidget {
  const _PlayerCollapseButton({
    required this.progress,
    required this.onPressed,
  });

  final Animation<double> progress;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: progress,
      child: DesktopTitleBarButton(
        key: const ValueKey('desktop-player-collapse-button'),
        tooltip: '收起播放页 (Esc)',
        foregroundColor: Colors.white.withValues(alpha: 0.85),
        onPressed: onPressed,
        child: const DesktopTitleBarIcon(DesktopTitleBarGlyph.collapseDown),
      ),
      builder: (context, child) {
        final t = PlayerMotion.interval(progress.value, 0.55, 0.96);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, -4 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

class _DesktopSurfaceShadowPainter extends CustomPainter {
  const _DesktopSurfaceShadowPainter({
    required this.surface,
    required this.opacity,
  });

  final RRect surface;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0 || surface.isEmpty) return;
    final path = Path()..addRRect(surface);
    canvas.drawShadow(
      path,
      Colors.black.withValues(alpha: 0.22 * opacity),
      14,
      false,
    );
  }

  @override
  bool shouldRepaint(covariant _DesktopSurfaceShadowPainter oldDelegate) =>
      surface != oldDelegate.surface || opacity != oldDelegate.opacity;
}

class _DesktopSurfaceRimPainter extends CustomPainter {
  const _DesktopSurfaceRimPainter({
    required this.surface,
    required this.opacity,
  });

  final RRect surface;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0 || surface.isEmpty) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.14 * opacity);
    canvas.drawRRect(surface.deflate(0.5), paint);
  }

  @override
  bool shouldRepaint(covariant _DesktopSurfaceRimPainter oldDelegate) =>
      surface != oldDelegate.surface || opacity != oldDelegate.opacity;
}

/// Shared flying vinyl record / square cover **with its attached mirror
/// reflection**, rendered above both the morphing player layer and the
/// anchored bottom capsule during `0 < progress < 1`.
///
/// Because the reflection travels and scales inside the same transform as the
/// disc, the glossy mirror reflection morphs continuously between the capsule's
/// small reflection and the full stage's tall reflection with zero pop.
class DesktopPlayerSharedDiscLayer extends ConsumerWidget {
  const DesktopPlayerSharedDiscLayer({super.key, required this.transition});

  final PlayerTransition transition;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final track = ref.watch(playerControllerProvider.select((s) => s.track));
    final scheme = Theme.of(context).colorScheme;

    final artwork = RepaintBoundary(
      child: PlayerArtworkImage(
        url: CoverImageSource.normalizeUrl(track?.coverUrl, size: 700),
        bytes: track?.coverBytes,
        placeholder: ColoredBox(
          color: square
              ? scheme.surfaceContainerHighest
              : const Color(0xFF3A3A3E),
          child: Center(
            child: Icon(
              Icons.album_rounded,
              color: square ? scheme.onSurfaceVariant : Colors.white54,
            ),
          ),
        ),
      ),
    );

    final discFace = square
        ? artwork
        : DecoratedBox(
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
            child: CustomPaint(
              painter: const DesktopVinylGroovesPainter(
                innerRatio: _kVinylLabelFactor,
              ),
              child: Center(
                child: FractionallySizedBox(
                  widthFactor: _kVinylLabelFactor,
                  heightFactor: _kVinylLabelFactor,
                  child: RotationTransition(
                    turns: transition.rotation,
                    child: ClipOval(child: artwork),
                  ),
                ),
              ),
            ),
          );

    return Positioned.fill(
      key: const ValueKey('desktop-shell-shared-disc'),
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: AnimatedBuilder(
            animation: transition,
            child: discFace,
            builder: (context, child) {
              final mini = transition.miniCover;
              final destination = transition.fullCover;
              final p = transition.progress.value;
              final visible =
                  track != null &&
                  transition.flying &&
                  mini != null &&
                  destination != null &&
                  destination.width > 0;
              final flight = visible
                  ? DesktopPlayerMotion.cover(mini, destination, p)
                  : null;
              final artworkRect = destination ?? Rect.zero;
              final discSize = artworkRect.width;
              final reflectionHeight = (discSize * _kReflectionHeightFactor)
                  .floorToDouble();
              final shadowT = visible
                  ? PlayerMotion.interval(p, 0.12, 0.82)
                  : 0.0;
              final squareRadius = BorderRadius.circular(
                discSize * kSquareCoverRadiusFactor,
              );
              final clippedFace = square
                  ? ClipRRect(borderRadius: squareRadius, child: child)
                  : child!;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // Keep this image subscribed between flights so it retains
                  // the same ready artwork as the capsule and stage covers.
                  Positioned.fromRect(
                    rect: artworkRect,
                    child: Offstage(
                      offstage: !visible,
                      child: TickerMode(
                        enabled:
                            visible && TickerMode.valuesOf(context).enabled,
                        child: Transform.translate(
                          offset: visible
                              ? flight!.topLeft - artworkRect.topLeft
                              : Offset.zero,
                          child: Transform.scale(
                            scale: visible ? flight!.width / discSize : 1,
                            alignment: Alignment.topLeft,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                if (discSize > 0 && reflectionHeight > 0)
                                  Positioned(
                                    left: -8,
                                    top: discSize + _kReflectionGap,
                                    width: discSize + 16,
                                    height: reflectionHeight,
                                    child: ShaderMask(
                                      blendMode: BlendMode.dstIn,
                                      shaderCallback:
                                          _kFlyingReflectionMask.createShader,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 6,
                                        ),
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
                                                child: clippedFace,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                Positioned.fill(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: square
                                          ? BoxShape.rectangle
                                          : BoxShape.circle,
                                      borderRadius: square
                                          ? squareRadius
                                          : null,
                                      boxShadow: shadowT > 0
                                          ? [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: 0.34 * shadowT,
                                                ),
                                                blurRadius: 24,
                                                offset: const Offset(0, 8),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: RepaintBoundary(
                                      key: const ValueKey(
                                        'desktop-player-shared-disc',
                                      ),
                                      child: clippedFace,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
