import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/playlist_summary.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../../theme/app_motion.dart';
import '../../shell/shell_bottom_area.dart';
import '../discovery_controller.dart';
import 'discovery_helpers.dart';
import 'discovery_playlist_cover.dart';
import 'discovery_prism_surface.dart';
import 'discovery_quick_play.dart';
import 'playlist_preview_dialog.dart';

class DesktopPlaylistCard extends ConsumerStatefulWidget {
  const DesktopPlaylistCard({
    super.key,
    required this.summary,
    this.reveal = false,
  });

  final PlaylistSummary summary;
  final bool reveal;

  @override
  ConsumerState<DesktopPlaylistCard> createState() =>
      _DesktopPlaylistCardState();
}

class _DesktopPlaylistCardState extends ConsumerState<DesktopPlaylistCard> {
  bool _hovered = false;
  bool _playing = false;

  ContainerTransformOrigin? _captureOrigin(Color surfaceColor) =>
      ContainerTransformOrigin.capture(
        context,
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        color: surfaceColor,
        revealPadding: ShellBottomArea.revealPaddingOf(context),
      );

  void _openDetail(Color surfaceColor) {
    context.push(
      discoveryPlaylistDetailPath(widget.summary),
      extra: ContainerTransformExtra(
        widget.summary,
        origin: _captureOrigin(surfaceColor),
      ),
    );
  }

  void _openPreviewDialog(Color surfaceColor) {
    final origin = _captureOrigin(surfaceColor);
    showAppDialog<void>(
      context: context,
      builder: (_) =>
          PlaylistPreviewDialog(summary: widget.summary, origin: origin),
    );
  }

  Future<void> _handleQuickPlay() async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      await playOnlineCollectionFromDiscovery(
        context,
        ref,
        source: widget.summary.source,
        id: widget.summary.id,
      );
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;

    const cardRadius = BorderRadius.all(Radius.circular(14));
    const topCoverRadius = BorderRadius.vertical(top: Radius.circular(13));
    final cardBg = isDark ? const Color(0xFF222226) : Colors.white;
    final borderColor = _hovered
        ? scheme.primary.withValues(alpha: isDark ? 0.38 : 0.28)
        : (isDark
              ? Colors.white.withValues(alpha: 0.065)
              : Colors.black.withValues(alpha: 0.06));
    final showOverlay = _hovered || _playing;

    return DiscoveryReveal(
      enabled: widget.reveal,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openDetail(cardBg),
          onSecondaryTap: () => _openPreviewDialog(cardBg),
          child: AnimatedContainer(
            duration: AppMotion.short,
            curve: AppMotion.emphasized,
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: cardRadius,
              border: Border.all(color: borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: _hovered
                        ? (isDark ? 0.32 : 0.085)
                        : (isDark ? 0.14 : 0.025),
                  ),
                  blurRadius: _hovered ? 22 : 10,
                  offset: Offset(0, _hovered ? 7 : 3),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: topCoverRadius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: _hovered ? 1.045 : 1.0,
                          duration: AppMotion.medium,
                          curve: AppMotion.emphasized,
                          child: SpringArtworkHero(
                            tag: onlinePlaylistArtworkHeroTag(
                              summary.source,
                              summary.id,
                            ),
                            child: HeroArtworkShape(
                              borderRadius: topCoverRadius,
                              child: DiscoveryPlaylistCover(
                                url: summary.coverUrl,
                                size: 36,
                              ),
                            ),
                          ),
                        ),
                        if (summary.playCount != null && summary.playCount! > 0)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.52),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.headphones_rounded,
                                        size: 11,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 3.5),
                                      Text(
                                        _compactCount(summary.playCount!),
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          height: 1.1,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned.fill(
                          child: AnimatedOpacity(
                            opacity: showOverlay ? 1 : 0,
                            duration: AppMotion.short,
                            child: IgnorePointer(
                              ignoring: !showOverlay,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    stops: const [0.48, 1.0],
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.46),
                                    ],
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(9),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Tooltip(
                                        message: '预览曲目 (右键)',
                                        waitDuration: const Duration(
                                          milliseconds: 400,
                                        ),
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () =>
                                              _openPreviewDialog(cardBg),
                                          child: Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(
                                                alpha: 0.56,
                                              ),
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: Colors.white.withValues(
                                                  alpha: 0.18,
                                                ),
                                              ),
                                            ),
                                            alignment: Alignment.center,
                                            child: const Icon(
                                              Icons.format_list_bulleted_rounded,
                                              size: 16,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const Spacer(),
                                      Tooltip(
                                        message: '立即播放歌单',
                                        waitDuration: const Duration(
                                          milliseconds: 400,
                                        ),
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () =>
                                              unawaited(_handleQuickPlay()),
                                          child: Container(
                                            width: 36,
                                            height: 36,
                                            decoration: BoxDecoration(
                                              color: scheme.primary,
                                              shape: BoxShape.circle,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.28),
                                                  blurRadius: 10,
                                                  offset: const Offset(0, 3),
                                                ),
                                              ],
                                            ),
                                            alignment: Alignment.center,
                                            child: _playing
                                                ? SizedBox.square(
                                                    dimension: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                          color:
                                                              scheme.onPrimary,
                                                        ),
                                                  )
                                                : Icon(
                                                    Icons.play_arrow_rounded,
                                                    size: 21,
                                                    color: scheme.onPrimary,
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(11, 10, 11, 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            summary.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _primarySubtitle(summary),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.1,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (summary.creator?.trim().isNotEmpty == true &&
                                summary.trackCount != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                '${summary.trackCount} 首',
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.1,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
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

String _primarySubtitle(PlaylistSummary summary) {
  if (summary.creator?.trim().isNotEmpty == true) {
    return summary.creator!.trim();
  }
  if (summary.trackCount != null) return '${summary.trackCount} 首';
  return '${summary.source.label}精选';
}

String _compactCount(int count) {
  if (count >= 100000000) {
    return '${(count / 100000000).toStringAsFixed(count >= 1000000000 ? 0 : 1)}亿';
  }
  if (count >= 10000) {
    return '${(count / 10000).toStringAsFixed(count >= 100000 ? 0 : 1)}万';
  }
  return '$count';
}
