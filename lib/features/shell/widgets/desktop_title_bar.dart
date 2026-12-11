import 'dart:async';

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
              if (widget.leading case final leading?)
                Padding(
                  padding: const EdgeInsets.only(left: 14),
                  child: leading,
                ),
              const Spacer(),
              if (widget.trailing != null) ...[
                widget.trailing!,
                const SizedBox(width: 6),
              ],
              if (DesktopWindowService.isSupported) ...[
                _WindowCaptionButton(
                  tooltip: '最小化',
                  glyph: CaptionGlyph.minimize,
                  foregroundColor: fg,
                  onPressed: () => unawaited(DesktopWindowService.minimize()),
                ),
                _WindowCaptionButton(
                  tooltip: _maximized ? '还原' : '最大化',
                  glyph: _maximized
                      ? CaptionGlyph.restore
                      : CaptionGlyph.maximize,
                  foregroundColor: fg,
                  onPressed: _toggleMaximize,
                ),
                _WindowCaptionButton(
                  tooltip: '关闭',
                  glyph: CaptionGlyph.close,
                  foregroundColor: fg,
                  isClose: true,
                  onPressed: () => unawaited(DesktopWindowService.close()),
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

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    required this.tooltip,
    required this.glyph,
    required this.foregroundColor,
    required this.onPressed,
    this.isClose = false,
  });

  final String tooltip;
  final CaptionGlyph glyph;
  final Color foregroundColor;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final activeBg = widget.isClose
        ? (_pressed ? const Color(0xFFC42B1C) : const Color(0xFFE81123))
        : widget.foregroundColor.withValues(alpha: _pressed ? 0.12 : 0.08);
    final iconColor = (_hovered || _pressed) && widget.isClose
        ? Colors.white
        : widget.foregroundColor.withValues(
            alpha: (_hovered || _pressed) ? 1.0 : 0.82,
          );

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            width: _kCaptionButtonWidth,
            height: double.infinity,
            color: (_hovered || _pressed) ? activeBg : Colors.transparent,
            alignment: Alignment.center,
            child: IconTheme(
              data: IconThemeData(color: iconColor),
              child: CaptionIcon(widget.glyph),
            ),
          ),
        ),
      ),
    );
  }
}
