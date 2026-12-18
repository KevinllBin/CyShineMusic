import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/leaderboard_info.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../../theme/app_motion.dart';
import '../../shell/shell_bottom_area.dart';
import '../discovery_controller.dart';
import 'discovery_prism_surface.dart';
import 'discovery_quick_play.dart';
import 'leaderboard_artwork.dart';

class DesktopLeaderboardCard extends ConsumerStatefulWidget {
  const DesktopLeaderboardCard({
    super.key,
    required this.board,
    required this.index,
  });

  final LeaderboardSummary board;
  final int index;

  @override
  ConsumerState<DesktopLeaderboardCard> createState() =>
      _DesktopLeaderboardCardState();
}

class _DesktopLeaderboardCardState
    extends ConsumerState<DesktopLeaderboardCard> {
  bool _hovered = false;
  bool _playing = false;

  Future<void> _handleQuickPlay() async {
    if (_playing) return;
    setState(() => _playing = true);
    try {
      await playOnlineCollectionFromDiscovery(
        context,
        ref,
        source: widget.board.source,
        id: widget.board.boardId,
        kind: OnlineCollectionKind.leaderboard,
      );
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final board = widget.board;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final identity = (source: board.source, boardId: board.boardId);
    final preview = ref.watch(leaderboardPreviewProvider(identity));
    final resolved = preview.asData?.value;
    final coverUrl =
        ref.watch(leaderboardArtworkProvider(identity)) ?? board.coverUrl;
    final tracks = resolved?.previewTracks ?? const <MusicInfo>[];
    final failed = preview.hasError;

    const cardRadius = BorderRadius.all(Radius.circular(16));
    const coverRadius = BorderRadius.all(Radius.circular(11));
    final cardBg = isDark ? const Color(0xFF222226) : Colors.white;
    final borderColor = _hovered
        ? scheme.primary.withValues(alpha: isDark ? 0.38 : 0.28)
        : (isDark
              ? Colors.white.withValues(alpha: 0.065)
              : Colors.black.withValues(alpha: 0.06));
    final path =
        '/discover/leaderboards/${board.source.code}/${board.boardId}';

    return DiscoveryReveal(
      delay: Duration(milliseconds: widget.index * 30),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => context.push(
            path,
            extra: ContainerTransformExtra(
              (resolved ?? board).copyWith(coverUrl: coverUrl),
              origin: ContainerTransformOrigin.capture(
                context,
                borderRadius: cardRadius,
                color: cardBg,
                revealPadding: ShellBottomArea.revealPaddingOf(context),
              ),
            ),
          ),
          child: AnimatedContainer(
            key: ValueKey('leaderboard-preview-${board.key}'),
            duration: AppMotion.short,
            curve: AppMotion.emphasized,
            height: 136,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: cardRadius,
              border: Border.all(color: borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: _hovered
                        ? (isDark ? 0.30 : 0.08)
                        : (isDark ? 0.14 : 0.03),
                  ),
                  blurRadius: _hovered ? 20 : 10,
                  offset: Offset(0, _hovered ? 6 : 3),
                ),
              ],
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 112,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: coverRadius,
                        child: AnimatedScale(
                          scale: _hovered ? 1.045 : 1.0,
                          duration: AppMotion.medium,
                          curve: AppMotion.emphasized,
                          child: SpringArtworkHero(
                            tag: onlinePlaylistArtworkHeroTag(
                              board.source,
                              board.boardId,
                              kind: OnlineCollectionKind.leaderboard,
                            ),
                            child: HeroArtworkShape(
                              borderRadius: coverRadius,
                              child: LeaderboardArtwork(
                                name: board.name,
                                index: widget.index,
                                coverUrl: coverUrl,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: AnimatedOpacity(
                          opacity: _hovered || _playing ? 1 : 0,
                          duration: AppMotion.short,
                          child: IgnorePointer(
                            ignoring: !_hovered && !_playing,
                            child: Tooltip(
                              message: '立即播放榜单',
                              waitDuration: const Duration(milliseconds: 400),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => unawaited(_handleQuickPlay()),
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.28,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  alignment: Alignment.center,
                                  child: _playing
                                      ? SizedBox.square(
                                          dimension: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: scheme.onPrimary,
                                          ),
                                        )
                                      : Icon(
                                          Icons.play_arrow_rounded,
                                          size: 20,
                                          color: scheme.onPrimary,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              board.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            resolved?.updateFrequency ?? '热榜',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (tracks.isNotEmpty)
                        for (var rank = 0; rank < 3; rank++)
                          _DesktopPreviewTrackRow(
                            rank: rank,
                            track: rank < tracks.length ? tracks[rank] : null,
                          )
                      else if (failed)
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '点击查看完整榜单曲目',
                              maxLines: 2,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      else
                        for (var rank = 0; rank < 3; rank++)
                          const _DesktopTrackSkeleton(),
                    ],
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

class _DesktopPreviewTrackRow extends StatelessWidget {
  const _DesktopPreviewTrackRow({required this.rank, required this.track});

  final int rank;
  final MusicInfo? track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = track;
    final rankColor = switch (rank) {
      0 => scheme.primary,
      1 => scheme.tertiary,
      _ => scheme.onSurfaceVariant,
    };
    return SizedBox(
      height: 25,
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: Text(
              '${rank + 1}',
              style: TextStyle(
                color: rankColor,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Expanded(
            child: item == null
                ? Text(
                    '—',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                : Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: item.name,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 12,
                            fontWeight: rank == 0
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        if (item.singer.trim().isNotEmpty)
                          TextSpan(
                            text: '  ·  ${item.singer.trim()}',
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        ],
      ),
    );
  }
}

class _DesktopTrackSkeleton extends StatelessWidget {
  const _DesktopTrackSkeleton();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.onSurfaceVariant.withValues(alpha: 0.11);
    return SizedBox(
      height: 25,
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: 0.76,
          child: Container(
            height: 8,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
      ),
    );
  }
}
