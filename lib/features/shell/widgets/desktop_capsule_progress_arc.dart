import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/player_controller.dart';
import '../../player/widgets/desktop_player_controls.dart';
import 'desktop_window_visibility.dart';

const double _kArcInset = 0.75;
const double _kArcTopInnerSlop = 10.0;
const double _kArcCurveInnerSlop = 9.0;
const double _kArcEndYSlop = 6.0;
const int _kProgressBuckets = 1000;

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
    this.outerHitMargin = 0,
  });

  final bool darkChrome;
  final bool capsuleHovered;
  final double? dragFraction;
  final ValueChanged<double?> onDragChanged;
  final void Function(double fraction, Duration duration) onSeek;

  /// Extra hit-test margin surrounding the capsule's left, top and right edges
  /// so hovering or clicking just outside the curved outline still grabs the
  /// scrubber.
  final double outerHitMargin;

  @override
  ConsumerState<DesktopCapsuleArcScrubber> createState() =>
      _DesktopCapsuleArcScrubberState();
}

class _DesktopCapsuleArcScrubberState
    extends ConsumerState<DesktopCapsuleArcScrubber> {
  double? _hoverFraction;

  @override
  Widget build(BuildContext context) {
    final windowVisible = DesktopWindowVisibility.of(context);
    final Duration duration;
    final double liveFraction;
    if (windowVisible) {
      final snapshot = ref.watch(
        playerControllerProvider.select((s) {
          final durationMs = s.duration.inMilliseconds;
          final bucket = durationMs > 0
              ? ((s.position.inMilliseconds.clamp(0, durationMs) *
                        _kProgressBuckets) ~/
                    durationMs)
              : 0;
          return (duration: s.duration, bucket: bucket);
        }),
      );
      duration = snapshot.duration;
      liveFraction = duration.inMilliseconds > 0
          ? (snapshot.bucket / _kProgressBuckets).clamp(0.0, 1.0)
          : 0.0;
    } else {
      final current = ref.read(playerControllerProvider);
      duration = current.duration;
      liveFraction = duration.inMilliseconds > 0
          ? (current.position.inMilliseconds / duration.inMilliseconds).clamp(
              0.0,
              1.0,
            )
          : 0.0;
    }
    final scheme = Theme.of(context).colorScheme;
    final progressFraction = widget.dragFraction ?? liveFraction;
    final pointerFraction = widget.dragFraction ?? _hoverFraction;
    final canSeek = duration > Duration.zero;
    final showPointer = pointerFraction != null && canSeek;
    final fillColor = widget.darkChrome
        ? Colors.white.withValues(alpha: showPointer ? 0.86 : 0.45)
        : scheme.primary.withValues(alpha: showPointer ? 0.92 : 0.65);

    return LayoutBuilder(
      builder: (context, constraints) {
        final margin = widget.outerHitMargin;
        final width = math.max(0.0, constraints.maxWidth - margin * 2);
        final height = math.max(0.0, constraints.maxHeight - margin);
        final capsuleSize = Size(width, height);
        final capsuleOrigin = Offset(margin, margin);
        double fractionForLocal(Offset localPosition) =>
            _capsuleArcFractionForPoint(
              localPosition - capsuleOrigin,
              capsuleSize,
            );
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
            Positioned(
              left: margin,
              top: margin,
              width: width,
              height: height,
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: capsuleSize,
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
              ),
            ),
            Positioned.fill(
              child: _CapsuleArcHitRegion(
                capsuleOrigin: capsuleOrigin,
                capsuleSize: capsuleSize,
                outerSlop: math.max(margin, 8.0),
                enabled: canSeek,
                child: MouseRegion(
                  key: const ValueKey('desktop-capsule-arc-mouse-region'),
                  cursor: canSeek
                      ? SystemMouseCursors.click
                      : SystemMouseCursors.basic,
                  onHover: (e) => setState(
                    () => _hoverFraction = fractionForLocal(e.localPosition),
                  ),
                  onExit: (_) => setState(() => _hoverFraction = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => widget.onSeek(
                      fractionForLocal(d.localPosition),
                      duration,
                    ),
                    onPanStart: (d) => widget.onDragChanged(
                      fractionForLocal(d.localPosition),
                    ),
                    onPanUpdate: (d) => widget.onDragChanged(
                      fractionForLocal(d.localPosition),
                    ),
                    onPanEnd: (_) {
                      final target = widget.dragFraction;
                      widget.onDragChanged(null);
                      if (target != null) widget.onSeek(target, duration);
                    },
                    onPanCancel: () => widget.onDragChanged(null),
                  ),
                ),
              ),
            ),
            if (showPointer) ...[
              Positioned(
                left: margin + pointerPoint.dx - 3.5,
                top: margin + pointerPoint.dy - 3.5,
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
                left:
                    margin +
                    (pointerPoint.dx - 24).clamp(
                      0.0,
                      math.max(0.0, width - 48),
                    ),
                top: margin + pointerPoint.dy - 30,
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

class _CapsuleArcHitRegion extends SingleChildRenderObjectWidget {
  const _CapsuleArcHitRegion({
    required this.capsuleOrigin,
    required this.capsuleSize,
    required this.outerSlop,
    required this.enabled,
    required super.child,
  });

  final Offset capsuleOrigin;
  final Size capsuleSize;
  final double outerSlop;
  final bool enabled;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderCapsuleArcHitRegion(
      capsuleOrigin: capsuleOrigin,
      capsuleSize: capsuleSize,
      outerSlop: outerSlop,
      enabled: enabled,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCapsuleArcHitRegion renderObject,
  ) {
    renderObject
      ..capsuleOrigin = capsuleOrigin
      ..capsuleSize = capsuleSize
      ..outerSlop = outerSlop
      ..enabled = enabled;
  }
}

class _RenderCapsuleArcHitRegion extends RenderProxyBox {
  _RenderCapsuleArcHitRegion({
    required Offset capsuleOrigin,
    required Size capsuleSize,
    required double outerSlop,
    required bool enabled,
  }) : _capsuleOrigin = capsuleOrigin,
       _capsuleSize = capsuleSize,
       _outerSlop = outerSlop,
       _enabled = enabled;

  Offset _capsuleOrigin;
  Size _capsuleSize;
  double _outerSlop;
  bool _enabled;

  set capsuleOrigin(Offset value) => _capsuleOrigin = value;
  set capsuleSize(Size value) => _capsuleSize = value;
  set outerSlop(double value) => _outerSlop = value;
  set enabled(bool value) => _enabled = value;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_enabled) return false;
    if (!_isPointOnCapsuleArcHitBand(
      position - _capsuleOrigin,
      _capsuleSize,
      outerSlop: _outerSlop,
    )) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

bool _isPointOnCapsuleArcHitBand(
  Offset point,
  Size size, {
  required double outerSlop,
}) {
  if (size.width <= size.height) return false;
  final radius = (size.height / 2) - _kArcInset;
  final leftCenterX = radius + _kArcInset;
  final rightCenterX = math.max(leftCenterX, size.width - radius - _kArcInset);
  final centerY = size.height / 2;

  if (point.dx >= leftCenterX && point.dx <= rightCenterX) {
    return point.dy >= _kArcInset - outerSlop &&
        point.dy <= _kArcInset + _kArcTopInnerSlop;
  }
  if (point.dy > centerY + _kArcEndYSlop) return false;
  final arcCenter = point.dx < leftCenterX
      ? Offset(leftCenterX, centerY)
      : Offset(rightCenterX, centerY);
  final distance = (point - arcCenter).distance;
  return distance >= radius - _kArcCurveInnerSlop &&
      distance <= radius + outerSlop;
}

double _capsuleArcFractionForPoint(Offset point, Size size) {
  if (size.width <= size.height) {
    return size.width > 0 ? (point.dx / size.width).clamp(0.0, 1.0) : 0.0;
  }
  final radius = (size.height / 2) - _kArcInset;
  final leftCenterX = radius + _kArcInset;
  final rightCenterX = math.max(leftCenterX, size.width - radius - _kArcInset);
  final centerY = size.height / 2;
  final arcLength = (math.pi / 2) * radius;
  final straightLength = math.max(0.0, rightCenterX - leftCenterX);
  final totalLength = arcLength * 2 + straightLength;
  if (totalLength <= 0) return 0.0;

  if (point.dx < leftCenterX) {
    final dx = point.dx - leftCenterX;
    final dy = point.dy - centerY;
    final theta = math.atan2(-dy, -dx).clamp(0.0, math.pi / 2);
    return ((theta * radius) / totalLength).clamp(0.0, 1.0);
  }
  if (point.dx > rightCenterX) {
    final dx = point.dx - rightCenterX;
    final dy = point.dy - centerY;
    final theta = math.atan2(dx, -dy).clamp(0.0, math.pi / 2);
    return ((arcLength + straightLength + theta * radius) / totalLength).clamp(
      0.0,
      1.0,
    );
  }
  return ((arcLength + (point.dx - leftCenterX)) / totalLength).clamp(0.0, 1.0);
}

Path _capsuleArcPath(Size size) {
  final radius = (size.height / 2) - _kArcInset;
  final rightCenterX = math.max(
    radius + _kArcInset,
    size.width - radius - _kArcInset,
  );
  return Path()
    ..addArc(
      Rect.fromCircle(
        center: Offset(radius + _kArcInset, size.height / 2),
        radius: radius,
      ),
      math.pi,
      math.pi / 2,
    )
    ..lineTo(rightCenterX, _kArcInset)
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

Size? _cachedArcSize;
PathMetric? _cachedArcMetric;

PathMetric _capsuleArcMetric(Size size) {
  if (_cachedArcSize == size && _cachedArcMetric != null) {
    return _cachedArcMetric!;
  }
  final metric = _capsuleArcPath(size).computeMetrics().first;
  _cachedArcSize = size;
  _cachedArcMetric = metric;
  return metric;
}

Offset _capsuleArcPoint(double fraction, double width, double height) {
  final metric = _capsuleArcMetric(Size(width, height));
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
    final metric = _capsuleArcMetric(size);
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
