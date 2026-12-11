import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/context.dart';
import 'package:prism_ui/divider.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/l10n.dart';
import 'package:prism_ui/press_region.dart';
import 'package:prism_ui/scroll_behavior.dart';
import 'package:prism_ui/shape.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/theme_data.dart';
import 'package:prism_ui/tooltip.dart';
import 'package:prism_ui/typography.dart';

const _compactWidth = 48.0;
const _expandedWidth = 220.0;
const _itemSize = 40.0;
const _itemGap = 4.0;
const _toggleGap = 8.0;
const _verticalInset = 4.0;
const _maxSideInset = 12.0;
const _dividerExtent = 13.0;
const _iconSize = 24.0;
const _labelGap = 12.0;
const _indicatorWidth = 3.0;
const _indicatorHeight = 16.0;
const _reorderDragSlop = 6.0;
const _expandDuration = Duration(milliseconds: 250);
const _indicatorDuration = Duration(milliseconds: 320);
const _directDragKinds = {PointerDeviceKind.mouse, PointerDeviceKind.trackpad};
final _itemShape = AppShape.all(10);

typedef SidebarItemWrapper =
    Widget Function(BuildContext context, Widget child);

typedef SidebarReorderCallback = void Function(int oldIndex, int newIndex);

class SidebarDestination {
  const SidebarDestination({
    this.key,
    this.glyph,
    this.leading,
    required this.label,
    this.dividerBefore = false,
    this.itemWrapper,
    this.onTap,
  }) : assert(
         glyph != null || leading != null,
         'Either glyph or leading must be provided.',
       );

  final Key? key;
  final Glyph? glyph;
  final Widget? leading;
  final String label;
  final bool dividerBefore;
  final SidebarItemWrapper? itemWrapper;
  final void Function(BuildContext context)? onTap;
}

/// Where the sidebar cannot widen in place, [onToggle] is null and the toggle
/// opens the expanded pane over the content instead.
///
/// [windowControls] is the area native window buttons cover at the top start
/// corner; the pane keeps it clear and never gets narrower than it.
///
/// When [reorderableStartIndex] and [onReorder] are provided, the contiguous
/// trailing destinations starting at [reorderableStartIndex] support vertical
/// drag-and-drop reordering; [onReorder] receives zero-based indices relative
/// to that trailing section (already adjusted for removal).
///
/// When [pinLeadingSection] is true and [reorderableStartIndex] defines a
/// trailing section, destinations before [reorderableStartIndex] (and any
/// leading divider on that section) stay pinned above an independently
/// scrollable trailing section whenever there is room for at least one
/// trailing item.
class NavigationSidebar extends StatefulWidget {
  const NavigationSidebar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.expanded,
    required this.onSelected,
    this.onToggle,
    this.windowControls = Size.zero,
    this.bottomPadding = 0,
    this.expandTooltip,
    this.collapseTooltip,
    this.reorderableStartIndex,
    this.onReorder,
    this.pinLeadingSection = false,
  });

  final List<SidebarDestination> destinations;
  final int selectedIndex;
  final bool expanded;
  final ValueChanged<int> onSelected;
  final VoidCallback? onToggle;
  final Size windowControls;
  final double bottomPadding;
  final String? expandTooltip;
  final String? collapseTooltip;
  final int? reorderableStartIndex;
  final SidebarReorderCallback? onReorder;
  final bool pinLeadingSection;

  @override
  State<NavigationSidebar> createState() => NavigationSidebarState();
}

class NavigationSidebarState extends State<NavigationSidebar>
    with SingleTickerProviderStateMixin {
  final _overlayController = OverlayPortalController();
  late final AnimationController _overlayExpansion = AnimationController(
    vsync: this,
    duration: _expandDuration,
  );
  late final CurvedAnimation _overlayProgress = CurvedAnimation(
    parent: _overlayExpansion,
    curve: Easing.standard,
  );

  @override
  void didUpdateWidget(covariant NavigationSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onToggle != null && _overlayController.isShowing) {
      _overlayExpansion.value = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _hideIfDismissed());
    }
  }

  /// Triggers the sidebar toggle (inline expand/collapse when [onToggle] is
  /// set, or the floating overlay pane when the sidebar cannot widen in place).
  void toggle() => _handleToggle();

  /// Closes the compact-mode floating overlay pane if it is open.
  void closeOverlay() {
    if (_overlayExpansion.isForwardOrCompleted) {
      _closeOverlay();
    }
  }

  /// Whether the compact-mode floating overlay pane is currently open.
  bool get isOverlayOpen =>
      _overlayController.isShowing && _overlayExpansion.isForwardOrCompleted;

  void _handleToggle() {
    final onToggle = widget.onToggle;
    if (onToggle != null) {
      onToggle();
    } else if (_overlayExpansion.isForwardOrCompleted) {
      _closeOverlay();
    } else {
      _overlayController.show();
      _overlayExpansion.forward();
    }
  }

  void _closeOverlay() {
    _overlayExpansion.reverse().whenCompleteOrCancel(_hideIfDismissed);
  }

  void _hideIfDismissed() {
    if (mounted && _overlayExpansion.isDismissed) {
      _overlayController.hide();
    }
  }

  @override
  void dispose() {
    _overlayProgress.dispose();
    _overlayExpansion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safePadding = MediaQuery.paddingOf(context);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _overlayController,
      overlayChildBuilder: (context, info) {
        return _SidebarOverlay(
          anchor: MatrixUtils.transformRect(
            info.childPaintTransform,
            Offset.zero & info.childSize,
          ),
          overlayWidth: info.overlaySize.width,
          progress: _overlayProgress,
          onDismiss: _closeOverlay,
          builder: (progress) => Padding(
            padding: safePadding,
            child: _SidebarPane(
              progress: progress,
              windowControls: widget.windowControls,
              bottomPadding: widget.bottomPadding,
              expandTooltip: widget.expandTooltip,
              collapseTooltip: widget.collapseTooltip,
              expanded: true,
              destinations: widget.destinations,
              selectedIndex: widget.selectedIndex,
              reorderableStartIndex: widget.reorderableStartIndex,
              onReorder: widget.onReorder,
              pinLeadingSection: widget.pinLeadingSection,
              onSelected: (index) {
                widget.onSelected(index);
                _closeOverlay();
              },
              onToggle: _closeOverlay,
            ),
          ),
        );
      },
      child: SafeArea(
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: widget.expanded ? 1.0 : 0.0),
          duration: _expandDuration,
          curve: Easing.standard,
          builder: (context, progress, _) => _SidebarPane(
            progress: progress,
            windowControls: widget.windowControls,
            bottomPadding: widget.bottomPadding,
            expandTooltip: widget.expandTooltip,
            collapseTooltip: widget.collapseTooltip,
            expanded: widget.expanded,
            destinations: widget.destinations,
            selectedIndex: widget.selectedIndex,
            reorderableStartIndex: widget.reorderableStartIndex,
            onReorder: widget.onReorder,
            pinLeadingSection: widget.pinLeadingSection,
            onSelected: widget.onSelected,
            onToggle: _handleToggle,
          ),
        ),
      ),
    );
  }
}

class _SidebarOverlay extends StatelessWidget {
  const _SidebarOverlay({
    required this.anchor,
    required this.overlayWidth,
    required this.progress,
    required this.onDismiss,
    required this.builder,
  });

  final Rect anchor;
  final double overlayWidth;
  final Animation<double> progress;
  final VoidCallback onDismiss;
  final Widget Function(double progress) builder;

  @override
  Widget build(BuildContext context) {
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final colorScheme = context.colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
          ),
        ),
        Positioned(
          left: isLtr ? anchor.left : null,
          right: isLtr ? null : overlayWidth - anchor.right,
          top: anchor.top,
          height: anchor.height,
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
            },
            child: Actions(
              actions: {
                DismissIntent: CallbackAction<DismissIntent>(
                  onInvoke: (_) {
                    onDismiss();
                    return null;
                  },
                ),
              },
              child: FocusScope(
                autofocus: true,
                child: Surface(
                  color: colorScheme.chromeSurface,
                  shape: BorderDirectional(
                    end: Divider.createBorderSide(context),
                  ),
                  elevation: 8,
                  shadowColor: colorScheme.shadow,
                  child: AnimatedBuilder(
                    animation: progress,
                    builder: (_, _) => builder(progress.value),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SidebarColors {
  _SidebarColors(ColorScheme scheme)
    : selectedFill = scheme.onSurface.withValues(alpha: 0.08),
      label = scheme.onSurface,
      icon = scheme.onSurfaceVariant,
      indicator = scheme.primary,
      overlay = WidgetStateProperty.fromMap({
        WidgetState.pressed: scheme.onSurface.withValues(alpha: 0.06),
        WidgetState.focused: scheme.onSurface.withValues(alpha: 0.1),
        WidgetState.hovered: scheme.onSurface.withValues(alpha: 0.04),
        WidgetState.any: Colors.transparent,
      });

  final Color selectedFill;
  final Color label;
  final Color icon;
  final Color indicator;
  final WidgetStateProperty<Color> overlay;
}

class _SidebarPane extends StatefulWidget {
  const _SidebarPane({
    required this.progress,
    required this.windowControls,
    required this.bottomPadding,
    required this.expandTooltip,
    required this.collapseTooltip,
    required this.expanded,
    required this.destinations,
    required this.selectedIndex,
    required this.reorderableStartIndex,
    required this.onReorder,
    required this.pinLeadingSection,
    required this.onSelected,
    required this.onToggle,
  });

  final double progress;
  final Size windowControls;
  final double bottomPadding;
  final String? expandTooltip;
  final String? collapseTooltip;
  final bool expanded;
  final List<SidebarDestination> destinations;
  final int selectedIndex;
  final int? reorderableStartIndex;
  final SidebarReorderCallback? onReorder;
  final bool pinLeadingSection;
  final ValueChanged<int> onSelected;
  final VoidCallback onToggle;

  @override
  State<_SidebarPane> createState() => _SidebarPaneState();
}

class _SidebarPaneState extends State<_SidebarPane> {
  final _scrollController = ScrollController();
  bool _draggingReorderable = false;
  int? _dragStartIndex;

  @override
  void didUpdateWidget(covariant _SidebarPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.destinations.length != oldWidget.destinations.length ||
        widget.onReorder == null) {
      _draggingReorderable = false;
      _dragStartIndex = null;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _SidebarColors(context.colorScheme);
    final fontSize = AppTextStyle.subheadline.size;
    final labelOpacity = ((widget.progress - 0.4) / 0.6).clamp(0.0, 1.0);
    final compactWidth = math.max(_compactWidth, widget.windowControls.width);
    final sideInset = math.min(_maxSideInset, (compactWidth - _itemSize) / 2);
    final itemWidth = compactWidth - sideInset * 2;
    final iconInset = (itemWidth - _iconSize) / 2;
    final itemHeight =
        _itemSize + MediaQuery.textScalerOf(context).scale(fontSize) - fontSize;
    final itemStride = itemHeight + _itemGap;

    final rawSplit = widget.reorderableStartIndex;
    final hasReorderableSection =
        rawSplit != null &&
        rawSplit >= 0 &&
        rawSplit < widget.destinations.length;
    final splitIndex = hasReorderableSection
        ? rawSplit
        : widget.destinations.length;
    final reorderableCount = widget.destinations.length - splitIndex;
    final dragEnabled = widget.onReorder != null && reorderableCount > 1;
    final hasDividerBeforeReorderable =
        hasReorderableSection &&
        splitIndex > 0 &&
        widget.destinations[splitIndex].dividerBefore;

    final itemTops = <double>[];
    var cursor = 0.0;
    for (var i = 0; i < widget.destinations.length; i++) {
      final hasDivider = i == splitIndex
          ? hasDividerBeforeReorderable
          : (i > 0 && i < splitIndex && widget.destinations[i].dividerBefore);
      if (hasDivider) {
        cursor += _dividerExtent;
      }
      itemTops.add(cursor);
      cursor += itemStride;
    }

    final rowWidth = _expandedWidth - sideInset * 2;
    final labelStyle = AppTextStyle.subheadline
        .of(context)
        .copyWith(color: colors.label);
    final labelWidth = rowWidth - iconInset - _iconSize - _labelGap * 2;
    String rowTooltip(String label) =>
        widget.expanded &&
            widget.progress == 1 &&
            _fitsOneLine(context, label, labelStyle, labelWidth)
        ? ''
        : label;

    Widget buildLeadingColumn({required EdgeInsets padding}) => Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < splitIndex; index++) ...[
            if (index > 0 && widget.destinations[index].dividerBefore)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: sideInset + 6),
                child: const Divider(height: _dividerExtent),
              ),
            _buildDestinationButton(
              context: context,
              destination: widget.destinations[index],
              colors: colors,
              itemHeight: itemHeight,
              sideInset: sideInset,
              selected: index == widget.selectedIndex,
              tooltip: rowTooltip(widget.destinations[index].label),
              rowWidth: rowWidth,
              iconInset: iconInset,
              labelStyle: labelStyle,
              labelOpacity: labelOpacity,
              useKey: true,
              onTap: () => widget.onSelected(index),
            ),
          ],
        ],
      ),
    );

    Widget buildReorderableDivider() => Padding(
      padding: EdgeInsets.symmetric(horizontal: sideInset + 6),
      child: const Divider(height: _dividerExtent),
    );

    Widget buildReorderableSliver() => SliverPadding(
      padding: EdgeInsets.only(bottom: widget.bottomPadding),
      sliver: SliverReorderableList(
        itemCount: reorderableCount,
        itemExtent: itemStride,
        onReorderStart: (index) {
          setState(() {
            _draggingReorderable = true;
            _dragStartIndex = index;
          });
        },
        onReorderEnd: (insertIndex) {
          final start = _dragStartIndex;
          final moved =
              start != null &&
              insertIndex != start &&
              insertIndex != start + 1;
          if (!moved && _draggingReorderable) {
            setState(() {
              _draggingReorderable = false;
              _dragStartIndex = null;
            });
          }
        },
        onReorderItem: (oldIndex, newIndex) {
          if (_draggingReorderable) {
            setState(() {
              _draggingReorderable = false;
              _dragStartIndex = null;
            });
          }
          widget.onReorder?.call(oldIndex, newIndex);
        },
        proxyDecorator: (child, index, animation) =>
            _SidebarDragProxyScope(animation: animation, child: child),
        itemBuilder: (context, localIndex) {
          final globalIndex = splitIndex + localIndex;
          final destination = widget.destinations[globalIndex];
          final button = _buildDestinationButton(
            context: context,
            destination: destination,
            colors: colors,
            itemHeight: itemHeight,
            sideInset: sideInset,
            selected: globalIndex == widget.selectedIndex,
            tooltip: rowTooltip(destination.label),
            rowWidth: rowWidth,
            iconInset: iconInset,
            labelStyle: labelStyle,
            labelOpacity: labelOpacity,
            useKey: false,
            onTap: () => widget.onSelected(globalIndex),
          );
          return _SidebarReorderDragListener(
            key: destination.key ?? ValueKey(destination.label),
            index: localIndex,
            enabled: dragEnabled,
            child: button,
          );
        },
      ),
    );

    return SizedBox(
      width: lerpDouble(compactWidth, _expandedWidth, widget.progress),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: widget.windowControls.height + _verticalInset),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _SidebarButton(
              colors: colors,
              height: itemHeight,
              sideInset: sideInset,
              tooltip: widget.expanded
                  ? (widget.collapseTooltip ??
                        UiLocalizations.of(context).showLess)
                  : (widget.expandTooltip ??
                        UiLocalizations.of(context).showMore),
              tooltipIsLabel: true,
              onTap: widget.onToggle,
              child: SizedBox(
                width: itemWidth,
                child: Center(
                  child: GlyphIcon(Glyphs.sidebar(widget.progress)),
                ),
              ),
            ),
          ),
          const SizedBox(height: _toggleGap),
          Expanded(
            child: ClipRect(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pinLeading =
                      widget.pinLeadingSection &&
                      hasReorderableSection &&
                      splitIndex > 0 &&
                      constraints.maxHeight >=
                          itemTops[splitIndex] + itemStride;

                  final Widget content = pinLeading
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            buildLeadingColumn(padding: EdgeInsets.zero),
                            if (hasDividerBeforeReorderable)
                              buildReorderableDivider(),
                            Expanded(
                              child: ClipRect(
                                child: ScrollConfiguration(
                                  behavior: _SidebarScrollBehavior(
                                    allowPointerDrag: !dragEnabled,
                                  ),
                                  child: CustomScrollView(
                                    controller: _scrollController,
                                    slivers: [buildReorderableSliver()],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : ScrollConfiguration(
                          behavior: _SidebarScrollBehavior(
                            allowPointerDrag: !dragEnabled,
                          ),
                          child: CustomScrollView(
                            controller: _scrollController,
                            slivers: [
                              if (splitIndex > 0)
                                SliverToBoxAdapter(
                                  child: buildLeadingColumn(
                                    padding: hasReorderableSection
                                        ? EdgeInsets.zero
                                        : EdgeInsets.only(
                                            bottom: widget.bottomPadding,
                                          ),
                                  ),
                                ),
                              if (hasDividerBeforeReorderable)
                                SliverToBoxAdapter(
                                  child: buildReorderableDivider(),
                                ),
                              if (hasReorderableSection)
                                buildReorderableSliver(),
                            ],
                          ),
                        );

                  return Stack(
                    children: [
                      content,
                      if (widget.selectedIndex >= 0 &&
                          widget.selectedIndex < widget.destinations.length)
                        _SelectionIndicator(
                          color: colors.indicator,
                          index: widget.selectedIndex,
                          selectedId:
                              widget.destinations[widget.selectedIndex].key ??
                              widget.destinations[widget.selectedIndex].label,
                          visible:
                              !(_draggingReorderable &&
                                  widget.selectedIndex >= splitIndex),
                          start: sideInset,
                          stride: itemStride,
                          itemTops: itemTops,
                          scrollController: _scrollController,
                          pinnedSplitIndex: pinLeading ? splitIndex : null,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: _verticalInset),
        ],
      ),
    );
  }

  Widget _buildDestinationButton({
    required BuildContext context,
    required SidebarDestination destination,
    required _SidebarColors colors,
    required double itemHeight,
    required double sideInset,
    required bool selected,
    required String tooltip,
    required double rowWidth,
    required double iconInset,
    required TextStyle labelStyle,
    required double labelOpacity,
    required bool useKey,
    required VoidCallback onTap,
  }) {
    Widget buildButton(BuildContext buttonContext) => _SidebarButton(
      key: useKey ? (destination.key ?? ValueKey(destination.label)) : null,
      colors: colors,
      height: itemHeight,
      sideInset: sideInset,
      selected: selected,
      tooltip: tooltip,
      onTap: destination.onTap != null
          ? () => destination.onTap!(buttonContext)
          : onTap,
      child: _DestinationRow(
        destination: destination,
        selected: selected,
        width: rowWidth,
        iconInset: iconInset,
        style: labelStyle,
        labelOpacity: labelOpacity,
      ),
    );
    final button = destination.onTap != null
        ? Builder(builder: buildButton)
        : buildButton(context);
    return destination.itemWrapper?.call(context, button) ?? button;
  }
}

class _SidebarScrollBehavior extends HiddenBarScrollBehavior {
  const _SidebarScrollBehavior({required this.allowPointerDrag});

  final bool allowPointerDrag;

  @override
  Set<PointerDeviceKind> get dragDevices => allowPointerDrag
      ? super.dragDevices
      : super.dragDevices
            .where((kind) => !_directDragKinds.contains(kind))
            .toSet();

  @override
  bool shouldNotify(covariant _SidebarScrollBehavior oldDelegate) =>
      oldDelegate.allowPointerDrag != allowPointerDrag;
}

class _SidebarDragProxyScope extends InheritedWidget {
  const _SidebarDragProxyScope({
    required this.animation,
    required super.child,
  });

  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_SidebarDragProxyScope>()
      ?.animation;

  @override
  bool updateShouldNotify(covariant _SidebarDragProxyScope oldWidget) =>
      !identical(animation, oldWidget.animation);
}

class _ThresholdVerticalPointerState extends MultiDragPointerState {
  _ThresholdVerticalPointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
    this.slop,
  );

  final double slop;

  @override
  void checkForResolutionAfterMove() {
    assert(pendingDelta != null);
    final delta = pendingDelta!;
    if (delta.dy.abs() > slop && delta.dy.abs() >= delta.dx.abs()) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    starter(initialPosition);
  }
}

class _ThresholdVerticalMultiDragRecognizer extends MultiDragGestureRecognizer {
  _ThresholdVerticalMultiDragRecognizer({
    required this.slop,
    super.debugOwner,
  });

  final double slop;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    return _ThresholdVerticalPointerState(
      event.position,
      event.kind,
      gestureSettings,
      slop,
    );
  }

  @override
  String get debugDescription => 'sidebar vertical reorder drag';
}

class _SidebarReorderDragListener extends StatelessWidget {
  const _SidebarReorderDragListener({
    super.key,
    required this.index,
    required this.enabled,
    required this.child,
  });

  final int index;
  final bool enabled;
  final Widget child;

  void _handlePointerDown(BuildContext context, PointerDownEvent event) {
    if (_directDragKinds.contains(event.kind) &&
        event.buttons != kPrimaryButton) {
      return;
    }
    final recognizer = _directDragKinds.contains(event.kind)
        ? _ThresholdVerticalMultiDragRecognizer(
            slop: _reorderDragSlop,
            debugOwner: this,
          )
        : DelayedMultiDragGestureRecognizer(debugOwner: this);
    SliverReorderableList.maybeOf(context)?.startItemDragReorder(
      index: index,
      event: event,
      recognizer: recognizer
        ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) => _handlePointerDown(context, event),
      child: child,
    );
  }
}

class _SidebarButton extends StatelessWidget {
  const _SidebarButton({
    super.key,
    required this.colors,
    required this.height,
    required this.sideInset,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.selected,
    this.tooltipIsLabel = false,
  });

  final _SidebarColors colors;
  final double height;
  final double sideInset;
  final bool? selected;
  final String tooltip;
  final bool tooltipIsLabel;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dragAnimation = _SidebarDragProxyScope.maybeOf(context);
    Widget content = FocusRing(
      shape: _itemShape,
      child: PressRegion(
        onTap: onTap,
        shape: _itemShape,
        fill: selected == true ? colors.selectedFill : null,
        overlay: colors.overlay,
        mouseCursor: SystemMouseCursors.basic,
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: !tooltipIsLabel,
          child: IconTheme.merge(
            data: IconThemeData(size: _iconSize, color: colors.icon),
            child: SizedBox(height: height, child: child),
          ),
        ),
      ),
    );

    if (dragAnimation != null) {
      content = AnimatedBuilder(
        animation: dragAnimation,
        builder: (context, child) {
          final t = Curves.easeOutCubic.transform(dragAnimation.value);
          final colorScheme = context.colorScheme;
          return Transform.scale(
            scale: lerpDouble(1.0, 1.02, t)!,
            child: Surface(
              color: colorScheme.surfaceContainerHigh,
              shape: _itemShape,
              elevation: lerpDouble(0, 6, t)!,
              shadowColor: colorScheme.shadow,
              child: child!,
            ),
          );
        },
        child: content,
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: sideInset,
        vertical: _itemGap / 2,
      ),
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        child: content,
      ),
    );
  }
}

bool _fitsOneLine(
  BuildContext context,
  String text,
  TextStyle? style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: width);
  final fits = !painter.didExceedMaxLines;
  painter.dispose();
  return fits;
}

/// The row lays out at the expanded width whatever the pane's current width,
/// so the label is clipped rather than reflowed while the pane animates.
class _DestinationRow extends StatelessWidget {
  const _DestinationRow({
    required this.destination,
    required this.selected,
    required this.width,
    required this.iconInset,
    required this.style,
    required this.labelOpacity,
  });

  final SidebarDestination destination;
  final bool selected;
  final double width;
  final double iconInset;
  final TextStyle? style;
  final double labelOpacity;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        minWidth: width,
        maxWidth: width,
        child: Row(
          children: [
            SizedBox(width: iconInset),
            if (destination.leading != null)
              SizedBox.square(
                dimension: _iconSize,
                child: destination.leading!,
              )
            else
              AnimatedGlyph(glyph: destination.glyph!, filled: selected),
            const SizedBox(width: _labelGap),
            Expanded(
              child: Opacity(
                opacity: labelOpacity,
                alwaysIncludeSemantics: true,
                child: Text(
                  destination.label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            const SizedBox(width: _labelGap),
          ],
        ),
      ),
    );
  }
}

/// The indicator moves by stretching toward the new row before its trailing
/// edge catches up, rather than sliding at a fixed size.
class _SelectionIndicator extends StatefulWidget {
  const _SelectionIndicator({
    required this.color,
    required this.index,
    required this.selectedId,
    required this.visible,
    required this.start,
    required this.stride,
    required this.itemTops,
    required this.scrollController,
    this.pinnedSplitIndex,
  });

  final Color color;
  final int index;
  final Object selectedId;
  final bool visible;
  final double start;
  final double stride;
  final List<double> itemTops;
  final ScrollController scrollController;
  final int? pinnedSplitIndex;

  @override
  State<_SelectionIndicator> createState() => _SelectionIndicatorState();
}

class _SelectionIndicatorState extends State<_SelectionIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _indicatorDuration,
    value: 1,
  );
  late int _fromIndex = widget.index;
  late double _fromVisualTop = _visualTopOf(
    widget,
    widget.index,
    _currentScrollOffset(),
  );

  double _currentScrollOffset() => widget.scrollController.positions.length == 1
      ? widget.scrollController.offset
      : 0.0;

  @override
  void didUpdateWidget(covariant _SelectionIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final scrollOffset = _currentScrollOffset();
    if (oldWidget.index != widget.index) {
      if (oldWidget.selectedId == widget.selectedId) {
        _fromIndex = widget.index;
        _fromVisualTop = _visualTopOf(widget, widget.index, scrollOffset);
        _controller.value = 1;
      } else {
        var startTop = _visualTopOf(oldWidget, oldWidget.index, scrollOffset);
        final oldSplit = oldWidget.pinnedSplitIndex;
        if (oldSplit != null &&
            oldWidget.index >= oldSplit &&
            oldSplit < oldWidget.itemTops.length) {
          final viewportTop = oldWidget.itemTops[oldSplit];
          if (startTop < viewportTop) {
            startTop = viewportTop;
          }
        }
        _fromIndex = oldWidget.index;
        _fromVisualTop = startTop;
        _controller.forward(from: 0);
      }
    } else if (oldWidget.pinnedSplitIndex != widget.pinnedSplitIndex) {
      _fromIndex = widget.index;
      _fromVisualTop = _visualTopOf(widget, widget.index, scrollOffset);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static double _topOf(_SelectionIndicator widget, int index) {
    final base = index >= 0 && index < widget.itemTops.length
        ? widget.itemTops[index]
        : index * widget.stride;
    return base + (widget.stride - _indicatorHeight) / 2;
  }

  static double _visualTopOf(
    _SelectionIndicator widget,
    int index,
    double scrollOffset,
  ) {
    final base = _topOf(widget, index);
    final split = widget.pinnedSplitIndex;
    if (split == null || index >= split) {
      return base - scrollOffset;
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final split = widget.pinnedSplitIndex;
    final viewportTop = split != null && split < widget.itemTops.length
        ? widget.itemTops[split]
        : 0.0;

    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: Listenable.merge([_controller, widget.scrollController]),
          builder: (context, child) {
            final scrollOffset = _currentScrollOffset();
            final t = _controller.value;
            final from = _fromVisualTop;
            final to = _visualTopOf(widget, widget.index, scrollOffset);
            final lead = Curves.easeOutCubic.transform(math.min(1, t / 0.6));
            final trail = Curves.easeInOutCubic.transform(
              math.max(0, (t - 0.35) / 0.65),
            );
            final (top, bottom) = to >= from
                ? (lerpDouble(from, to, trail)!, lerpDouble(from, to, lead)!)
                : (lerpDouble(from, to, lead)!, lerpDouble(from, to, trail)!);
            final clipToScrollViewport =
                split != null &&
                widget.index >= split &&
                (t >= 1.0 || _fromIndex >= split);

            final indicator = Stack(
              children: [
                PositionedDirectional(
                  start: widget.start,
                  top: top,
                  width: _indicatorWidth,
                  height: bottom - top + _indicatorHeight,
                  child: child!,
                ),
              ],
            );

            if (!clipToScrollViewport) return indicator;
            return ClipRect(
              clipper: _TopClipper(viewportTop),
              child: indicator,
            );
          },
          child: AnimatedOpacity(
            opacity: widget.visible ? 1 : 0,
            duration: const Duration(milliseconds: 120),
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: widget.color,
                shape: AppShape.full,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopClipper extends CustomClipper<Rect> {
  const _TopClipper(this.top);

  final double top;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, top, size.width, size.height);

  @override
  bool shouldReclip(covariant _TopClipper oldClipper) => oldClipper.top != top;
}
