import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import 'spinning_cover_art.dart';

const double _kMaxTiltRadians = 0.135;
const double _kPerspectiveDepth = 0.0011;
const double _kMaxParallaxPx = 6.0;
const double _kPressScaleDelta = 0.025;
const double _kTrackingRate = 26;
const double _kReleaseRate = 11;
const double _kHoverRiseRate = 5.5;
const double _kHoverFallRate = 6.5;
const double _kSettleEpsilon = 0.0005;

/// Tilts the desktop cover around its center while tracking the pointer in the
/// stationary layout box. The same transform positions the reflection below it.
class DesktopInteractiveDisc extends StatefulWidget {
  const DesktopInteractiveDisc({
    super.key,
    required this.size,
    required this.square,
    required this.onTap,
    required this.child,
    this.hoverPadding = 18.0,
    this.transformNotifier,
    this.discWrapper,
    this.tooltip,
  });

  final double size;
  final bool square;
  final VoidCallback onTap;
  final Widget child;
  final double hoverPadding;
  final ValueNotifier<Matrix4>? transformNotifier;
  final Widget Function(Widget disc)? discWrapper;
  final String? tooltip;

  @override
  State<DesktopInteractiveDisc> createState() => _DesktopInteractiveDiscState();
}

class _DesktopInteractiveDiscState extends State<DesktopInteractiveDisc>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  Offset _targetTilt = Offset.zero;
  Offset _tilt = Offset.zero;
  Offset _tiltVelocity = Offset.zero;
  Matrix4 _transform = Matrix4.identity();
  double _hoverAmount = 0;
  double _intensity = 0;
  double _press = 0;

  bool _hovered = false;
  bool _pressed = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_handleTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion == _reduceMotion) return;
    _reduceMotion = reduceMotion;
    if (!reduceMotion) return;

    _ticker.stop();
    _hovered = _pressed = false;
    _targetTilt = _tilt = _tiltVelocity = Offset.zero;
    _hoverAmount = 0;
    _intensity = _press = 0;
    _transform = Matrix4.identity();
    // The reflection is a sibling and may already have built this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reduceMotion) {
        widget.transformNotifier?.value = _transform;
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _ensureTicker() {
    if (!_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _handleTick(Duration elapsed) {
    final dt =
        (elapsed - _lastElapsed).inMicroseconds /
        Duration.microsecondsPerSecond;
    _lastElapsed = elapsed;
    if (dt <= 0) return;

    // Let the visual amplitude arrive after the pointer. Entering the disc at
    // its edge can produce a full-size target in one event, so this envelope
    // keeps the first frames quiet and carries its current value across quick
    // enter/exit cycles.
    final hoverTarget = _hovered ? 1.0 : 0.0;
    final hoverRate = _hovered ? _kHoverRiseRate : _kHoverFallRate;
    final hoverDecay = math.exp(-hoverRate * dt);
    _hoverAmount = hoverTarget + (_hoverAmount - hoverTarget) * hoverDecay;

    // A critically damped step keeps velocity continuous when the mouse changes
    // direction. Use the frame's actual duration, independent of mouse poll rate.
    final rate = (_hovered || _pressed) ? _kTrackingRate : _kReleaseRate;
    final decay = math.exp(-rate * dt);
    final targetTilt = _targetTilt * _hoverAmount;
    final delta = _tilt - targetTilt;
    final carry = _tiltVelocity + delta * rate;
    _tilt = targetTilt + (delta + carry * dt) * decay;
    _tiltVelocity = (_tiltVelocity - carry * (rate * dt)) * decay;

    final targetIntensity = _hoverAmount;
    final targetPress = _pressed ? 1.0 : 0.0;
    _intensity = targetIntensity;
    _press += (targetPress - _press) * (1 - decay);

    final settled =
        (targetTilt - _tilt).distance < _kSettleEpsilon &&
        _tiltVelocity.distance < rate * _kSettleEpsilon &&
        (hoverTarget - _hoverAmount).abs() < _kSettleEpsilon &&
        (targetPress - _press).abs() < _kSettleEpsilon;
    if (settled) {
      _hoverAmount = hoverTarget;
      _tilt = _targetTilt * _hoverAmount;
      _tiltVelocity = Offset.zero;
      _intensity = _hoverAmount;
      _press = targetPress;
      _ticker.stop();
    }
    setState(() => _transform = _coverTransform());
    widget.transformNotifier?.value = _transform;
  }

  Offset get _parallax => _tilt * -_kMaxParallaxPx;
  double get _scale => 1 - _press * _kPressScaleDelta;

  Matrix4 _coverTransform() {
    final matrix = Matrix4.identity();
    if (_tilt == Offset.zero && _press == 0) return matrix;
    final offset = _parallax;
    return matrix
      ..setEntry(3, 2, _kPerspectiveDepth)
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      ..rotateX(_tilt.dy * _kMaxTiltRadians)
      ..rotateY(-_tilt.dx * _kMaxTiltRadians)
      ..scaleByDouble(_scale, _scale, 1, 1);
  }

  void _updateOuterPointer(Offset localPosition, PointerDeviceKind kind) {
    if (_reduceMotion || kind == PointerDeviceKind.touch || widget.size <= 0) {
      return;
    }
    final halfSize = widget.size / 2;
    final center = widget.hoverPadding + halfSize;
    final pointer = (localPosition - Offset(center, center)) / halfSize;
    final distance = widget.square
        ? math.max(pointer.dx.abs(), pointer.dy.abs())
        : pointer.distance;
    // Start on the face and hold the rim tilt through the outer margin. A path
    // grazing the rim can keep its direction until it actually leaves.
    final limit = _hovered ? 1.0 + widget.hoverPadding / halfSize : 1.0;
    if (distance > limit) {
      _handleExit();
      return;
    }

    final target = pointer / math.max(1.0, distance);
    if (_hovered && target == _targetTilt) return;
    _hovered = true;
    _targetTilt = target;
    _ensureTicker();
  }

  void _handleExit() {
    if (!_hovered && !_pressed) return;
    _hovered = false;
    _pressed = false;
    _targetTilt = Offset.zero;
    _ensureTicker();
  }

  void _setPressed(bool pressed) {
    if (_reduceMotion || _pressed == pressed) return;
    _pressed = pressed;
    _ensureTicker();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(
      widget.size * kSquareCoverRadiusFactor,
    );
    final shadowOffset = Offset(-_tilt.dx * 6, 8 - _tilt.dy * 4);
    final visualDisc = Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        IgnorePointer(
          child: Transform.translate(
            offset: _parallax,
            child: Transform.scale(
              scale: _scale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: widget.square ? BoxShape.rectangle : BoxShape.circle,
                  borderRadius: widget.square ? radius : null,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: 0.34 + _intensity * 0.08,
                      ),
                      blurRadius: 24 + _intensity * 6,
                      offset: shadowOffset,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Transform(
          key: const ValueKey('desktop-player-disc-tilt'),
          alignment: Alignment.center,
          transformHitTests: false,
          transform: _transform,
          // Sample the rim, artwork and light together at fractional positions.
          filterQuality: _intensity > 0 || _press > 0
              ? FilterQuality.low
              : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(child: widget.child),
              IgnorePointer(
                child: _DiscSpecularOverlay(
                  key: const ValueKey('desktop-player-disc-glare'),
                  square: widget.square,
                  borderRadius: radius,
                  tilt: _tilt,
                  intensity: _intensity,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    Widget coreDisc = MouseRegion(
      key: const ValueKey('desktop-player-disc-interactive'),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          _updateOuterPointer(
            details.localPosition +
                Offset(widget.hoverPadding, widget.hoverPadding),
            details.kind ?? PointerDeviceKind.mouse,
          );
          _setPressed(true);
        },
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: widget.onTap,
        child: visualDisc,
      ),
    );

    if (widget.tooltip != null) {
      coreDisc = Semantics(
        button: true,
        label: widget.tooltip,
        child: coreDisc,
      );
    }

    if (widget.discWrapper != null) {
      coreDisc = widget.discWrapper!(coreDisc);
    }

    return MouseRegion(
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (event) => _updateOuterPointer(event.localPosition, event.kind),
      onHover: (event) => _updateOuterPointer(event.localPosition, event.kind),
      onExit: (_) => _handleExit(),
      child: Padding(
        padding: EdgeInsets.all(widget.hoverPadding),
        child: coreDisc,
      ),
    );
  }
}

class _DiscSpecularOverlay extends StatelessWidget {
  const _DiscSpecularOverlay({
    super.key,
    required this.square,
    required this.borderRadius,
    required this.tilt,
    required this.intensity,
  });

  final bool square;
  final BorderRadius borderRadius;
  final Offset tilt;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final child = CustomPaint(
      painter: _DiscSpecularPainter(
        square: square,
        borderRadius: borderRadius,
        tilt: tilt,
        intensity: intensity,
      ),
    );
    return square
        ? ClipRRect(borderRadius: borderRadius, child: child)
        : ClipOval(child: child);
  }
}

class _DiscSpecularPainter extends CustomPainter {
  const _DiscSpecularPainter({
    required this.square,
    required this.borderRadius,
    required this.tilt,
    required this.intensity,
  });

  final bool square;
  final BorderRadius borderRadius;
  final Offset tilt;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;

    // 1. Subtle permanent anisotropic vinyl sheen (real LP diagonal catchlight
    //    that shifts smoothly as the record tilts).
    if (!square) {
      final sweepAngle = -0.65 + tilt.dx * 0.38 - tilt.dy * 0.28;
      final vinylAlpha = 0.055 + 0.035 * intensity;
      final vinylRing = Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(rect)
        ..addOval(
          Rect.fromCenter(
            center: rect.center,
            width: size.width * 0.65,
            height: size.height * 0.65,
          ),
        );
      canvas.save();
      canvas.clipPath(vinylRing);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = SweepGradient(
            center: Alignment.center,
            transform: GradientRotation(sweepAngle),
            colors: [
              Colors.transparent,
              Colors.white.withValues(alpha: vinylAlpha),
              Colors.transparent,
              Colors.white.withValues(alpha: vinylAlpha * 0.78),
              Colors.transparent,
            ],
            stops: const [0.0, 0.22, 0.48, 0.72, 1.0],
          ).createShader(rect),
      );
      canvas.restore();
    }

    if (intensity == 0) return;

    // Fade directional light to zero at the center so crossing it cannot
    // suddenly move a visible highlight to the opposite edge.
    final length = tilt.distance;
    final direction = length == 0 ? const Offset(0, -1) : tilt / length;
    final light = Alignment(direction.dx, direction.dy);
    final strength = intensity * math.min(length, 1.0);
    final directionalAlpha = 0.14 * strength;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: light,
          end: -light,
          colors: [
            Colors.white.withValues(alpha: directionalAlpha),
            Colors.white.withValues(alpha: directionalAlpha * 0.28),
            Colors.transparent,
          ],
          stops: const [0.0, 0.42, 0.88],
        ).createShader(rect),
    );

    // 3. Soft radial specular glare gliding smoothly beneath the cursor.
    final glareCenter = Alignment(tilt.dx * 0.72, tilt.dy * 0.72);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: glareCenter,
          radius: 0.82,
          colors: [
            Colors.white.withValues(alpha: 0.13 * intensity),
            Colors.white.withValues(alpha: 0.045 * intensity),
            Colors.transparent,
          ],
          stops: const [0.0, 0.44, 1.0],
        ).createShader(rect),
    );

    // 4. Crisp 1.2px rim catchlight along the tilted edge.
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = LinearGradient(
        begin: light,
        end: -light,
        colors: [
          Colors.white.withValues(alpha: 0.24 * strength),
          Colors.white.withValues(alpha: 0.04 * strength),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(rect);
    if (square) {
      canvas.drawRRect(borderRadius.toRRect(rect).deflate(0.6), rimPaint);
    } else {
      canvas.drawOval(rect.deflate(0.6), rimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DiscSpecularPainter oldDelegate) =>
      square != oldDelegate.square ||
      borderRadius != oldDelegate.borderRadius ||
      tilt != oldDelegate.tilt ||
      intensity != oldDelegate.intensity;
}
