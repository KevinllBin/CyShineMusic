import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/l10n.dart';

import 'focus.dart';
import 'popup.dart';
import 'sortable.dart';
import 'surface.dart';

const _touchDevices = {
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

typedef ContextMenuItemsBuilder =
    List<PopupMenuItem> Function(BuildContext context);

/// Opens a PrismUI [PopupMenu] anchored at [globalPosition].
///
/// The menu automatically clamps inside the viewport and supports nested
/// submenus, Liquid Glass surfaces, and keyboard / outside-tap dismissal.
Future<void> showContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<PopupMenuItem> items,
  PopupPlacement placement = PopupPlacement.belowPoint,
  Rect? avoid,
  bool useRootNavigator = false,
  int? maxVisibleItems,
}) {
  final navigator = Navigator.maybeOf(
    context,
    rootNavigator: useRootNavigator,
  );
  final navigatorBox = navigator?.context.findRenderObject();
  if (items.isEmpty ||
      navigator == null ||
      navigatorBox is! RenderBox ||
      !navigatorBox.hasSize) {
    return Future<void>.value();
  }
  final point = navigatorBox.globalToLocal(globalPosition);
  final route = AnchoredPopupRoute<void>(
    barrierLabel: UiLocalizations.of(context).close,
    placement: placement,
    elevated: ElevatedSurfaceTheme.isIn(context),
    anchorOf: () => point & Size.zero,
    avoid: avoid,
    builder: (_) => PopupMenu(
      items: items,
      maxVisibleItems: maxVisibleItems,
    ),
  );
  return navigator.push(route);
}

/// Wraps [child] so desktop right-click (secondary mouse button), optional
/// touch long-press, and keyboard menu keys open a PrismUI [PopupMenu] at the
/// pointer location.
///
/// Prefer [itemsBuilder] inside scrollable lists so menu items are constructed
/// lazily only when the user actually opens the menu.
class ContextMenuArea extends StatefulWidget {
  const ContextMenuArea({
    super.key,
    this.items,
    this.itemsBuilder,
    this.enabled = true,
    this.enableLongPress = false,
    this.useRootNavigator = false,
    this.maxVisibleItems,
    this.onMenuOpened,
    this.onMenuClosed,
    required this.child,
  });

  final List<PopupMenuItem>? items;
  final ContextMenuItemsBuilder? itemsBuilder;
  final bool enabled;
  final bool enableLongPress;
  final bool useRootNavigator;
  final int? maxVisibleItems;
  final VoidCallback? onMenuOpened;
  final VoidCallback? onMenuClosed;
  final Widget child;

  @override
  State<ContextMenuArea> createState() => _ContextMenuAreaState();
}

class _ContextMenuAreaState extends State<ContextMenuArea> {
  static int? _lastHandledPointer;
  static Duration? _lastHandledTimestamp;

  int? _secondaryPointer;
  Offset _secondaryDownPosition = Offset.zero;
  AnchoredPopupRoute<void>? _activeMenu;

  bool get _canOpen =>
      widget.enabled &&
      (widget.itemsBuilder != null ||
          (widget.items != null && widget.items!.isNotEmpty)) &&
      !SortableItem.isSorting(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_canOpen) _closeActiveMenu();
  }

  @override
  void didUpdateWidget(ContextMenuArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_canOpen) _closeActiveMenu();
  }

  @override
  void dispose() {
    _closeActiveMenu();
    super.dispose();
  }

  void _closeActiveMenu() {
    final menu = _activeMenu;
    if (menu == null) return;
    _activeMenu = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (menu.isCurrent) {
        menu.navigator?.pop();
      }
    });
  }

  void _open(Offset globalPosition, {bool avoid = false}) {
    if (!_canOpen) return;
    final items = widget.itemsBuilder?.call(context) ?? widget.items;
    if (items == null || items.isEmpty) return;

    final navigator = Navigator.maybeOf(
      context,
      rootNavigator: widget.useRootNavigator,
    );
    final navigatorBox = navigator?.context.findRenderObject();
    final box = context.findRenderObject();
    if (navigator == null ||
        navigatorBox is! RenderBox ||
        !navigatorBox.hasSize ||
        box is! RenderBox ||
        !box.hasSize) {
      return;
    }

    final point = navigatorBox.globalToLocal(globalPosition);
    final rowRect = MatrixUtils.transformRect(
      box.getTransformTo(navigatorBox),
      Offset.zero & box.size,
    );
    final menu = _activeMenu = AnchoredPopupRoute<void>(
      barrierLabel: UiLocalizations.of(context).close,
      placement: PopupPlacement.belowPoint,
      elevated: ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => point & Size.zero,
      avoid: avoid ? rowRect : null,
      builder: (_) => PopupMenu(
        items: items,
        maxVisibleItems: widget.maxVisibleItems,
      ),
    );
    widget.onMenuOpened?.call();
    unawaited(
      navigator.push(menu).whenComplete(() {
        if (identical(_activeMenu, menu)) {
          _activeMenu = null;
        }
        widget.onMenuClosed?.call();
      }),
    );
  }

  void _openAtAnchor() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _open(box.localToGlobal(box.size.bottomLeft(Offset.zero)), avoid: true);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!_canOpen) return;
    if (event.buttons & kSecondaryMouseButton != 0 &&
        _secondaryPointer == null) {
      _secondaryPointer = event.pointer;
      _secondaryDownPosition = event.position;
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _secondaryPointer) return;
    if ((event.position - _secondaryDownPosition).distance > kTouchSlop) {
      _secondaryPointer = null;
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _secondaryPointer) return;
    _secondaryPointer = null;
    if (_lastHandledPointer == event.pointer &&
        _lastHandledTimestamp == event.timeStamp) {
      return;
    }
    _lastHandledPointer = event.pointer;
    _lastHandledTimestamp = event.timeStamp;
    _open(event.position);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer == _secondaryPointer) {
      _secondaryPointer = null;
    }
  }

  KeyEventResult _handleKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed)) {
      if (event is KeyDownEvent) {
        _openAtAnchor();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _canOpen;
    Widget content = widget.child;
    if (enabled && widget.enableLongPress) {
      content = RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  debugOwner: this,
                  supportedDevices: _touchDevices,
                ),
                (recognizer) => recognizer.onLongPressStart = (details) {
                  Feedback.forLongPress(context);
                  _open(details.globalPosition, avoid: true);
                },
              ),
        },
        child: content,
      );
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: enabled ? (_, event) => _handleKey(event) : null,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: enabled ? _handlePointerDown : null,
        onPointerMove: enabled ? _handlePointerMove : null,
        onPointerUp: enabled ? _handlePointerUp : null,
        onPointerCancel: enabled ? _handlePointerCancel : null,
        child: content,
      ),
    );
  }
}

/// A touch long press, the menu key and, on a remote, a held select key keep
/// the menu clear of the row, which a finger or the focus highlight would
/// otherwise leave covered.
class ContextMenuRegion extends StatefulWidget {
  final List<PopupMenuItem>? menuItems;
  final Widget child;

  const ContextMenuRegion({super.key, this.menuItems, required this.child});

  @override
  State<ContextMenuRegion> createState() => _ContextMenuRegionState();
}

class _ContextMenuRegionState extends State<ContextMenuRegion> {
  Timer? _holdTimer;
  LogicalKeyboardKey? _heldKey;
  AnchoredPopupRoute<void>? _menu;

  bool get _enabled {
    final items = widget.menuItems;
    return items != null &&
        items.isNotEmpty &&
        !SortableItem.isSorting(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _closeUnlessEnabled();
  }

  @override
  void didUpdateWidget(ContextMenuRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _closeUnlessEnabled();
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _closeMenu();
    super.dispose();
  }

  /// A row withdraws its menu while its item updates, which the open menu
  /// would otherwise still act on.
  void _closeUnlessEnabled() {
    if (_enabled) {
      return;
    }
    _holdTimer?.cancel();
    _heldKey = null;
    _closeMenu();
  }

  void _closeMenu() {
    final menu = _menu;
    if (menu == null) {
      return;
    }
    _menu = null;
    // This runs while the tree builds or unmounts, when nothing may pop.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (menu.isCurrent) {
        menu.navigator!.pop();
      }
    });
  }

  void _open(Offset globalPosition, {bool avoid = false}) {
    final items = widget.menuItems;
    final navigator = Navigator.maybeOf(context);
    final navigatorBox = navigator?.context.findRenderObject();
    final box = context.findRenderObject();
    if (items == null ||
        items.isEmpty ||
        navigator == null ||
        navigatorBox is! RenderBox ||
        box is! RenderBox ||
        !box.hasSize) {
      return;
    }
    final point = navigatorBox.globalToLocal(globalPosition);
    final rowRect = MatrixUtils.transformRect(
      box.getTransformTo(navigatorBox),
      Offset.zero & box.size,
    );
    final menu = _menu = AnchoredPopupRoute<void>(
      barrierLabel: UiLocalizations.of(context).close,
      placement: PopupPlacement.belowPoint,
      elevated: ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => point & Size.zero,
      avoid: avoid ? rowRect : null,
      builder: (_) => PopupMenu(items: items),
    );
    unawaited(
      navigator.push(menu).whenComplete(() {
        if (identical(_menu, menu)) {
          _menu = null;
        }
      }),
    );
  }

  void _openAtRow() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return;
    }
    _open(box.localToGlobal(box.size.bottomLeft(Offset.zero)), avoid: true);
  }

  // Swallows the rest of the hold, which would otherwise repeat into the menu
  // as presses of its first item.
  void _handleHold() {
    final key = _heldKey;
    _heldKey = null;
    KeyEventResult swallow(KeyEvent event) {
      if (event.logicalKey != key) {
        return KeyEventResult.ignored;
      }
      if (event is KeyUpEvent) {
        FocusManager.instance.removeEarlyKeyEventHandler(swallow);
      }
      return KeyEventResult.handled;
    }

    FocusManager.instance.addEarlyKeyEventHandler(swallow);
    _openAtRow();
  }

  KeyEventResult _handleRemoteSelect(KeyEvent event) {
    final key = event.logicalKey;
    switch (event) {
      case KeyDownEvent():
        _heldKey = key;
        _holdTimer?.cancel();
        _holdTimer = Timer(kLongPressTimeout, _handleHold);
      case KeyRepeatEvent():
        if (key != _heldKey) {
          return KeyEventResult.ignored;
        }
      case KeyUpEvent():
        if (key != _heldKey) {
          return KeyEventResult.ignored;
        }
        _heldKey = null;
        _holdTimer?.cancel();
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused != null) {
          Actions.maybeInvoke(focused, const ActivateIntent());
        }
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _handleKey(KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu ||
        (key == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed)) {
      if (event is KeyDownEvent) {
        _openAtRow();
      }
      return KeyEventResult.handled;
    }
    if (remoteSelectKeys.contains(key) &&
        RemoteFocusAdapter.isEnabledOf(context)) {
      return _handleRemoteSelect(event);
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: enabled ? (_, event) => _handleKey(event) : null,
      child: RawGestureDetector(
        gestures: {
          if (enabled) ...{
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  () => TapGestureRecognizer(debugOwner: this),
                  (recognizer) =>
                      recognizer.onSecondaryTapUp = (details) =>
                          _open(details.globalPosition),
                ),
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(
                    debugOwner: this,
                    supportedDevices: _touchDevices,
                  ),
                  (recognizer) => recognizer.onLongPressStart = (details) {
                    Feedback.forLongPress(context);
                    _open(details.globalPosition, avoid: true);
                  },
                ),
          },
        },
        child: widget.child,
      ),
    );
  }
}
