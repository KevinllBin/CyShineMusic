import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:prism_ui/icons/caption_icon.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/desktop_window_service.dart';

/// Windows 11 draws its caption buttons 46dp wide.
const _kCaptionButtonWidth = 46.0;

/// Frameless Windows title bar matching FlClash's Prism UI chrome header:
/// drag region, double-click maximize, optional leading/trailing slots,
/// optional chrome fill + hairline bottom divider, and Windows 11 crisp
/// [CaptionIcon] minimize / maximize / close buttons.
class DesktopTitleBar extends StatefulWidget {
  /// Space for fullscreen, minimize, maximize/restore and close.
  static const windowControlsWidth = 4 * _kCaptionButtonWidth;

  const DesktopTitleBar({
    super.key,
    this.leading,
    this.trailing,
    this.foregroundColor,
    this.backgroundColor,
    this.showBottomDivider = false,
    this.height = 36,
  });

  final Widget? leading;
  final Widget? trailing;
  final Color? foregroundColor;
  final Color? backgroundColor;
  final bool showBottomDivider;
  final double height;

  @override
  State<DesktopTitleBar> createState() => _DesktopTitleBarState();
}

class _DesktopTitleBarState extends State<DesktopTitleBar> {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _maximized = DesktopWindowService.maximizedListenable.value;
    DesktopWindowService.maximizedListenable.addListener(_onMaximizedChanged);
    unawaited(_syncMaximized());
  }

  @override
  void dispose() {
    DesktopWindowService.maximizedListenable.removeListener(
      _onMaximizedChanged,
    );
    super.dispose();
  }

  void _onMaximizedChanged() {
    final maximized = DesktopWindowService.maximizedListenable.value;
    if (!mounted || maximized == _maximized) return;
    setState(() => _maximized = maximized);
  }

  Future<void> _syncMaximized() async {
    final maximized = await DesktopWindowService.isMaximized();
    if (!mounted || maximized == _maximized) return;
    setState(() => _maximized = maximized);
  }

  Future<void> _toggleMaximize() async {
    final maximized = await DesktopWindowService.maximizeOrRestore();
    if (!mounted) return;
    setState(() => _maximized = maximized);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = widget.foregroundColor ?? scheme.onSurface;

    final bar = SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) =>
                  unawaited(DesktopWindowService.startDragging()),
              onDoubleTap: _toggleMaximize,
              child: const SizedBox.expand(),
            ),
          ),
          Row(
            children: [
              ?widget.leading,
              const Spacer(),
              ?widget.trailing,
              if (DesktopWindowService.isSupported) ...[
                ValueListenableBuilder<bool>(
                  valueListenable: DesktopWindowService.fullscreenListenable,
                  builder: (context, fullscreen, _) => DesktopTitleBarButton(
                    key: const ValueKey('desktop-fullscreen-button'),
                    tooltip: fullscreen ? '退出全屏' : '全屏',
                    foregroundColor: fg,
                    onPressed: () => unawaited(
                      DesktopWindowService.setFullscreen(!fullscreen),
                    ),
                    child: DesktopTitleBarIcon(
                      fullscreen
                          ? DesktopTitleBarGlyph.fullscreenExit
                          : DesktopTitleBarGlyph.fullscreen,
                    ),
                  ),
                ),
                DesktopTitleBarButton(
                  tooltip: '最小化',
                  foregroundColor: fg,
                  onPressed: () => unawaited(DesktopWindowService.minimize()),
                  child: const CaptionIcon(CaptionGlyph.minimize),
                ),
                DesktopTitleBarButton(
                  tooltip: _maximized ? '还原' : '最大化',
                  foregroundColor: fg,
                  onPressed: _toggleMaximize,
                  child: CaptionIcon(
                    _maximized ? CaptionGlyph.restore : CaptionGlyph.maximize,
                  ),
                ),
                DesktopTitleBarButton(
                  tooltip: '关闭',
                  foregroundColor: fg,
                  isClose: true,
                  onPressed: () => unawaited(DesktopWindowService.close()),
                  child: const CaptionIcon(CaptionGlyph.close),
                ),
              ],
            ],
          ),
        ],
      ),
    );

    if (widget.backgroundColor == null && !widget.showBottomDivider) {
      return bar;
    }

    return prism.Surface(
      color: Colors.transparent,
      shape: widget.showBottomDivider
          ? Border(bottom: prism.Divider.createBorderSide(context))
          : null,
      child: widget.backgroundColor != null
          ? ColoredBox(color: widget.backgroundColor!, child: bar)
          : bar,
    );
  }
}

/// Flush-to-edge Windows 11 title bar button matching the minimize / maximize /
/// close caption buttons (46dp wide, full bar height, non-circular rectangular
/// hover and press fill).
class DesktopTitleBarButton extends StatefulWidget {
  const DesktopTitleBarButton({
    super.key,
    required this.tooltip,
    required this.child,
    this.foregroundColor,
    this.onPressed,
    this.isClose = false,
    this.width = _kCaptionButtonWidth,
  });

  final String tooltip;
  final Widget child;
  final Color? foregroundColor;
  final VoidCallback? onPressed;
  final bool isClose;
  final double width;

  @override
  State<DesktopTitleBarButton> createState() => _DesktopTitleBarButtonState();
}

class _DesktopTitleBarButtonState extends State<DesktopTitleBarButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  void didUpdateWidget(covariant DesktopTitleBarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null && _pressed) {
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg =
        widget.foregroundColor ?? Theme.of(context).colorScheme.onSurface;
    final interactive = widget.onPressed != null;
    final active = interactive && (_hovered || _pressed);
    final activeBg = widget.isClose
        ? (_pressed ? const Color(0xFFC42B1C) : const Color(0xFFE81123))
        : fg.withValues(alpha: _pressed ? 0.12 : 0.08);
    final iconColor = active && widget.isClose
        ? Colors.white
        : fg.withValues(alpha: active ? 1.0 : 0.82);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        enabled: interactive,
        label: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: interactive
                ? (_) => setState(() => _pressed = true)
                : null,
            onTapUp: interactive
                ? (_) => setState(() => _pressed = false)
                : null,
            onTapCancel: interactive
                ? () => setState(() => _pressed = false)
                : null,
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              width: widget.width,
              height: double.infinity,
              color: active ? activeBg : Colors.transparent,
              alignment: Alignment.center,
              child: IconTheme(
                data: IconThemeData(color: iconColor),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows 11 / Segoe Fluent fine-stroke (1dp) glyphs for custom title bar
/// actions, matched visually to [CaptionIcon].
enum DesktopTitleBarGlyph { refresh, collapseDown, fullscreen, fullscreenExit }

class DesktopTitleBarIcon extends StatelessWidget {
  const DesktopTitleBarIcon(this.glyph, {super.key});

  final DesktopTitleBarGlyph glyph;

  @override
  Widget build(BuildContext context) {
    final color =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    final size = switch (glyph) {
      // Optical sizing: a 12dp circle matches the perceived weight of a 10dp
      // square CaptionIcon maximize box.
      DesktopTitleBarGlyph.refresh => const Size.square(12.0),
      DesktopTitleBarGlyph.collapseDown ||
      DesktopTitleBarGlyph.fullscreen ||
      DesktopTitleBarGlyph.fullscreenExit => const Size.square(
        captionGlyphSize,
      ),
    };
    return CustomPaint(
      size: size,
      painter: _DesktopTitleBarGlyphPainter(glyph: glyph, color: color),
    );
  }
}

class _DesktopTitleBarGlyphPainter extends CustomPainter {
  const _DesktopTitleBarGlyphPainter({
    required this.glyph,
    required this.color,
  });

  final DesktopTitleBarGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (glyph) {
      case DesktopTitleBarGlyph.refresh:
        final cx = size.width / 2;
        final cy = size.height / 2;
        final radius = size.shortestSide * (4.4 / 12.0);
        const startAngle = 24 * math.pi / 180;
        const sweepAngle = 298 * math.pi / 180;
        const endAngle = startAngle + sweepAngle; // -38 deg

        canvas.drawArc(
          Rect.fromCircle(center: Offset(cx, cy), radius: radius),
          startAngle,
          sweepAngle,
          false,
          paint,
        );

        final tip = Offset(
          cx + radius * math.cos(endAngle),
          cy + radius * math.sin(endAngle),
        );
        final wingLen = size.shortestSide * (2.7 / 12.0);
        const wing1Angle = -86 * math.pi / 180;
        const wing2Angle = -170 * math.pi / 180;
        final arrow = Path()
          ..moveTo(
            tip.dx + wingLen * math.cos(wing1Angle),
            tip.dy + wingLen * math.sin(wing1Angle),
          )
          ..lineTo(tip.dx, tip.dy)
          ..lineTo(
            tip.dx + wingLen * math.cos(wing2Angle),
            tip.dy + wingLen * math.sin(wing2Angle),
          );
        canvas.drawPath(arrow, paint);
      case DesktopTitleBarGlyph.collapseDown:
        final w = size.width;
        final h = size.height;
        final chevron = Path()
          ..moveTo(w * 0.05, h * 0.30)
          ..lineTo(w * 0.50, h * 0.75)
          ..lineTo(w * 0.95, h * 0.30);
        canvas.drawPath(chevron, paint);
      case DesktopTitleBarGlyph.fullscreen:
        // Align outer strokes to half-pixels (0.5..9.5) with flat ends so the
        // 1dp brackets match CaptionIcon sharpness across 100%..200% scaling.
        paint.strokeCap = StrokeCap.butt;
        final box = (Offset.zero & size).deflate(0.5);
        const radius = 1.0;
        const arm = 3.0;
        final frame = Path()
          // Top-left
          ..moveTo(box.left, arm)
          ..lineTo(box.left, box.top + radius)
          ..quadraticBezierTo(box.left, box.top, box.left + radius, box.top)
          ..lineTo(arm, box.top)
          // Top-right
          ..moveTo(size.width - arm, box.top)
          ..lineTo(box.right - radius, box.top)
          ..quadraticBezierTo(box.right, box.top, box.right, box.top + radius)
          ..lineTo(box.right, arm)
          // Bottom-right
          ..moveTo(box.right, size.height - arm)
          ..lineTo(box.right, box.bottom - radius)
          ..quadraticBezierTo(
            box.right,
            box.bottom,
            box.right - radius,
            box.bottom,
          )
          ..lineTo(size.width - arm, box.bottom)
          // Bottom-left
          ..moveTo(arm, box.bottom)
          ..lineTo(box.left + radius, box.bottom)
          ..quadraticBezierTo(
            box.left,
            box.bottom,
            box.left,
            box.bottom - radius,
          )
          ..lineTo(box.left, size.height - arm);
        canvas.drawPath(frame, paint);
      case DesktopTitleBarGlyph.fullscreenExit:
        paint.strokeCap = StrokeCap.butt;
        final inward = Path()
          ..moveTo(size.width - 3.5, 0)
          ..lineTo(size.width - 3.5, 3.5)
          ..lineTo(size.width, 3.5)
          ..moveTo(0, size.height - 3.5)
          ..lineTo(3.5, size.height - 3.5)
          ..lineTo(3.5, size.height);
        canvas.drawPath(inward, paint);
    }
  }

  @override
  bool shouldRepaint(_DesktopTitleBarGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}
