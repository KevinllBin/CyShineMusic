import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../theme/app_motion.dart';
import '../../player/player_controller.dart';
import '../../player/widgets/desktop_player_controls.dart';
import '../../player/widgets/player_quality_sheet.dart';
import '../../player/widgets/spinning_cover_art.dart';
import 'desktop_playback_queue_popup.dart';

const double _kCapsuleHeight = 64;
const double _kCapsuleBorder = 1;
const double _kDiscInset = 8;
const double _kCapsuleCoverSize = _kCapsuleHeight - _kDiscInset * 2; // 48

/// Single unified floating pill player capsule shared across BOTH the main
/// desktop shell and the immersive full-screen desktop player.
///
/// - Full stadium pill (`R = 32`) with a direct left album cover (`D = 48`),
///   smoothly collapsing when entering the full player where the large vinyl
///   disc is already on stage.
/// - Minimalist at rest; smoothly reveals unified playback, queue, more menu,
///   quality badge, and click-to-open PrismUI volume popover controls on hover.
/// - Top-edge progress scrubber with a glowing pointer dot and floating time
///   tooltip (`00:25`) on hover or drag.
/// - Right-clicking anywhere opens a PrismUI [prism.ContextMenuArea].
class DesktopFloatingPlayerCapsule extends ConsumerStatefulWidget {
  const DesktopFloatingPlayerCapsule({
    super.key,
    required this.onOpenPlayer,
    required this.onDismissPlayer,
    this.onToggleQueue,
    this.inFullPlayer = false,
  });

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
  final _moreKey = GlobalKey();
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

  void _openQueuePopup() {
    final legacyCallback = widget.onToggleQueue;
    if (legacyCallback != null) {
      legacyCallback();
      return;
    }
    final active = _queueRoute;
    if (active?.isCurrent == true) {
      active!.navigator?.pop();
      return;
    }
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
    final globalPoint = box.localToGlobal(Offset(box.size.width, 0));
    final point = navigatorBox.globalToLocal(globalPoint);
    final route = prism.AnchoredPopupRoute<void>(
      barrierLabel: '关闭播放队列',
      placement: prism.PopupPlacement.overAnchorEnd,
      elevated: prism.ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => point & Size.zero,
      builder: (_) => const DesktopPlaybackQueuePopup(),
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
  /// The desktop shell uses this for Ctrl+L so keyboard and pointer actions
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
    final showTranslation = ref.read(desktopPlayerShowTranslationProvider);
    return buildDesktopPlayerMenuItems(
      context: menuContext,
      ref: ref,
      inFullPlayer: widget.inFullPlayer,
      onToggleQueue: _openQueuePopup,
      onOpenPlayer: widget.onOpenPlayer,
      onDismissPlayer: widget.onDismissPlayer,
      showTranslation: widget.inFullPlayer ? showTranslation : null,
      onToggleTranslation: widget.inFullPlayer
          ? () {
              final notifier = ref.read(
                desktopPlayerShowTranslationProvider.notifier,
              );
              notifier.state = !notifier.state;
            }
          : null,
    );
  }

  void _openMoreMenu() {
    final box = _moreKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final globalPos = box.localToGlobal(Offset(box.size.width / 2, 0));
    _setPopupOpen(true);
    unawaited(
      prism
          .showContextMenu(
            context: context,
            globalPosition: globalPos,
            useRootNavigator: true,
            items: _buildMenuItems(context),
          )
          .whenComplete(() => _setPopupOpen(false)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(
      playerControllerProvider.select(
        (s) => (
          track: s.track,
          loading: s.loading,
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
    final darkChrome =
        widget.inFullPlayer || scheme.brightness == Brightness.dark;
    final revealed = _controlsRevealed;
    final controller = ref.read(playerControllerProvider.notifier);
    final track = vm.track;
    final canControl = track != null && !vm.loading;
    final qualityBadge = desktopQualityBadgeText(track);
    final canSwitchQuality =
        track != null &&
        !track.isLocal &&
        !vm.loading &&
        availablePlaybackQualityOptions(track).length > 1;

    final Color fillColor;
    final Color borderColor;
    final Color fgColor;
    final Color mutedColor;
    final List<BoxShadow> shadows;
    if (widget.inFullPlayer) {
      fillColor = Colors.white.withValues(alpha: revealed ? 0.10 : 0.04);
      borderColor = Colors.white.withValues(alpha: revealed ? 0.26 : 0.16);
      fgColor = Colors.white;
      mutedColor = Colors.white.withValues(alpha: 0.62);
      shadows = const [];
    } else if (darkChrome) {
      fillColor = const Color(0xFF1F1F24).withValues(alpha: 0.86);
      borderColor = Colors.white.withValues(alpha: revealed ? 0.15 : 0.09);
      fgColor = Colors.white;
      mutedColor = Colors.white.withValues(alpha: 0.62);
      shadows = [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.44),
          blurRadius: 30,
          offset: const Offset(0, 12),
        ),
      ];
    } else {
      fillColor = Colors.white.withValues(alpha: 0.90);
      borderColor = Colors.black.withValues(alpha: revealed ? 0.11 : 0.07);
      fgColor = scheme.onSurface;
      mutedColor = scheme.onSurfaceVariant;
      shadows = [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.10),
          blurRadius: 28,
          offset: const Offset(0, 10),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ];
    }

    return prism.ContextMenuArea(
      key: const ValueKey('desktop-floating-capsule-context-menu'),
      useRootNavigator: true,
      onMenuOpened: () => _setPopupOpen(true),
      onMenuClosed: () => _setPopupOpen(false),
      itemsBuilder: _buildMenuItems,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final targetWidth = constraints.maxWidth.isFinite
                ? math.min(700.0, constraints.maxWidth)
                : 700.0;
            return SizedBox(
              width: targetWidth,
              height: _kCapsuleHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // A single glass surface keeps the capsule and cover visually
                  // quiet at rest. The fallback remains available when the
                  // app-wide glass setting is disabled.
                  Positioned.fill(
                    child: _DesktopCapsuleSurface(
                      key: const ValueKey('desktop-floating-player-capsule'),
                      transparent: widget.inFullPlayer,
                      fillColor: fillColor,
                      borderColor: borderColor,
                      shadows: shadows,
                      child: Row(
                        children: [
                          // Left: album cover + title/subtitle
                          Expanded(
                            flex: 34,
                            child: InkWell(
                              onTap: widget.inFullPlayer
                                  ? null
                                  : widget.onOpenPlayer,
                              borderRadius: BorderRadius.circular(999),
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: widget.inFullPlayer
                                      ? 24
                                      : _kDiscInset - _kCapsuleBorder,
                                  right: 8,
                                ),
                                child: Row(
                                  children: [
                                    AnimatedSize(
                                      duration: AppMotion.medium,
                                      curve: AppMotion.emphasized,
                                      child: widget.inFullPlayer
                                          ? const SizedBox.shrink()
                                          : Padding(
                                              padding: const EdgeInsets.only(
                                                right: 12,
                                              ),
                                              child: _CapsuleCover(
                                                track: track,
                                              ),
                                            ),
                                    ),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            track?.title ?? '正在加载...',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              height: 1.2,
                                              color: fgColor,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          _CapsuleSubtitle(
                                            inFullPlayer: widget.inFullPlayer,
                                            artist: track?.artist ?? '',
                                            dragFraction: _dragFraction,
                                            color: mutedColor,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Center & Right: Unified hover-reveal controls
                          Expanded(
                            flex: 66,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: AnimatedOpacity(
                                opacity: revealed ? 1 : 0,
                                duration: AppMotion.short,
                                curve: AppMotion.emphasized,
                                child: IgnorePointer(
                                  ignoring: !revealed,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            _UnifiedIconButton(
                                              tooltip: vm.playbackMode.label,
                                              icon: desktopPlaybackModeIcon(
                                                vm.playbackMode,
                                              ),
                                              color: fgColor,
                                              size: 17,
                                              onPressed: track == null
                                                  ? null
                                                  : controller
                                                        .cyclePlaybackMode,
                                            ),
                                            const SizedBox(width: 4),
                                            _UnifiedIconButton(
                                              tooltip: '上一首 (Ctrl+←)',
                                              icon: Icons.skip_previous_rounded,
                                              color: fgColor,
                                              size: 20,
                                              onPressed: canControl
                                                  ? () => unawaited(
                                                      controller.playPrevious(),
                                                    )
                                                  : null,
                                            ),
                                            const SizedBox(width: 4),
                                            _UnifiedPlayButton(
                                              playing: vm.playing,
                                              loading:
                                                  vm.loading || vm.buffering,
                                              ended: vm.ended,
                                              color: fgColor,
                                              onPressed: canControl
                                                  ? () => unawaited(
                                                      vm.ended
                                                          ? controller.replay()
                                                          : controller.toggle(),
                                                    )
                                                  : null,
                                            ),
                                            const SizedBox(width: 4),
                                            _UnifiedIconButton(
                                              tooltip: '下一首 (Ctrl+→)',
                                              icon: Icons.skip_next_rounded,
                                              color: fgColor,
                                              size: 20,
                                              onPressed: canControl
                                                  ? () => unawaited(
                                                      controller.playNext(),
                                                    )
                                                  : null,
                                            ),
                                            const SizedBox(width: 4),
                                            KeyedSubtree(
                                              key: _queueKey,
                                              child: _UnifiedIconButton(
                                                key: const ValueKey(
                                                  'desktop-capsule-queue',
                                                ),
                                                tooltip: '播放队列 (Ctrl+L)',
                                                icon: Icons.queue_music_rounded,
                                                color: fgColor,
                                                size: 18,
                                                onPressed: _openQueuePopup,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _UnifiedIconButton(
                                            key: _moreKey,
                                            tooltip: '更多操作（或右键胶囊）',
                                            icon: Icons.more_horiz_rounded,
                                            color: fgColor,
                                            size: 19,
                                            onPressed: _openMoreMenu,
                                          ),
                                          if (qualityBadge.isNotEmpty) ...[
                                            const SizedBox(width: 4),
                                            _UnifiedQualityButton(
                                              label: qualityBadge,
                                              color: fgColor,
                                              enabled: canSwitchQuality,
                                              onPressed: canSwitchQuality
                                                  ? () => unawaited(
                                                      showPlaybackQualitySheet(
                                                        context,
                                                        ref,
                                                        track: track,
                                                      ),
                                                    )
                                                  : null,
                                            ),
                                          ],
                                          const SizedBox(width: 4),
                                          DesktopVolumeButton(
                                            key: const ValueKey(
                                              'desktop-capsule-volume',
                                            ),
                                            foregroundColor: fgColor,
                                            showPercentageBelow: true,
                                            onOpenChanged: _setPopupOpen,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Progress follows the capsule's upper outline from the
                  // left arc centre to the right arc centre.
                  Positioned.fill(
                    child: _CapsuleArcScrubber(
                      darkChrome: darkChrome,
                      capsuleHovered: revealed,
                      dragFraction: _dragFraction,
                      onDragChanged: (v) => setState(() => _dragFraction = v),
                      onSeek: _seekToFraction,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DesktopCapsuleSurface extends StatelessWidget {
  const _DesktopCapsuleSurface({
    super.key,
    required this.transparent,
    required this.fillColor,
    required this.borderColor,
    required this.shadows,
    required this.child,
  });

  final Color fillColor;
  final Color borderColor;
  final bool transparent;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final glassEnabled = prism.LiquidGlassScope.of(context);
    if (glassEnabled) {
      return prism.LiquidGlass(
        style: transparent
            ? _transparentGlassStyle
            : prism.LiquidGlassStyle.pill(prism.Theme.of(context).colorScheme),
        shadows: shadows,
        child: child,
      );
    }
    return AnimatedContainer(
      duration: AppMotion.medium,
      curve: AppMotion.emphasized,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor),
        boxShadow: shadows,
      ),
      child: child,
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

/// The cover sits directly in the capsule so it reads as artwork without a
/// second dark shell around it.
class _CapsuleCover extends StatelessWidget {
  const _CapsuleCover({required this.track});

  final PlayerTrack? track;

  @override
  Widget build(BuildContext context) {
    final current = track;
    return Container(
      key: const ValueKey('desktop-capsule-concentric-disc'),
      width: _kCapsuleCoverSize,
      height: _kCapsuleCoverSize,
      alignment: Alignment.center,
      child: current == null
          ? Container(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.music_note_rounded,
                size: 18,
                color: Colors.white70,
              ),
            )
          : SpinningCoverArt(
              track: current,
              size: _kCapsuleCoverSize,
              placeholder: Container(
                color: Colors.white.withValues(alpha: 0.10),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.music_note_rounded,
                  size: 18,
                  color: Colors.white70,
                ),
              ),
            ),
    );
  }
}

class _CapsuleSubtitle extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    if (!inFullPlayer && artist.trim().isNotEmpty && dragFraction == null) {
      return Text(
        artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, height: 1.15, color: color),
      );
    }
    final position = ref.watch(
      playerControllerProvider.select((s) => s.position),
    );
    final duration = ref.watch(
      playerControllerProvider.select((s) => s.duration),
    );
    final shown = dragFraction != null && duration > Duration.zero
        ? Duration(
            milliseconds: (duration.inMilliseconds * dragFraction!).round(),
          )
        : position;
    return Text(
      '${formatDesktopPlayerTime(shown)} / ${formatDesktopPlayerTime(duration)}',
      maxLines: 1,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.15,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _CapsuleArcScrubber extends ConsumerStatefulWidget {
  const _CapsuleArcScrubber({
    required this.darkChrome,
    required this.capsuleHovered,
    required this.dragFraction,
    required this.onDragChanged,
    required this.onSeek,
  });

  final bool darkChrome;
  final bool capsuleHovered;
  final double? dragFraction;
  final ValueChanged<double?> onDragChanged;
  final void Function(double fraction, Duration duration) onSeek;

  @override
  ConsumerState<_CapsuleArcScrubber> createState() =>
      _CapsuleArcScrubberState();
}

class _CapsuleArcScrubberState extends ConsumerState<_CapsuleArcScrubber> {
  double? _hoverFraction;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(
      playerControllerProvider.select((s) => s.position),
    );
    final duration = ref.watch(
      playerControllerProvider.select((s) => s.duration),
    );
    final scheme = Theme.of(context).colorScheme;
    final liveFraction = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    final progressFraction = widget.dragFraction ?? liveFraction;
    final pointerFraction = widget.dragFraction ?? _hoverFraction;
    final showPointer = pointerFraction != null && duration > Duration.zero;
    final fillColor = widget.darkChrome
        ? Colors.white.withValues(alpha: showPointer ? 0.86 : 0.45)
        : scheme.primary.withValues(alpha: showPointer ? 0.92 : 0.65);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        double fractionForDx(double dx) =>
            width > 0 ? (dx / width).clamp(0.0, 1.0) : 0.0;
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
            IgnorePointer(
              child: CustomPaint(
                size: Size(width, height),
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
            Positioned(
              left: 0,
              right: 0,
              top: -8,
              height: 22,
              child: MouseRegion(
                cursor: duration > Duration.zero
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                onHover: (e) => setState(
                  () => _hoverFraction = fractionForDx(e.localPosition.dx),
                ),
                onExit: (_) => setState(() => _hoverFraction = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapDown: (d) => widget.onSeek(
                    fractionForDx(d.localPosition.dx),
                    duration,
                  ),
                  onHorizontalDragStart: (d) =>
                      widget.onDragChanged(fractionForDx(d.localPosition.dx)),
                  onHorizontalDragUpdate: (d) =>
                      widget.onDragChanged(fractionForDx(d.localPosition.dx)),
                  onHorizontalDragEnd: (_) {
                    final target = widget.dragFraction;
                    widget.onDragChanged(null);
                    if (target != null) widget.onSeek(target, duration);
                  },
                  onHorizontalDragCancel: () => widget.onDragChanged(null),
                ),
              ),
            ),
            if (showPointer) ...[
              Positioned(
                left: pointerPoint.dx - 3.5,
                top: pointerPoint.dy - 3.5,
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
                left: (pointerPoint.dx - 24).clamp(
                  0.0,
                  math.max(0.0, width - 48),
                ),
                top: pointerPoint.dy - 30,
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

Path _capsuleArcPath(Size size) {
  const inset = 0.75;
  final radius = (size.height / 2) - inset;
  final rightCenterX = math.max(radius + inset, size.width - radius - inset);
  return Path()
    ..addArc(
      Rect.fromCircle(
        center: Offset(radius + inset, size.height / 2),
        radius: radius,
      ),
      math.pi,
      math.pi / 2,
    )
    ..lineTo(rightCenterX, inset)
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

Offset _capsuleArcPoint(double fraction, double width, double height) {
  final path = _capsuleArcPath(Size(width, height));
  final metric = path.computeMetrics().first;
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
    final path = _capsuleArcPath(size);
    final metric = path.computeMetrics().first;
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

class _UnifiedIconButton extends StatelessWidget {
  const _UnifiedIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.size = 18,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 34,
            child: Icon(
              icon,
              size: size,
              color: onPressed == null
                  ? color.withValues(alpha: 0.28)
                  : color.withValues(alpha: 0.88),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnifiedPlayButton extends StatelessWidget {
  const _UnifiedPlayButton({
    required this.playing,
    required this.loading,
    required this.ended,
    required this.color,
    required this.onPressed,
  });

  final bool playing;
  final bool loading;
  final bool ended;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: playing ? '暂停 (Space)' : '播放 (Space)',
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 38,
            child: Center(
              child: loading
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  : Icon(
                      ended
                          ? Icons.replay_rounded
                          : playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 26,
                      color: onPressed == null
                          ? color.withValues(alpha: 0.28)
                          : color,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnifiedQualityButton extends StatelessWidget {
  const _UnifiedQualityButton({
    required this.label,
    required this.color,
    required this.enabled,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final bool enabled;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = color.withValues(alpha: enabled ? 0.88 : 0.56);
    return Tooltip(
      message: enabled ? '音质：$label · 点击切换' : '当前音质：$label',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.graphic_eq_rounded, size: 15, color: fg),
                const SizedBox(height: 1),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.05,
                    fontWeight: FontWeight.w500,
                    color: fg.withValues(alpha: 0.82),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
