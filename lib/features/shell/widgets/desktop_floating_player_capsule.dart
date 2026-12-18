import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/music_player_glyphs.dart';
import '../../../theme/app_motion.dart';
import '../../player/player_controller.dart';
import '../../player/widgets/desktop_player_controls.dart';
import '../../player/widgets/player_quality_sheet.dart';
import '../desktop_shortcuts.dart';
import '../player_pull_scope.dart';
import '../player_transition.dart';
import 'desktop_bottom_player_bar.dart';
import 'desktop_capsule_controls.dart';
import 'desktop_capsule_disc.dart';
import 'desktop_capsule_progress_arc.dart';
import 'desktop_playback_queue_popup.dart';
import 'desktop_window_visibility.dart';

const double _kCapsuleHeight = 64;
const double _kCapsuleMaxWidth = 800;
const double _kScrubberOuterMargin = 8;
const double _kDiscInset = 8;
const double _kCapsuleCoverSize = _kCapsuleHeight - _kDiscInset * 2; // 48
// Square covers sit slightly smaller and inset further right so their rounded
// corners clear the pill's 32dp left semicircle and top progress arc cleanly.
const double _kCapsuleSquareCoverSize = 44;
const double _kCapsuleSquareCoverLeft = 16;
const double _kCapsuleSquareCornerRadius = 8;
// Every control owns one 48dp slot. Play sits on the capsule's centre line,
// and the last right-hand slot is concentric with the right end cap the same
// way the cover is with the left one.
const double _kSlot = 48;
const double _kInfoLeft = _kDiscInset + _kCapsuleCoverSize + 8;
const double _kInfoLeftInPlayer = 24;
const double _kInfoGap = 12;

/// Both desktop bar styles share the disc, transport, menus and keyboard
/// actions. Only the surface, spacing and progress track change when docked.
///
/// - Flat stadium card (`800 x 64`, hairline outline, no drop shadow) with a
///   small vinyl record concentric with the left end cap and a faded mirror
///   reflection running below it. The record steps aside in the full player,
///   where the large vinyl disc is already on stage.
/// - Controls sit on a strict 48dp grid: transport centred on the capsule,
///   more / quality / volume closing on the right end cap.
/// - Minimalist at rest; controls fade in on hover.
/// - Clicking the capsule opens the full player, and clicking it again there
///   returns. Right-clicking anywhere opens a PrismUI [prism.ContextMenuArea].
/// - Top-edge progress scrubber with a glowing pointer dot and floating time
///   tooltip (`00:25`) on hover or drag.
class DesktopFloatingPlayerCapsule extends ConsumerStatefulWidget {
  const DesktopFloatingPlayerCapsule({
    super.key,
    required this.onOpenPlayer,
    required this.onDismissPlayer,
    this.onToggleQueue,
    this.inFullPlayer = false,
    this.docked = false,
  });

  /// Shared with the opening animation so it starts on the same surface.
  static Color shellFill(prism.ColorScheme scheme, {required bool docked}) {
    if (!docked &&
        defaultTargetPlatform == TargetPlatform.windows &&
        scheme.brightness == Brightness.light) {
      return Colors.white;
    }
    return prism.SurfaceLevel.floatingOf(scheme).colorOf(scheme);
  }

  final bool docked;
  final VoidCallback onOpenPlayer;
  final VoidCallback onDismissPlayer;

  /// Legacy callback for callers that own the queue action. The desktop shell
  /// leaves it null so this capsule opens its anchored PrismUI queue popup.
  final VoidCallback? onToggleQueue;
  final bool inFullPlayer;

  @override
  ConsumerState<DesktopFloatingPlayerCapsule> createState() =>
      DesktopFloatingPlayerCapsuleState();
}

class DesktopFloatingPlayerCapsuleState
    extends ConsumerState<DesktopFloatingPlayerCapsule> {
  final _capsuleKey = GlobalKey();
  final _moreKey = GlobalKey();
  final _qualityKey = GlobalKey();
  final _queueKey = GlobalKey();
  bool _hovered = false;
  int _activePopupCount = 0;
  double? _dragFraction;
  prism.AnchoredPopupRoute<void>? _queueRoute;

  bool get _controlsRevealed =>
      _hovered || _activePopupCount > 0 || _dragFraction != null;

  void _setPopupOpen(bool open) {
    if (!mounted) return;
    setState(() {
      _activePopupCount = math.max(0, _activePopupCount + (open ? 1 : -1));
    });
  }

  void _togglePlayer() {
    if (widget.inFullPlayer) {
      widget.onDismissPlayer();
    } else {
      widget.onOpenPlayer();
    }
  }

  Rect? _capsuleRectIn(RenderBox navigatorBox) {
    final capsuleBox = _capsuleKey.currentContext?.findRenderObject();
    if (capsuleBox is! RenderBox || !capsuleBox.hasSize) return null;
    final origin = capsuleBox.localToGlobal(
      Offset.zero,
      ancestor: navigatorBox,
    );
    return origin & capsuleBox.size;
  }

  bool _dismissQueueIfCurrent() {
    final route = _queueRoute;
    if (route == null || !route.isCurrent) return false;
    route.navigator?.pop();
    return true;
  }

  void _openQueuePopup() {
    final legacyCallback = widget.onToggleQueue;
    if (legacyCallback != null) {
      legacyCallback();
      return;
    }
    if (_dismissQueueIfCurrent()) return;
    final box = _queueKey.currentContext?.findRenderObject();
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    final navigatorBox = navigator?.context.findRenderObject();
    if (box is! RenderBox ||
        !box.hasSize ||
        navigator == null ||
        navigatorBox is! RenderBox ||
        !navigatorBox.hasSize) {
      return;
    }
    final buttonOrigin = box.localToGlobal(Offset.zero, ancestor: navigatorBox);
    final buttonRect = buttonOrigin & box.size;
    final avoidRect = _capsuleRectIn(navigatorBox) ?? buttonRect;
    final safeTop = MediaQuery.paddingOf(context).top + 16;
    final maxHeight = math.min(
      DesktopPlaybackQueuePopup.defaultMaxHeight,
      math.max(160.0, avoidRect.top - 8 - safeTop),
    );
    final anchorX =
        buttonRect.center.dx - DesktopPlaybackQueuePopup.preferredWidth / 2;
    final shortcuts = ref.read(desktopShortcutsProvider);
    final route = prism.AnchoredPopupRoute<void>(
      barrierLabel: '关闭播放队列',
      placement: prism.PopupPlacement.belowPoint,
      elevated: prism.ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => Offset(anchorX, avoidRect.top - 8) & Size.zero,
      avoid: avoidRect,
      // The modal route owns focus outside the shell's shortcut scope.
      builder: (_) => Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent || event.synthesized) {
            return KeyEventResult.ignored;
          }
          final key = DesktopKey.fromEvent(event);
          if (key == null ||
              (key != shortcuts.local(DesktopAction.queue) &&
                  key != shortcuts.local(DesktopAction.back))) {
            return KeyEventResult.ignored;
          }
          _dismissQueueIfCurrent();
          return KeyEventResult.handled;
        },
        child: DesktopPlaybackQueuePopup(maxHeight: maxHeight),
      ),
    );
    _queueRoute = route;
    _setPopupOpen(true);
    unawaited(
      navigator.push(route).whenComplete(() {
        if (identical(_queueRoute, route)) _queueRoute = null;
        _setPopupOpen(false);
      }),
    );
  }

  /// Opens or closes the same anchored queue popup used by the queue button.
  /// The shell uses this for the queue shortcut so keyboard and pointer actions
  /// share one route and one visual treatment.
  void toggleQueuePopup() => _openQueuePopup();

  void _seekToFraction(double fraction, Duration duration) {
    if (duration <= Duration.zero) return;
    final targetMs = (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
        .round();
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: targetMs)),
    );
  }

  List<prism.PopupMenuItem> _buildMenuItems(BuildContext menuContext) {
    return buildDesktopPlayerMenuItems(context: menuContext, ref: ref);
  }

  void _openAnchoredContextMenu(
    GlobalKey anchorKey,
    List<prism.PopupMenuItem> items,
  ) {
    if (items.isEmpty) return;
    final box = anchorKey.currentContext?.findRenderObject();
    final navigator = Navigator.maybeOf(context, rootNavigator: true);
    final navigatorBox = navigator?.context.findRenderObject();
    if (box is! RenderBox ||
        !box.hasSize ||
        navigator == null ||
        navigatorBox is! RenderBox ||
        !navigatorBox.hasSize) {
      return;
    }
    final buttonOrigin = box.localToGlobal(Offset.zero, ancestor: navigatorBox);
    final buttonRect = buttonOrigin & box.size;
    final avoidRect = _capsuleRectIn(navigatorBox) ?? buttonRect;
    final anchorGlobal = navigatorBox.localToGlobal(
      Offset(buttonRect.center.dx, avoidRect.top - 8),
    );
    _setPopupOpen(true);
    unawaited(
      prism
          .showContextMenu(
            context: context,
            globalPosition: anchorGlobal,
            avoid: avoidRect,
            useRootNavigator: true,
            items: items,
          )
          .whenComplete(() => _setPopupOpen(false)),
    );
  }

  void _openMoreMenu() {
    _openAnchoredContextMenu(
      _moreKey,
      buildDesktopCapsuleMoreMenuItems(
        context: context,
        ref: ref,
        inFullPlayer: widget.inFullPlayer,
      ),
    );
  }

  void _openQualityMenu(PlayerTrack track) {
    _openAnchoredContextMenu(
      _qualityKey,
      buildDesktopCapsuleQualityMenuItems(
        context: context,
        ref: ref,
        track: track,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(
      playerControllerProvider.select(
        (s) => (
          track: s.track,
          loading: s.loading,
          hasOtherTracks: s.queue.length > 1,
          buffering: s.buffering,
          playing: s.playing,
          ended: s.processingState == PlayerProcessingState.completed,
          playbackMode: s.playbackMode,
        ),
      ),
    );

    if (vm.track == null && !vm.loading) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final shellPalette = _CapsulePalette.shell(
      prism.Theme.of(context).colorScheme,
      docked: widget.docked,
    );
    final inFullPlayer = widget.inFullPlayer;
    final revealed = _controlsRevealed;
    final controller = ref.read(playerControllerProvider.notifier);
    final track = vm.track;
    final canControl = track != null && !vm.loading;
    final canSkip =
        canControl ||
        (defaultTargetPlatform == TargetPlatform.windows &&
            track != null &&
            vm.hasOtherTracks);
    final shortcuts = ref.watch(
      desktopShortcutsProvider.select(
        (s) => (
          previous: s.tooltip(DesktopAction.previous, '上一首'),
          next: s.tooltip(DesktopAction.next, '下一首'),
          queue: s.tooltip(DesktopAction.queue, '播放队列'),
          play: s.tooltip(DesktopAction.playPause, vm.playing ? '暂停' : '播放'),
        ),
      ),
    );
    final qualityBadge = desktopQualityBadgeText(track);
    final canSwitchQuality =
        track != null &&
        !track.isLocal &&
        !vm.loading &&
        availablePlaybackQualityOptions(track).length > 1;

    Widget slot(Widget child) => SizedBox(
      width: _kSlot,
      child: Center(child: child),
    );

    final transition = PlayerTransitionScope.maybeOf(context);
    final pull = inFullPlayer ? null : PlayerPullScope.maybeOf(context);
    final docked = widget.docked;
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final useSquareCapsuleLayout = !docked && square;
    final height = docked ? kDesktopBottomPlayerBarHeight : _kCapsuleHeight;
    final margin = docked ? 0.0 : _kScrubberOuterMargin;
    final coverSize = useSquareCapsuleLayout
        ? _kCapsuleSquareCoverSize
        : _kCapsuleCoverSize;
    final discLeft = docked
        ? 16.0
        : useSquareCapsuleLayout
        ? _kCapsuleSquareCoverLeft
        : _kDiscInset;
    final rowTop = docked ? kDesktopBottomProgressHeight : 0.0;

    Widget buildCapsule(double immersion) {
      final clampedImmersion = immersion.clamp(0.0, 1.0);
      // Match the capsule chrome to the blooming flowing-light backdrop early
      // on open and melt it smoothly back to shell colours as the closing card
      // turns translucent around the pill.
      final surfaceImmersion = transition != null
          ? PlayerMotion.interval(clampedImmersion, 0.0, 0.32)
          : clampedImmersion;
      final palette = _CapsulePalette.lerp(
        shellPalette,
        _CapsulePalette.player(revealed: revealed),
        surfaceImmersion,
      );
      final fg = palette.foreground;
      final muted = palette.muted;
      final infoProgress = PlayerMotion.interval(clampedImmersion, 0.0, 0.55);
      final flying = transition?.flying ?? false;
      final reflectionOpacity = flying
          ? 0.0
          : 1 - PlayerMotion.interval(clampedImmersion, 0.0, 0.14);
      // The spectrum rises into the artwork. Only its transparent seek
      // target extends beyond the top of the 74dp surface.
      final topMargin = docked && inFullPlayer
          ? kDesktopBottomWaveHitHeight
          : margin;
      return LayoutBuilder(
        builder: (context, constraints) {
          final available = constraints.hasBoundedWidth
              ? math.max(0.0, constraints.maxWidth - margin * 2)
              : _kCapsuleMaxWidth;
          final width = docked
              ? available
              : math.min(_kCapsuleMaxWidth, available);
          final transportLeft = width / 2 - _kSlot * 2.5;
          final infoLeft = lerpDouble(
            docked
                ? discLeft + coverSize + 16
                : useSquareCapsuleLayout
                ? discLeft + coverSize + 10
                : _kInfoLeft,
            docked ? discLeft : _kInfoLeftInPlayer,
            infoProgress,
          )!;
          final infoWidth = math.max(0.0, transportLeft - _kInfoGap - infoLeft);
          return SizedBox(
            width: width + margin * 2,
            height: height + topMargin,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: margin,
                  top: topMargin,
                  width: width,
                  height: height,
                  child: KeyedSubtree(
                    key: transition?.surfaceKey,
                    child: SizedBox(
                      key: _capsuleKey,
                      width: width,
                      height: height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(
                            child: docked
                                ? DesktopBottomPlayerSurface(
                                    key: const ValueKey(
                                      'desktop-bottom-player-bar',
                                    ),
                                    color: shellPalette.fill,
                                    immersion: surfaceImmersion,
                                  )
                                : _DesktopCapsuleSurface(
                                    key: const ValueKey(
                                      'desktop-floating-player-capsule',
                                    ),
                                    palette: palette,
                                    immersion: surfaceImmersion,
                                  ),
                          ),
                          Positioned.fill(
                            top: rowTop,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                if (transition != null || clampedImmersion < 1)
                                  Positioned(
                                    left: discLeft,
                                    top: (height - rowTop - coverSize) / 2,
                                    width: coverSize,
                                    height: coverSize,
                                    child: KeyedSubtree(
                                      key: transition?.miniCoverKey,
                                      child: clampedImmersion < 1
                                          ? DesktopCapsuleDisc(
                                              key: const ValueKey(
                                                'desktop-capsule-concentric-disc',
                                              ),
                                              track: track,
                                              size: coverSize,
                                              squareCornerRadius:
                                                  useSquareCapsuleLayout
                                                  ? _kCapsuleSquareCornerRadius
                                                  : null,
                                              faceOpacity: flying
                                                  ? 0
                                                  : (1 - clampedImmersion),
                                              faceScale: flying
                                                  ? 1
                                                  : (1 -
                                                        0.2 * clampedImmersion),
                                              reflectionOpacity:
                                                  reflectionOpacity,
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  ),
                                Positioned(
                                  left: infoLeft,
                                  top: 0,
                                  bottom: 0,
                                  width: infoWidth,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        track?.title ?? '正在加载...',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          height: 1.2,
                                          color: fg,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      _CapsuleSubtitle(
                                        inFullPlayer: inFullPlayer,
                                        artist: track?.artist ?? '',
                                        dragFraction: _dragFraction,
                                        color: muted,
                                      ),
                                    ],
                                  ),
                                ),
                                // Keep the press target behind the controls so
                                // volume, queue and transport never warm the page.
                                Positioned.fill(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapDown: pull == null
                                        ? null
                                        : (_) => pull.onWarm(),
                                    onTapCancel: pull?.onCancel,
                                    onTap: _togglePlayer,
                                  ),
                                ),
                                Positioned(
                                  left: transportLeft,
                                  top: 0,
                                  bottom: 0,
                                  width: _kSlot * 5,
                                  child: _CapsuleReveal(
                                    revealed: revealed,
                                    child: Row(
                                      children: [
                                        slot(
                                          DesktopCapsuleIconButton(
                                            tooltip: vm.playbackMode.label,
                                            prismGlyph:
                                                desktopPlaybackModeGlyph(
                                                  vm.playbackMode,
                                                ),
                                            color: fg,
                                            onPressed: track == null
                                                ? null
                                                : controller.cyclePlaybackMode,
                                          ),
                                        ),
                                        slot(
                                          DesktopCapsuleIconButton(
                                            tooltip: shortcuts.previous,
                                            glyph:
                                                DesktopTransportGlyph.previous,
                                            color: fg,
                                            onPressed: canSkip
                                                ? () => unawaited(
                                                    controller.playPrevious(),
                                                  )
                                                : null,
                                          ),
                                        ),
                                        slot(
                                          DesktopCapsulePlayButton(
                                            tooltip: shortcuts.play,
                                            playing: vm.playing,
                                            loading: vm.loading || vm.buffering,
                                            ended: vm.ended,
                                            color: fg,
                                            onPressed: canControl
                                                ? () => unawaited(
                                                    vm.ended
                                                        ? controller.replay()
                                                        : controller.toggle(),
                                                  )
                                                : null,
                                          ),
                                        ),
                                        slot(
                                          DesktopCapsuleIconButton(
                                            tooltip: shortcuts.next,
                                            glyph: DesktopTransportGlyph.next,
                                            color: fg,
                                            onPressed: canSkip
                                                ? () => unawaited(
                                                    controller.playNext(),
                                                  )
                                                : null,
                                          ),
                                        ),
                                        slot(
                                          KeyedSubtree(
                                            key: _queueKey,
                                            child: DesktopCapsuleIconButton(
                                              key: const ValueKey(
                                                'desktop-capsule-queue',
                                              ),
                                              tooltip: shortcuts.queue,
                                              icon: Icons
                                                  .format_list_bulleted_rounded,
                                              color: fg,
                                              size: 22,
                                              onPressed: _openQueuePopup,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: _kDiscInset,
                                  top: 0,
                                  bottom: 0,
                                  width: _kSlot * 3,
                                  child: _CapsuleReveal(
                                    revealed: revealed,
                                    child: Row(
                                      children: [
                                        slot(
                                          KeyedSubtree(
                                            key: _moreKey,
                                            child: DesktopCapsuleIconButton(
                                              key: const ValueKey(
                                                'desktop-capsule-more',
                                              ),
                                              tooltip: '更多操作',
                                              prismGlyph:
                                                  MusicPlayerGlyphs.more,
                                              color: fg,
                                              size: 20,
                                              onPressed: _openMoreMenu,
                                            ),
                                          ),
                                        ),
                                        slot(
                                          qualityBadge.isEmpty
                                              ? const SizedBox.shrink()
                                              : KeyedSubtree(
                                                  key: _qualityKey,
                                                  child: DesktopCapsuleLabeledButton(
                                                    key: const ValueKey(
                                                      'desktop-capsule-quality',
                                                    ),
                                                    tooltip: canSwitchQuality
                                                        ? '音质：$qualityBadge · 点击切换'
                                                        : '当前音质：$qualityBadge',
                                                    icon: Icons
                                                        .graphic_eq_rounded,
                                                    label: qualityBadge,
                                                    color: fg,
                                                    labelColor: muted,
                                                    enabled: canSwitchQuality,
                                                    onPressed: canSwitchQuality
                                                        ? () =>
                                                              _openQualityMenu(
                                                                track,
                                                              )
                                                        : null,
                                                  ),
                                                ),
                                        ),
                                        slot(
                                          RepaintBoundary(
                                            child: DesktopVolumeButton(
                                              key: const ValueKey(
                                                'desktop-capsule-volume',
                                              ),
                                              foregroundColor: fg,
                                              labelColor: muted,
                                              showPercentageBelow: true,
                                              onOpenChanged: _setPopupOpen,
                                              avoidRectOf: _capsuleRectIn,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (docked)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: topMargin + 12,
                    child: DesktopBottomPlayerProgress(
                      color: fg,
                      inFullPlayer: inFullPlayer,
                      immersion: clampedImmersion,
                      enabled: canControl,
                      dragFraction: _dragFraction,
                      onDragChanged: (v) => setState(() => _dragFraction = v),
                      onSeek: _seekToFraction,
                    ),
                  )
                else
                  Positioned.fill(
                    child: DesktopCapsuleArcScrubber(
                      darkChrome:
                          (transition != null
                              ? surfaceImmersion > 0.45
                              : inFullPlayer) ||
                          scheme.brightness == Brightness.dark,
                      capsuleHovered: revealed,
                      dragFraction: _dragFraction,
                      outerHitMargin: _kScrubberOuterMargin,
                      onDragChanged: (v) => setState(() => _dragFraction = v),
                      onSeek: _seekToFraction,
                    ),
                  ),
              ],
            ),
          );
        },
      );
    }

    return prism.ContextMenuArea(
      key: ValueKey(
        docked
            ? 'desktop-bottom-player-context-menu'
            : 'desktop-floating-capsule-context-menu',
      ),
      useRootNavigator: true,
      onMenuOpened: () => _setPopupOpen(true),
      onMenuClosed: () => _setPopupOpen(false),
      itemsBuilder: _buildMenuItems,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        // 0 in the shell, 1 over the immersive player: inside DesktopAppShell
        // this locks directly onto the shared spring progress; standalone
        // callers fall back to a local TweenAnimationBuilder.
        child: transition != null
            ? AnimatedBuilder(
                animation: transition,
                builder: (context, _) =>
                    buildCapsule(transition.progress.value),
              )
            : TweenAnimationBuilder<double>(
                tween: Tween(end: inFullPlayer ? 1 : 0),
                duration: AppMotion.medium,
                curve: AppMotion.emphasized,
                builder: (context, immersion, _) => buildCapsule(immersion),
              ),
      ),
    );
  }
}

@immutable
class _CapsulePalette {
  const _CapsulePalette({
    required this.fill,
    required this.border,
    required this.foreground,
    required this.muted,
  });

  /// A raised card on the page canvas, outlined by a hairline instead of a
  /// shadow so it stays crisp over the window backdrop.
  factory _CapsulePalette.shell(
    prism.ColorScheme scheme, {
    required bool docked,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    return _CapsulePalette(
      fill: DesktopFloatingPlayerCapsule.shellFill(scheme, docked: docked),
      border: dark
          ? Colors.white.withValues(alpha: 0.10)
          : defaultTargetPlatform == TargetPlatform.windows
          ? const Color(0xFFEEEEEE)
          : Colors.black.withValues(alpha: 0.12),
      foreground: scheme.onSurface,
      muted: scheme.onSurface.withValues(alpha: dark ? 0.56 : 0.5),
    );
  }

  factory _CapsulePalette.player({required bool revealed}) => _CapsulePalette(
    fill: Colors.white.withValues(alpha: revealed ? 0.10 : 0.04),
    border: Colors.white.withValues(alpha: revealed ? 0.26 : 0.16),
    foreground: Colors.white,
    muted: Colors.white.withValues(alpha: 0.62),
  );

  final Color fill;
  final Color border;
  final Color foreground;
  final Color muted;

  static _CapsulePalette lerp(_CapsulePalette a, _CapsulePalette b, double t) {
    if (t <= 0) return a;
    if (t >= 1) return b;
    return _CapsulePalette(
      fill: Color.lerp(a.fill, b.fill, t)!,
      border: Color.lerp(a.border, b.border, t)!,
      foreground: Color.lerp(a.foreground, b.foreground, t)!,
      muted: Color.lerp(a.muted, b.muted, t)!,
    );
  }
}

class _DesktopCapsuleSurface extends StatelessWidget {
  const _DesktopCapsuleSurface({
    super.key,
    required this.palette,
    required this.immersion,
  });

  final _CapsulePalette palette;
  final double immersion;

  @override
  Widget build(BuildContext context) {
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border),
      ),
    );
    if (immersion <= 0 ||
        !DesktopWindowVisibility.of(context) ||
        !prism.LiquidGlassScope.of(context)) {
      return card;
    }
    // Over the immersive player the lens takes over from the flat card as the
    // artwork wash rises behind it.
    final lens = prism.LiquidGlass(
      style: prism.LiquidGlassStyle.lerp(
        _clearGlassStyle,
        _transparentGlassStyle,
        immersion,
      ),
    );
    if (immersion >= 1) return lens;
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: 1 - immersion, child: card),
        lens,
      ],
    );
  }
}

// The immersive player already has a full-screen artwork wash behind the
// capsule. A low-tint lens lets that colour remain visible and keeps only the
// edge highlight that defines the control surface.
const _transparentGlassStyle = prism.LiquidGlassStyle(
  tint: Colors.transparent,
  contrast: 0,
  blur: 0,
  haze: 0.16,
  hazeBlur: 12,
  refraction: -2.5,
  bevel: 5.5,
  saturation: 1.05,
  brightness: 1,
  rim: 0.24,
  rimWidth: 1.1,
  rimTail: 0.12,
  rimFocus: 0.75,
  rimAdded: 0.3,
  endShade: 0.015,
  dispersion: 1.5,
  rimBlur: 1.2,
  hairline: 0.34,
  hairlineSide: 0.58,
);

// Starting point of the lens while the player fades in: no tint, no edge.
const _clearGlassStyle = prism.LiquidGlassStyle(
  tint: Colors.transparent,
  contrast: 0,
  blur: 0,
  refraction: 0,
  bevel: 0,
  saturation: 1,
  rim: 0,
  rimWidth: 1.1,
  hairline: 0,
  hairlineSide: 0,
);

class _CapsuleReveal extends StatelessWidget {
  const _CapsuleReveal({required this.revealed, required this.child});

  final bool revealed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: revealed ? 1 : 0,
      duration: AppMotion.short,
      curve: AppMotion.emphasized,
      child: IgnorePointer(ignoring: !revealed, child: child),
    );
  }
}

class _CapsuleSubtitle extends StatelessWidget {
  const _CapsuleSubtitle({
    required this.inFullPlayer,
    required this.artist,
    required this.dragFraction,
    required this.color,
  });

  final bool inFullPlayer;
  final String artist;
  final double? dragFraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (!inFullPlayer && artist.trim().isNotEmpty && dragFraction == null) {
      child = Text(
        artist,
        key: const ValueKey('artist'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, height: 1.2, color: color),
      );
    } else {
      child = _CapsuleTime(
        key: const ValueKey('time'),
        dragFraction: dragFraction,
        color: color,
      );
    }
    return AnimatedSwitcher(
      duration: AppMotion.short,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}

class _CapsuleTime extends ConsumerWidget {
  const _CapsuleTime({
    super.key,
    required this.dragFraction,
    required this.color,
  });

  final double? dragFraction;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final windowVisible = DesktopWindowVisibility.of(context);
    final Duration position;
    final Duration duration;
    if (windowVisible) {
      final times = ref.watch(
        playerControllerProvider.select(
          (s) =>
              (posSec: s.position.inSeconds, durMs: s.duration.inMilliseconds),
        ),
      );
      position = Duration(seconds: times.posSec);
      duration = Duration(milliseconds: times.durMs);
    } else {
      final current = ref.read(playerControllerProvider);
      position = current.position;
      duration = current.duration;
    }
    final shown = dragFraction != null && duration > Duration.zero
        ? Duration(
            milliseconds: (duration.inMilliseconds * dragFraction!).round(),
          )
        : position;
    return Text(
      '${formatDesktopPlayerTime(shown)} / ${formatDesktopPlayerTime(duration)}',
      maxLines: 1,
      style: TextStyle(
        fontSize: 12,
        height: 1.2,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
