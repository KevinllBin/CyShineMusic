import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as prism_icons;

import '../../../core/ui/music_player_glyphs.dart';

// Hit targets sit on the capsule's 48dp control grid with a little air left
// between neighbouring rounded squares.
const double kDesktopCapsuleButtonExtent = 40;
const double kDesktopCapsulePlayButtonExtent = 44;
const double kDesktopCapsuleButtonRadius = 12;
// Capsule height is 64dp (buttons are centred 32dp below the top edge), so a
// 40dp upward offset places tooltips 8dp clear of the capsule's upper outline.
const double kDesktopCapsuleTooltipVerticalOffset = 34;
const double _kLabeledButtonWidth = 46;
const double _kLabeledButtonHeight = 44;

final ShapeBorder _kCapsuleButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(kDesktopCapsuleButtonRadius),
);

enum DesktopTransportGlyph { play, pause, previous, next }

Color _enabledColor(Color color, bool enabled) =>
    enabled ? color : color.withValues(alpha: 0.28);

/// Flat rounded-square capsule button that renders either a Material [icon] or
/// one of the capsule's own transport [glyph]s.
class DesktopCapsuleIconButton extends StatelessWidget {
  const DesktopCapsuleIconButton({
    super.key,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.icon,
    this.glyph,
    this.prismGlyph,
    this.size = 20,
  }) : assert(
         (icon != null ? 1 : 0) +
                 (glyph != null ? 1 : 0) +
                 (prismGlyph != null ? 1 : 0) ==
             1,
       );

  final String tooltip;
  final IconData? icon;
  final DesktopTransportGlyph? glyph;
  final prism_icons.Glyph? prismGlyph;
  final Color color;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fg = _enabledColor(color, onPressed != null);
    return Tooltip(
      message: tooltip,
      preferBelow: false,
      verticalOffset: kDesktopCapsuleTooltipVerticalOffset,
      child: _CapsuleInk(
        color: color,
        shape: _kCapsuleButtonShape,
        onPressed: onPressed,
        child: SizedBox.square(
          dimension: kDesktopCapsuleButtonExtent,
          child: Center(
            child: glyph != null
                ? DesktopTransportGlyphIcon(glyph!, size: size, color: fg)
                : prismGlyph != null
                ? prism_icons.GlyphIcon(prismGlyph!, size: size, color: fg)
                : Icon(icon, size: size, color: fg),
          ),
        ),
      ),
    );
  }
}

class DesktopCapsulePlayButton extends StatelessWidget {
  const DesktopCapsulePlayButton({
    super.key,
    required this.tooltip,
    required this.playing,
    required this.loading,
    required this.ended,
    required this.color,
    required this.onPressed,
  });

  final String tooltip;
  final bool playing;
  final bool loading;
  final bool ended;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = _enabledColor(color, onPressed != null);
    final Widget glyph;
    if (loading) {
      glyph = SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
    } else if (ended) {
      glyph = prism_icons.GlyphIcon(
        MusicPlayerGlyphs.replay,
        size: 22,
        color: fg,
      );
    } else {
      glyph = DesktopTransportGlyphIcon(
        playing ? DesktopTransportGlyph.pause : DesktopTransportGlyph.play,
        size: 20,
        color: fg,
      );
    }
    return Tooltip(
      message: tooltip,
      preferBelow: false,
      verticalOffset: kDesktopCapsuleTooltipVerticalOffset,
      child: _CapsuleInk(
        color: color,
        shape: _kCapsuleButtonShape,
        onPressed: onPressed,
        child: SizedBox.square(
          dimension: kDesktopCapsulePlayButtonExtent,
          child: Center(child: glyph),
        ),
      ),
    );
  }
}

/// Icon over a small caption, e.g. the audio quality badge.
class DesktopCapsuleLabeledButton extends StatelessWidget {
  const DesktopCapsuleLabeledButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.color,
    required this.labelColor,
    required this.onPressed,
    this.enabled = true,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final Color color;
  final Color labelColor;
  final VoidCallback? onPressed;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final fg = enabled ? color : color.withValues(alpha: 0.56);
    return Tooltip(
      message: tooltip,
      preferBelow: false,
      verticalOffset: kDesktopCapsuleTooltipVerticalOffset,
      child: DesktopCapsuleLabeledInk(
        color: color,
        onPressed: onPressed,
        child: DesktopCapsuleLabeledGlyph(
          icon: Icon(icon, size: 18, color: fg),
          label: label,
          labelColor: labelColor,
        ),
      ),
    );
  }
}

/// Rounded ink well sized for [DesktopCapsuleLabeledGlyph]; shared with the
/// volume button so both captioned controls react identically.
class DesktopCapsuleLabeledInk extends StatelessWidget {
  const DesktopCapsuleLabeledInk({
    super.key,
    required this.color,
    required this.onPressed,
    required this.child,
  });

  final Color color;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _CapsuleInk(
      color: color,
      shape: _kCapsuleButtonShape,
      onPressed: onPressed,
      child: SizedBox(
        width: _kLabeledButtonWidth,
        height: _kLabeledButtonHeight,
        child: child,
      ),
    );
  }
}

/// The icon sits above the capsule's centre line and the caption below it,
/// so captioned controls line up with the plain icons beside them.
class DesktopCapsuleLabeledGlyph extends StatelessWidget {
  const DesktopCapsuleLabeledGlyph({
    super.key,
    required this.icon,
    required this.label,
    required this.labelColor,
  });

  final Widget icon;
  final String label;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(dimension: 20, child: Center(child: icon)),
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.clip,
          softWrap: false,
          style: TextStyle(
            fontSize: 10,
            height: 1,
            color: labelColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _CapsuleInk extends StatelessWidget {
  const _CapsuleInk({
    required this.color,
    required this.shape,
    required this.onPressed,
    required this.child,
  });

  final Color color;
  final ShapeBorder shape;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Feedback is tinted from the foreground so it stays visible on both the
    // light capsule and the dark immersive player.
    return Material(
      type: MaterialType.transparency,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        customBorder: shape,
        hoverColor: color.withValues(alpha: 0.07),
        highlightColor: color.withValues(alpha: 0.10),
        splashColor: color.withValues(alpha: 0.10),
        child: child,
      ),
    );
  }
}

/// Transport glyphs drawn to the reference proportions: a wide play triangle
/// and bar-plus-triangle skip marks, softer than the Material icons.
class DesktopTransportGlyphIcon extends StatelessWidget {
  const DesktopTransportGlyphIcon(
    this.glyph, {
    super.key,
    required this.size,
    required this.color,
  });

  final DesktopTransportGlyph glyph;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _TransportGlyphPainter(glyph, color),
    );
  }
}

class _TransportGlyphPainter extends CustomPainter {
  const _TransportGlyphPainter(this.glyph, this.color);

  final DesktopTransportGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Outlines live on a 20-unit grid. The round-joined stroke rounds each
    // corner by 0.6 units and brings the outline out to the measured extents.
    canvas.save();
    canvas.scale(size.width / 20, size.height / 20);
    final fill = Paint()..color = color;
    final soften = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeJoin = StrokeJoin.round;
    void triangle(Path path) {
      canvas.drawPath(path, fill);
      canvas.drawPath(path, soften);
    }

    switch (glyph) {
      case DesktopTransportGlyph.play:
        triangle(
          Path()
            ..moveTo(1.6, 1.6)
            ..lineTo(18.4, 10)
            ..lineTo(1.6, 18.4)
            ..close(),
        );
      case DesktopTransportGlyph.pause:
        for (final left in const [4.0, 11.5]) {
          canvas.drawRRect(
            RRect.fromLTRBR(
              left,
              2.5,
              left + 4.5,
              17.5,
              const Radius.circular(1.2),
            ),
            fill,
          );
        }
      case DesktopTransportGlyph.previous:
        canvas.drawRRect(
          RRect.fromLTRBR(3, 3, 5, 17, const Radius.circular(0.6)),
          fill,
        );
        triangle(
          Path()
            ..moveTo(16.4, 4.6)
            ..lineTo(6.6, 10)
            ..lineTo(16.4, 15.4)
            ..close(),
        );
      case DesktopTransportGlyph.next:
        canvas.drawRRect(
          RRect.fromLTRBR(15, 3, 17, 17, const Radius.circular(0.6)),
          fill,
        );
        triangle(
          Path()
            ..moveTo(3.6, 4.6)
            ..lineTo(13.4, 10)
            ..lineTo(3.6, 15.4)
            ..close(),
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TransportGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}
