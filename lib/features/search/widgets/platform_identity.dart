import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/models/enums.dart';

extension MusicSourceBrand on MusicSource {
  String get shortName => switch (this) {
    MusicSource.all => '全部',
    MusicSource.wy => '网易',
    MusicSource.am => 'AM',
    _ => label,
  };

  String get fullName => switch (this) {
    MusicSource.all => '全平台',
    MusicSource.wy => '网易云音乐',
    MusicSource.am => 'Apple Music',
    _ => '$label音乐',
  };

  Color? get brandColor => switch (this) {
    MusicSource.tx => const Color(0xFF00C568),
    MusicSource.wy => const Color(0xFFE53935),
    MusicSource.kg => const Color(0xFF0066FF),
    MusicSource.kw => const Color(0xFFFFC900),
    MusicSource.mg => const Color(0xFFF52879),
    MusicSource.qs => const Color(0xFF2BFF6A),
    MusicSource.am => const Color(0xFFFA243C),
    MusicSource.all => null,
  };
}

class MusicPlatformIcon extends StatelessWidget {
  const MusicPlatformIcon({super.key, required this.source});

  final MusicSource source;

  @override
  Widget build(BuildContext context) {
    if (source == MusicSource.all) {
      return Icon(
        Icons.public_rounded,
        size: 20,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      );
    }
    if (source == MusicSource.am) {
      return Icon(
        Icons.apple,
        size: 20,
        color: Theme.of(context).colorScheme.onSurface,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.asset(
        'assets/platform_icons/${source.code}.png',
        width: 20,
        height: 20,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
      ),
    );
  }
}

/// Platform icon paired with a cap-height-centered source label for desktop
/// tables so Latin and CJK labels align optically with the adjacent icon.
class MusicPlatformBadge extends StatelessWidget {
  const MusicPlatformBadge({
    super.key,
    required this.source,
    this.iconSize = 15.0,
    this.fontSize = 12.0,
    this.gap = 6.0,
    this.localAsFolder = false,
    this.textColor,
  });

  final MusicSource source;
  final double iconSize;
  final double fontSize;
  final double gap;
  final bool localAsFolder;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolvedColor = textColor ?? scheme.onSurfaceVariant;
    final isLocalFolder = localAsFolder && source == MusicSource.all;
    final label = isLocalFolder ? '本地' : source.shortName;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (isLocalFolder)
          Icon(Icons.folder_outlined, size: iconSize, color: resolvedColor)
        else
          SizedBox.square(
            dimension: iconSize,
            child: FittedBox(child: MusicPlatformIcon(source: source)),
          ),
        SizedBox(width: gap),
        Flexible(
          child: _CapCenteredText(
            fontSize: fontSize,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                height: 1.25,
                leadingDistribution: TextLeadingDistribution.even,
                fontWeight: FontWeight.w500,
                color: resolvedColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shifts a single-line text child vertically using cap height so uppercase
/// Latin labels (e.g. "QQ") align optically with CJK labels and adjacent icons.
class _CapCenteredText extends SingleChildRenderObjectWidget {
  const _CapCenteredText({required this.fontSize, required super.child});

  static const _capHeightPerEm = 0.7;

  final double fontSize;

  double _capHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(fontSize) * _capHeightPerEm;

  @override
  _RenderCapCenteredText createRenderObject(BuildContext context) =>
      _RenderCapCenteredText(_capHeight(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCapCenteredText renderObject,
  ) {
    renderObject.capHeight = _capHeight(context);
  }
}

class _RenderCapCenteredText extends RenderShiftedBox {
  _RenderCapCenteredText(this._capHeight) : super(null);

  double _capHeight;

  set capHeight(double value) {
    if (_capHeight == value) {
      return;
    }
    _capHeight = value;
    markNeedsLayout();
  }

  double _shift(Size size, double alphabeticBaseline) =>
      (size.height + _capHeight) / 2 - alphabeticBaseline;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      child?.getDryLayout(constraints) ?? constraints.smallest;

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final child = this.child;
    if (child == null) {
      return null;
    }
    final alphabetic = child.getDryBaseline(
      constraints,
      TextBaseline.alphabetic,
    );
    final result = child.getDryBaseline(constraints, baseline);
    if (alphabetic == null || result == null) {
      return null;
    }
    return result + _shift(child.getDryLayout(constraints), alphabetic);
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    size = child.size;
    final baseline = child.getDistanceToBaseline(TextBaseline.alphabetic);
    (child.parentData! as BoxParentData).offset = Offset(
      0,
      baseline == null ? 0 : _shift(size, baseline),
    );
  }
}
