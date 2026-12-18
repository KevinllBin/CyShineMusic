import 'package:flutter/widgets.dart';
import 'package:prism_ui/card_surface.dart';
import 'package:prism_ui/context.dart';
import 'package:prism_ui/press_surface.dart';
import 'package:prism_ui/shape.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/theme_data.dart';
import 'package:prism_ui/typography.dart';

enum SegmentedControlTone {
  /// Solid [ColorScheme.primary] indicator pill with [ColorScheme.onPrimary]
  /// text — the default look for binary or text-only choices.
  primary,

  /// Elevated surface indicator pill with [ColorScheme.onSurface] text — keeps
  /// multicolored leading icons legible across any dynamic color scheme.
  surface,
}

class SegmentedControl<T> extends StatelessWidget {
  const SegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.height = _height,
    this.inset = _inset,
    this.expand = true,
    this.tone = SegmentedControlTone.primary,
    this.segmentPadding = const EdgeInsets.symmetric(horizontal: 12),
    this.leadingBuilder,
    this.segmentKey,
    this.segmentLabel,
  });

  static const double _height = 44;
  static const double _inset = 4;

  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;
  final double inset;
  final bool expand;
  final SegmentedControlTone tone;
  final EdgeInsetsGeometry segmentPadding;
  final Widget? Function(BuildContext context, T value, bool selected)?
  leadingBuilder;
  final Key? Function(T value)? segmentKey;
  final String Function(T value)? segmentLabel;

  ShapeDecoration _indicatorDecoration(ColorScheme colorScheme) {
    if (tone == SegmentedControlTone.primary) {
      return ShapeDecoration(
        color: colorScheme.primary,
        shape: AppShape.full,
      );
    }
    final dark = colorScheme.brightness == Brightness.dark;
    return ShapeDecoration(
      color: dark
          ? colorScheme.surfaceContainerHighest
          : colorScheme.surfaceBright,
      shape: AppShape.full,
      shadows: [
        BoxShadow(
          color: colorScheme.shadow.withValues(alpha: dark ? 0.28 : 0.08),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: colorScheme.shadow.withValues(alpha: dark ? 0.14 : 0.04),
          blurRadius: 2,
          offset: const Offset(0, 1),
        ),
      ],
    );
  }

  Widget _buildSegmentButton(
    BuildContext context,
    ColorScheme colorScheme,
    T option,
    String label, {
    bool paintFallbackIndicator = false,
    ShapeDecoration? indicatorDecoration,
  }) {
    final isSelected = option == value;
    final leading = leadingBuilder?.call(context, option, isSelected);
    final selectedForeground = tone == SegmentedControlTone.primary
        ? colorScheme.onPrimary
        : colorScheme.onSurface;
    final baseStyle = height < 40
        ? AppTextStyle.footnote.of(context, emphasized: isSelected)
        : AppTextStyle.subheadline.of(context, emphasized: isSelected);
    final text = AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 200),
      style: baseStyle.copyWith(
        color: isSelected ? selectedForeground : colorScheme.onSurfaceVariant,
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final innerContent = leading == null
        ? text
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [leading, if (expand) Flexible(child: text) else text],
          );
    final child = expand
        ? Center(child: innerContent)
        : Padding(
            padding: segmentPadding,
            child: Center(child: innerContent),
          );
    Widget button = PressSurface(
      key: segmentKey?.call(option),
      fill: const Color(0x00000000),
      shape: AppShape.full,
      look: isSelected ? PressLook.none : PressLook.ink,
      ringStandsOff: isSelected && tone == SegmentedControlTone.primary,
      selected: isSelected,
      childFills: expand,
      // A null onPressed would unfocus the selected segment.
      onPressed: isSelected ? () {} : () => onChanged(option),
      child: child,
    );
    if (paintFallbackIndicator && isSelected && indicatorDecoration != null) {
      button = DecoratedBox(decoration: indicatorDecoration, child: button);
    }
    final semanticLabel = segmentLabel?.call(option);
    if (semanticLabel != null) {
      button = Semantics(label: semanticLabel, child: button);
    }
    return button;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final indicator = _indicatorDecoration(colorScheme);
    final track = expand
        ? _buildExpandedTrack(context, colorScheme, indicator)
        : _IntrinsicSegmentedTrack<T>(
            segments: segments,
            value: value,
            indicator: indicator,
            segmentBuilder: (option, label, paintFallback) =>
                _buildSegmentButton(
                  context,
                  colorScheme,
                  option,
                  label,
                  paintFallbackIndicator: paintFallback,
                  indicatorDecoration: indicator,
                ),
          );
    return Container(
      height: height,
      padding: EdgeInsets.all(inset),
      decoration: ShapeDecoration(
        color: context.raisedSurfaceLevel.colorOf(colorScheme),
        shape: AppShape.full,
      ),
      child: track,
    );
  }

  Widget _buildExpandedTrack(
    BuildContext context,
    ColorScheme colorScheme,
    ShapeDecoration indicator,
  ) {
    final count = segments.length;
    final index = segments.indexWhere((segment) => segment.$1 == value);
    return Stack(
      children: [
        if (index >= 0)
          AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            alignment: AlignmentDirectional(
              count == 1 ? 0 : index * 2 / (count - 1) - 1,
              0,
            ),
            child: FractionallySizedBox(
              widthFactor: 1 / count,
              heightFactor: 1,
              child: DecoratedBox(decoration: indicator),
            ),
          ),
        Row(
          children: [
            for (final (option, label) in segments)
              Expanded(
                child: _buildSegmentButton(context, colorScheme, option, label),
              ),
          ],
        ),
      ],
    );
  }
}

class _IntrinsicSegmentedTrack<T> extends StatefulWidget {
  const _IntrinsicSegmentedTrack({
    required this.segments,
    required this.value,
    required this.indicator,
    required this.segmentBuilder,
  });

  final List<(T, String)> segments;
  final T value;
  final ShapeDecoration indicator;
  final Widget Function(T option, String label, bool paintFallback)
  segmentBuilder;

  @override
  State<_IntrinsicSegmentedTrack<T>> createState() =>
      _IntrinsicSegmentedTrackState<T>();
}

class _IntrinsicSegmentedTrackState<T>
    extends State<_IntrinsicSegmentedTrack<T>> {
  final _trackKey = GlobalKey();
  final _slotKeys = <T, GlobalKey>{};
  ({double left, double width})? _indicatorRect;
  bool _animate = false;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure(animate: false);
  }

  @override
  void didUpdateWidget(covariant _IntrinsicSegmentedTrack<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeOptions = {for (final (option, _) in widget.segments) option};
    _slotKeys.removeWhere((option, _) => !activeOptions.contains(option));

    final valueChanged = oldWidget.value != widget.value;
    final listChanged =
        oldWidget.segments.length != widget.segments.length ||
        [
          for (var i = 0; i < widget.segments.length; i++)
            widget.segments[i].$1 != oldWidget.segments[i].$1 ||
                widget.segments[i].$2 != oldWidget.segments[i].$2,
        ].any((changed) => changed);

    if (valueChanged && !listChanged) {
      final measured = _measureSelectedRect();
      if (measured != null) {
        _indicatorRect = measured;
        _animate = true;
        return;
      }
    }
    if (valueChanged || listChanged) {
      _scheduleMeasure(animate: valueChanged && !listChanged);
    }
  }

  GlobalKey _keyFor(T option) =>
      _slotKeys.putIfAbsent(option, () => GlobalKey());

  ({double left, double width})? _measureSelectedRect() {
    final trackObject = _trackKey.currentContext?.findRenderObject();
    final slotObject = _slotKeys[widget.value]?.currentContext
        ?.findRenderObject();
    if (trackObject is! RenderBox ||
        !trackObject.attached ||
        !trackObject.hasSize ||
        slotObject is! RenderBox ||
        !slotObject.attached ||
        !slotObject.hasSize) {
      return null;
    }
    final offset = slotObject.localToGlobal(Offset.zero, ancestor: trackObject);
    return (left: offset.dx, width: slotObject.size.width);
  }

  void _scheduleMeasure({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = _measureSelectedRect();
      if (measured == null) return;
      if (_indicatorRect == measured && _animate == animate) return;
      setState(() {
        _indicatorRect = measured;
        _animate = animate;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final rect = _indicatorRect;
    final fallback = rect == null;
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _scheduleMeasure(animate: false);
        return false;
      },
      child: Stack(
        key: _trackKey,
        clipBehavior: Clip.none,
        children: [
          if (rect != null)
            AnimatedPositioned(
              duration: _animate
                  ? const Duration(milliseconds: 250)
                  : Duration.zero,
              curve: Curves.easeOutCubic,
              left: rect.left,
              width: rect.width,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: DecoratedBox(decoration: widget.indicator),
              ),
            ),
          SizeChangedLayoutNotifier(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (option, label) in widget.segments)
                  KeyedSubtree(
                    key: _keyFor(option),
                    child: widget.segmentBuilder(option, label, fallback),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
