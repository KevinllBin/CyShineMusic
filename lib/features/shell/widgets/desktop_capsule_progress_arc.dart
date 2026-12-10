import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/player_controller.dart';
import '../../player/widgets/desktop_player_controls.dart';

/// Progress that follows the capsule's upper outline from the left arc centre
/// to the right arc centre, with a hover pointer, seek tooltip and drag-seek.
class DesktopCapsuleArcScrubber extends ConsumerStatefulWidget {
  const DesktopCapsuleArcScrubber({
    super.key,
    required this.darkChrome,
    required this.capsuleHovered,
    required this.dragFraction,
    required this.onDragChanged,
    required this.onSeek,
  });

  final bool darkChrome;
  final bool capsuleHovered;
  final double? dragFraction;
  final ValueChanged<double?> onDragChanged;
  final void Function(double fraction, Duration duration) onSeek;

  @override
  ConsumerState<DesktopCapsuleArcScrubber> createState() =>
      _DesktopCapsuleArcScrubberState();
}

class _DesktopCapsuleArcScrubberState
    extends ConsumerState<DesktopCapsuleArcScrubber> {
  double? _hoverFraction;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(
      playerControllerProvider.select((s) => s.position),
    );
    final duration = ref.watch(
      playerControllerProvider.select((s) => s.duration),
    );
    final scheme = Theme.of(context).colorScheme;
    final liveFraction = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final progressFraction = widget.dragFraction ?? liveFraction;
    final pointerFraction = widget.dragFraction ?? _hoverFraction;
    final showPointer = pointerFraction != null && duration > Duration.zero;
    final fillColor = widget.darkChrome
        ? Colors.white.withValues(alpha: showPointer ? 0.86 : 0.45)
        : scheme.primary.withValues(alpha: showPointer ? 0.92 : 0.65);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        double fractionForDx(double dx) =>
            width > 0 ? (dx / width).clamp(0.0, 1.0) : 0.0;
        final pointerPoint = showPointer
            ? _capsuleArcPoint(pointerFraction, width, height)
            : Offset.zero;
        final tooltipTime = showPointer
            ? formatDesktopPlayerTime(
                Duration(
                  milliseconds: (duration.inMilliseconds * pointerFraction)
                      .round(),
                ),
              )
            : '';

        return Stack(
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: CustomPaint(
                size: Size(width, height),
                painter: _CapsuleArcPainter(
                  progress: progressFraction,
                  darkChrome: widget.darkChrome,
                  hovered: widget.capsuleHovered || showPointer,
                  fillColor: fillColor,
                  trackColor: widget.darkChrome
                      ? Colors.white.withValues(alpha: 0.14)
                      : scheme.outlineVariant.withValues(alpha: 0.32),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: -8,
              height: 22,
              child: MouseRegion(
                cursor: duration > Duration.zero
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                onHover: (e) => setState(
                  () => _hoverFraction = fractionForDx(e.localPosition.dx),
                ),
                onExit: (_) => setState(() => _hoverFraction = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapDown: (d) => widget.onSeek(
                    fractionForDx(d.localPosition.dx),
                    duration,
                  ),
                  onHorizontalDragStart: (d) =>
                      widget.onDragChanged(fractionForDx(d.localPosition.dx)),
                  onHorizontalDragUpdate: (d) =>
                      widget.onDragChanged(fractionForDx(d.localPosition.dx)),
                  onHorizontalDragEnd: (_) {
                    final target = widget.dragFraction;
                    widget.onDragChanged(null);
                    if (target != null) widget.onSeek(target, duration);
                  },
                  onHorizontalDragCancel: () => widget.onDragChanged(null),
                ),
              ),
            ),
            if (showPointer) ...[
              Positioned(
                left: pointerPoint.dx - 3.5,
                top: pointerPoint.dy - 3.5,
                child: IgnorePointer(
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.darkChrome ? Colors.white : scheme.primary,
                      boxShadow: [
                        BoxShadow(
                          color:
                              (widget.darkChrome
                                      ? Colors.white
                                      : scheme.primary)
                                  .withValues(alpha: 0.65),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: (pointerPoint.dx - 24).clamp(
                  0.0,
                  math.max(0.0, width - 48),
                ),
                top: pointerPoint.dy - 30,
                child: IgnorePointer(
                  child: Container(
                    key: const ValueKey('desktop-capsule-seek-tooltip'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      tooltipTime,
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.15,
                        fontWeight: FontWeight.w500,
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

Path _capsuleArcPath(Size size) {
  const inset = 0.75;
  final radius = (size.height / 2) - inset;
  final rightCenterX = math.max(radius + inset, size.width - radius - inset);
  return Path()
    ..addArc(
      Rect.fromCircle(
        center: Offset(radius + inset, size.height / 2),
        radius: radius,
      ),
      math.pi,
      math.pi / 2,
    )
    ..lineTo(rightCenterX, inset)
    ..arcTo(
      Rect.fromCircle(
        center: Offset(rightCenterX, size.height / 2),
        radius: radius,
      ),
      -math.pi / 2,
      math.pi / 2,
      false,
    );
}

Offset _capsuleArcPoint(double fraction, double width, double height) {
  final path = _capsuleArcPath(Size(width, height));
  final metric = path.computeMetrics().first;
  return metric
          .getTangentForOffset(metric.length * fraction.clamp(0.0, 1.0))
          ?.position ??
      Offset.zero;
}

class _CapsuleArcPainter extends CustomPainter {
  const _CapsuleArcPainter({
    required this.progress,
    required this.darkChrome,
    required this.hovered,
    required this.fillColor,
    required this.trackColor,
  });

  final double progress;
  final bool darkChrome;
  final bool hovered;
  final Color fillColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= size.height) return;
    if (progress <= 0) return;
    final path = _capsuleArcPath(size);
    final metric = path.computeMetrics().first;
    final active = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = hovered ? 1.8 : 1.2
      ..color = fillColor;
    canvas.drawPath(
      metric.extractPath(0, metric.length * progress.clamp(0.0, 1.0)),
      active,
    );
  }

  @override
  bool shouldRepaint(covariant _CapsuleArcPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      darkChrome != oldDelegate.darkChrome ||
      hovered != oldDelegate.hovered ||
      fillColor != oldDelegate.fillColor ||
      trackColor != oldDelegate.trackColor;
}
