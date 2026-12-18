import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ui/car_display_layout.dart';
import '../../core/storage/settings_store.dart';
import '../../theme/app_motion.dart';
import '../shell/player_transition.dart';
import 'player_controller.dart';
import 'widgets/album_cluster.dart';
import 'widgets/desktop_player_view.dart';
import 'widgets/immersive_background.dart';
import 'widgets/immersive_album_art.dart';
import 'widgets/lyrics_panel.dart';
import 'widgets/player_layout.dart';
import 'widgets/top_chrome_row.dart';
import 'widgets/transport_bar.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({
    super.key,
    required this.returnLocation,
    required this.progress,
    required this.active,
    required this.onDismissRequested,
    this.lyricsProgress,
    this.desktop = false,
    this.onToggleQueue,
    this.showBottomCapsule = true,
  });

  final String returnLocation;

  /// Shell-owned reveal progress: 0 is the capsule, 1 is the full player.
  /// Background and controls follow separate phases of this same progress.
  final Animation<double> progress;

  /// Optional dedicated second-stage reveal progress for desktop lyrics so
  /// they can glide upward after the canvas & vinyl settle and dissolve
  /// immediately on close.
  final Animation<double>? lyricsProgress;

  /// True only while `/player` is the active route. The page stays mounted
  /// below that (during a pull, or parked at progress 0), so anything with
  /// side effects outside the page — error toasts, hit testing — must be
  /// gated on this.
  final bool active;

  /// Asks the shell to slide the page away and navigate to [target], or to
  /// the remembered return location when omitted.
  final void Function([String? target]) onDismissRequested;

  /// Uses the minimalist desktop vinyl + lyrics + bottom-capsule player layout.
  final bool desktop;

  /// Optional desktop queue drawer toggle forwarded from [DesktopAppShell].
  final VoidCallback? onToggleQueue;

  /// Whether [DesktopPlayerView] renders its own bottom capsule. False when
  /// [DesktopAppShell] hosts one unified capsule across both shell and player.
  final bool showBottomCapsule;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  @override
  Widget build(BuildContext context) {
    // Watch only what decides the page skeleton. `position` ticks every few
    // frames while playing; keeping it out of this watch stops the cover,
    // title and background from rebuilding on every tick.
    final showEmpty = ref.watch(
      playerControllerProvider.select((s) => s.track == null && !s.loading),
    );
    final immersive =
        !showEmpty &&
        MediaQuery.orientationOf(context) == Orientation.portrait &&
        !CarDisplayLayout.wideOf(context) &&
        ref.watch(
          settingsProvider.select(
            (s) => s.immersivePlayerEnabled && !s.carPadModeEnabled,
          ),
        );

    ref.listen<PlayerState>(playerControllerProvider, (prev, next) {
      // The page outlives the route, so without this guard a playback error
      // would raise a snack bar over whatever page the user is actually on.
      if (!widget.active) return;
      final error = next.error;
      if (error != null && error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error), duration: const Duration(seconds: 3)),
        );
      }
    });

    if (widget.desktop) {
      final baseTheme = Theme.of(context);
      final darkScheme = ColorScheme.dark(
        primary: baseTheme.colorScheme.primary,
        secondary: baseTheme.colorScheme.secondary,
        surface: const Color(0xFF101012),
        surfaceContainerLow: const Color(0xFF121215),
        onSurface: Colors.white,
        onSurfaceVariant: const Color(0xB8FFFFFF),
      );
      return IgnorePointer(
        ignoring: !widget.active,
        child: Theme(
          data: baseTheme.copyWith(
            brightness: Brightness.dark,
            colorScheme: darkScheme,
            scaffoldBackgroundColor: Colors.transparent,
          ),
          child: Scaffold(
            key: PlayerTransitionScope.maybeOf(context)?.pageKey,
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: false,
            body: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  key: const ValueKey('player-backdrop'),
                  child: FadeTransition(
                    opacity: widget.progress.drive(const PlayerPhase(0, 0.14)),
                    child: RepaintBoundary(
                      child: ImmersiveBackground(
                        revealProgress: widget.progress,
                      ),
                    ),
                  ),
                ),
                if (showEmpty)
                  FadeTransition(
                    opacity: widget.progress.drive(
                      const PlayerPhase(0.25, 0.85),
                    ),
                    child: const _EmptyPlayer(),
                  )
                else
                  DesktopPlayerView(
                    onDismissRequested: widget.onDismissRequested,
                    onToggleQueue: widget.onToggleQueue,
                    showBottomCapsule: widget.showBottomCapsule,
                    progress: widget.progress,
                    lyricsProgress: widget.lyricsProgress,
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // Back handling and pop scoping live in AppShell: this subtree is a
    // sibling of the route content rather than the route itself, so a
    // PopScope here would register against the shell's own ModalRoute.
    final chrome = SafeArea(
      key: const ValueKey('player-chrome'),
      child: Column(
        children: [
          TopChromeRow(onOpenSongs: () => widget.onDismissRequested('/songs')),
          Expanded(
            child: showEmpty
                ? const _EmptyPlayer()
                : _NowPlayingBody(immersive: immersive),
          ),
        ],
      ),
    );
    final page = IgnorePointer(
      ignoring: !widget.active,
      child: Scaffold(
        key: PlayerTransitionScope.maybeOf(context)?.pageKey,
        backgroundColor: Colors.transparent,
        // The layer is pinned to the full screen height; letting the
        // keyboard resize it would re-run the backdrop's blur pipeline.
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              key: const ValueKey('player-backdrop'),
              child: FadeTransition(
                opacity: widget.progress.drive(const PlayerPhase(0, 0.12)),
                child: RepaintBoundary(
                  child: immersive
                      ? const ImmersiveAlbumBackdrop()
                      : ImmersiveBackground(revealProgress: widget.progress),
                ),
              ),
            ),
            FadeTransition(
              opacity: widget.progress.drive(const PlayerPhase(0.33, 0.86)),
              child: immersive
                  ? Theme(
                      data: Theme.of(
                        context,
                      ).copyWith(colorScheme: const ColorScheme.dark()),
                      child: chrome,
                    )
                  : chrome,
            ),
          ],
        ),
      ),
    );
    if (!immersive || !widget.active) return page;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
      child: page,
    );
  }
}

class _NowPlayingBody extends ConsumerStatefulWidget {
  const _NowPlayingBody({required this.immersive});

  final bool immersive;

  @override
  ConsumerState<_NowPlayingBody> createState() => _NowPlayingBodyState();
}

class _NowPlayingBodyState extends ConsumerState<_NowPlayingBody> {
  late final PageController _pageController;
  int? _compactPagerPointer;
  Offset _compactPagerPointerDelta = Offset.zero;
  bool _compactPagerHorizontalDrag = false;
  bool _compactPagerScrolling = false;

  bool get _compactPagerMoving =>
      _compactPagerHorizontalDrag || _compactPagerScrolling;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _openLyricsPage() {
    if (!_pageController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(1);
      return;
    }
    _pageController.animateToPage(
      1,
      duration: AppMotion.long,
      curve: AppMotion.emphasized,
    );
  }

  bool _handleCompactPagerScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      // Shared artwork lives above the pager, so return it before scrolling
      // to let the page's movement and clipping apply immediately.
      PlayerTransitionScope.maybeOf(context)?.cancelCoverFlight();
      if (notification.dragDetails == null) {
        _setCompactPagerScrolling(true);
      }
    } else if (notification is ScrollEndNotification) {
      _setCompactPagerScrolling(false);
    }
    return false;
  }

  void _handleCompactPagerPointerDown(PointerDownEvent event) {
    if (_compactPagerPointer != null) return;
    _compactPagerPointer = event.pointer;
    _compactPagerPointerDelta = Offset.zero;
  }

  void _handleCompactPagerPointerMove(PointerMoveEvent event) {
    if (_compactPagerPointer != event.pointer || _compactPagerHorizontalDrag) {
      return;
    }
    _compactPagerPointerDelta += event.delta;
    if (_compactPagerPointerDelta.dx.abs() >= 4 &&
        _compactPagerPointerDelta.dx.abs() >
            _compactPagerPointerDelta.dy.abs()) {
      _setCompactPagerHorizontalDrag(true);
    }
  }

  void _handleCompactPagerPointerEnd(PointerEvent event) {
    if (_compactPagerPointer != event.pointer) return;
    _compactPagerPointer = null;
    _compactPagerPointerDelta = Offset.zero;
    if (_compactPagerHorizontalDrag && _pageController.hasClients) {
      final page = _pageController.page;
      _compactPagerScrolling =
          page != null && (page - page.roundToDouble()).abs() > 0.001;
    }
    _setCompactPagerHorizontalDrag(false);
  }

  void _setCompactPagerHorizontalDrag(bool value) {
    if (_compactPagerHorizontalDrag == value) return;
    if (value) PlayerTransitionScope.maybeOf(context)?.cancelCoverFlight();
    final wasMoving = _compactPagerMoving;
    _compactPagerHorizontalDrag = value;
    if (wasMoving != _compactPagerMoving) setState(() {});
  }

  void _setCompactPagerScrolling(bool value) {
    if (_compactPagerScrolling == value) return;
    final wasMoving = _compactPagerMoving;
    _compactPagerScrolling = value;
    if (wasMoving != _compactPagerMoving) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final carPadModeEnabled =
        ref.watch(
          settingsProvider.select((settings) => settings.carPadModeEnabled),
        ) ||
        CarDisplayLayout.wideOf(context);
    if (carPadModeEnabled) {
      return Padding(
        key: const ValueKey('player-wide-layout'),
        padding: const EdgeInsets.fromLTRB(
          playerWideOuterInset,
          8,
          playerWideOuterInset,
          18,
        ),
        child: Row(
          children: [
            Expanded(
              flex: 10,
              child: Column(
                children: [
                  const Expanded(
                    child: KeyedSubtree(
                      key: ValueKey('player-wide-album'),
                      child: AlbumPage(wide: true),
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: playerWideTransportMaxWidth,
                    ),
                    child: const TransportBar(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: playerWideColumnGap),
            const Expanded(
              flex: 11,
              child: KeyedSubtree(
                key: ValueKey('player-wide-lyrics'),
                child: LyricsPanel(),
              ),
            ),
          ],
        ),
      );
    }

    // Keep the lyrics' horizontal inset inside each row so their blur halos
    // have room before reaching the pager clips. Text starts at the same
    // position as the progress track, including the slider's own inset.
    // The immersive artwork reaches both edges. Keep all text and controls
    // aligned to the same insets in either mode.
    final outerInset = widget.immersive ? 0.0 : playerCompactOuterInset;
    final contentInset =
        playerCompactOuterInset + playerContentInset - outerInset;
    return Padding(
      padding: EdgeInsets.fromLTRB(outerInset, 4, outerInset, 14),
      child: Column(
        children: [
          Expanded(
            child: NotificationListener<OverscrollIndicatorNotification>(
              key: const ValueKey('player-compact-pager-edge-guard'),
              onNotification: (notification) {
                if (notification.depth == 0) {
                  notification.disallowIndicator();
                }
                return false;
              },
              child: Listener(
                key: const ValueKey('player-compact-pager-pointer-guard'),
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handleCompactPagerPointerDown,
                onPointerMove: _handleCompactPagerPointerMove,
                onPointerUp: _handleCompactPagerPointerEnd,
                onPointerCancel: _handleCompactPagerPointerEnd,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleCompactPagerScroll,
                  child: PageView(
                    key: const ValueKey('player-compact-pager'),
                    controller: _pageController,
                    clipBehavior: Clip.hardEdge,
                    children: [
                      ClipRect(
                        key: const ValueKey('player-compact-album-clip'),
                        clipBehavior: Clip.hardEdge,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: widget.immersive
                                ? 0
                                : playerContentInset,
                          ),
                          child: AlbumPage(
                            onOpenLyrics: _openLyricsPage,
                            immersive: widget.immersive,
                          ),
                        ),
                      ),
                      ClipRect(
                        key: const ValueKey('player-compact-lyrics-clip'),
                        clipBehavior: Clip.hardEdge,
                        child: LyricsPanel(
                          edgeFadeEnabled: !_compactPagerMoving,
                          horizontalPadding:
                              contentInset + playerProgressTrackInset,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: contentInset),
            child: const TransportBar(),
          ),
        ],
      ),
    );
  }
}

class _EmptyPlayer extends StatelessWidget {
  const _EmptyPlayer();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_note_rounded,
              size: 56,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(
              '没有正在播放的歌曲哦',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
