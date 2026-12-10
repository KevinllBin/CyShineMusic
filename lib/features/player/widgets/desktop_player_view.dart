import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/settings_store.dart';
import '../../shell/widgets/desktop_floating_player_capsule.dart';
import '../player_controller.dart';
import 'desktop_player_controls.dart';
import 'lyrics_panel.dart';
import 'playback_queue_sheet.dart';
import 'spinning_cover_art.dart';

/// Immersive desktop player stage:
/// - Left: large spinning vinyl disc (or rounded square cover) with a soft
///   curved reflection directly beneath it (shadow-free so the reflection
///   never shows a rectangular shadow box).
/// - Right: clean full-height synced karaoke lyrics shifted gently rightward
///   with no scrollbar.
/// - Bottom: uses the single unified [DesktopFloatingPlayerCapsule] (mounted
///   once in [DesktopAppShell] when inside the shell, or inline when standalone).
class DesktopPlayerView extends ConsumerWidget {
  const DesktopPlayerView({
    super.key,
    required this.onDismissRequested,
    this.onToggleQueue,
    this.showBottomCapsule = true,
  });

  final void Function([String? target]) onDismissRequested;
  final VoidCallback? onToggleQueue;
  final bool showBottomCapsule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerControllerProvider.select((s) => s.track));
    final loading = ref.watch(
      playerControllerProvider.select((s) => s.loading),
    );
    final square = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final showTranslation = ref.watch(desktopPlayerShowTranslationProvider);

    void toggleQueue() {
      if (onToggleQueue != null) {
        onToggleQueue!();
      } else {
        unawaited(showPlaybackQueueSheet(context));
      }
    }

    return Stack(
      key: const ValueKey('desktop-player-view'),
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 48, 48, 108),
          child: Row(
            children: [
              Expanded(
                flex: 42,
                child: Center(
                  child: prism.ContextMenuArea(
                    useRootNavigator: true,
                    itemsBuilder: (menuContext) => buildDesktopPlayerMenuItems(
                      context: menuContext,
                      ref: ref,
                      inFullPlayer: true,
                      onToggleQueue: toggleQueue,
                      onDismissPlayer: () => onDismissRequested(),
                      showTranslation: showTranslation,
                      onToggleTranslation: () {
                        final notifier = ref.read(
                          desktopPlayerShowTranslationProvider.notifier,
                        );
                        notifier.state = !notifier.state;
                      },
                    ),
                    child: _DesktopVinylStage(
                      track: track,
                      loading: loading,
                      square: square,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 84),
              Expanded(
                flex: 58,
                child: Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: KeyedSubtree(
                    key: const ValueKey('desktop-player-lyrics'),
                    child: LyricsPanel(
                      horizontalPadding: 12,
                      showTranslationOverride: showTranslation,
                      showTranslationToggle: false,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showBottomCapsule)
          Positioned(
            left: 24,
            right: 24,
            bottom: 20,
            child: Center(
              child: DesktopFloatingPlayerCapsule(
                inFullPlayer: true,
                onOpenPlayer: () {},
                onDismissPlayer: () => onDismissRequested(),
                onToggleQueue: onToggleQueue,
              ),
            ),
          ),
      ],
    );
  }
}

class _DesktopVinylStage extends StatelessWidget {
  const _DesktopVinylStage({
    required this.track,
    required this.loading,
    required this.square,
  });

  final PlayerTrack? track;
  final bool loading;
  final bool square;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final discSize = math
            .min(constraints.maxWidth * 0.86, constraints.maxHeight * 0.64)
            .clamp(220.0, 360.0);
        final disc = _buildDisc(discSize, includeShadow: true);
        // Use a shadow-free copy for the reflection so no outer BoxShadow gets
        // clipped into a dark rectangle beneath the circular vinyl disc.
        final reflectionDisc = _buildDisc(discSize, includeShadow: false);
        final reflectionHeight = (discSize * 0.36).floorToDouble();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            disc,
            SizedBox(
              width: (discSize + 24).ceilToDouble(),
              height: reflectionHeight,
              child: IgnorePointer(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.10, 0.52, 0.85, 1.0],
                    colors: [
                      Color(0x00FFFFFF),
                      Color(0x42FFFFFF),
                      Color(0x16FFFFFF),
                      Color(0x00FFFFFF),
                      Color(0x00FFFFFF),
                    ],
                  ).createShader(bounds),
                  // Inset the inner clip from the bottom edge of the ShaderMask
                  // layer so fractional-DPI rounding can never leave an
                  // unmasked 1px row of the reflection below `bounds.bottom`.
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minWidth: discSize,
                        maxWidth: discSize,
                        minHeight: discSize,
                        maxHeight: discSize,
                        child: Transform.translate(
                          offset: const Offset(0, 6),
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: 3.0,
                              sigmaY: 3.0,
                              tileMode: TileMode.decal,
                            ),
                            child: Transform.flip(
                              flipY: true,
                              child: reflectionDisc,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDisc(double discSize, {required bool includeShadow}) {
    final current = track;
    if (square) {
      return SizedBox.square(
        dimension: discSize,
        child: current == null
            ? _EmptyDisc(size: discSize, square: true, loading: loading)
            : SpinningCoverArt(
                track: current,
                size: discSize,
                placeholder: _EmptyDisc(
                  size: discSize,
                  square: true,
                  loading: loading,
                ),
                boxShadow: includeShadow
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.42),
                          blurRadius: 36,
                          offset: const Offset(0, 18),
                        ),
                      ]
                    : const [],
              ),
      );
    }

    final innerCoverSize = discSize * 0.65;
    return Container(
      width: discSize,
      height: discSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
          colors: [
            Color(0xFF1A1A1D),
            Color(0xFF0E0E10),
            Color(0xFF1C1C20),
            Color(0xFF0B0B0D),
          ],
          stops: [0.58, 0.72, 0.86, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 1.2,
        ),
        boxShadow: includeShadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 38,
                  offset: const Offset(0, 16),
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: ClipOval(
        child: SizedBox.square(
          dimension: innerCoverSize,
          child: current == null
              ? _EmptyDisc(
                  size: innerCoverSize,
                  square: false,
                  loading: loading,
                )
              : SpinningCoverArt(
                  track: current,
                  size: innerCoverSize,
                  placeholder: _EmptyDisc(
                    size: innerCoverSize,
                    square: false,
                    loading: loading,
                  ),
                ),
        ),
      ),
    );
  }
}

class _EmptyDisc extends StatelessWidget {
  const _EmptyDisc({
    required this.size,
    required this.square,
    required this.loading,
  });

  final double size;
  final bool square;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square
            ? BorderRadius.circular(size * kSquareCoverRadiusFactor)
            : null,
      ),
      alignment: Alignment.center,
      child: loading
          ? const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white70,
              ),
            )
          : const Icon(Icons.album_rounded, size: 56, color: Colors.white38),
    );
  }
}
