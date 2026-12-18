import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/online_collection_kind.dart';
import '../../discovery/discovery_controller.dart';
import 'desktop_search_shared.dart';
import 'platform_identity.dart';

/// The selected platform's first chart, with one or two columns of tracks.
class DesktopSearchHotTrendsCard extends ConsumerWidget {
  const DesktopSearchHotTrendsCard({
    super.key,
    required this.source,
    required this.onSelectKeyword,
    required this.onPlayMusic,
  });

  final MusicSource source;
  final ValueChanged<String> onSelectKeyword;
  final ValueChanged<MusicInfo> onPlayMusic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final boardsAsync = ref.watch(leaderboardBoardsProvider(source));
    final firstBoard = boardsAsync.asData?.value.firstOrNull;
    final detailAsync = firstBoard == null
        ? null
        : ref.watch(
            onlinePlaylistDetailProvider(
              OnlinePlaylistKey(
                source: source,
                id: firstBoard.boardId,
                kind: OnlineCollectionKind.leaderboard,
                maxTracks: 10,
              ),
            ),
          );

    final tracks =
        detailAsync?.asData?.value.tracks ??
        firstBoard?.previewTracks ??
        const <MusicInfo>[];
    final topTracks = tracks.take(8).toList(growable: false);
    final loading =
        boardsAsync.isLoading ||
        (topTracks.isEmpty && detailAsync?.isLoading == true);

    if (!loading && topTracks.isEmpty) return const SizedBox.shrink();
    final boardName = firstBoard?.name.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 28,
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  boardName.isEmpty ? '热歌榜' : boardName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: prism.AppTextStyle.callout
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurface),
                ),
              ),
              SizedBox.square(
                dimension: 16,
                child: FittedBox(child: MusicPlatformIcon(source: source)),
              ),
              Text(
                source.fullName,
                style: prism.AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        prism.Card(
          inert: true,
          shape: prism.AppShape.lg,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final count = loading ? 8 : topTracks.length;
                final columns = constraints.maxWidth >= 600 && count > 1
                    ? 2
                    : 1;
                final rows = (count / columns).ceil();
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 24,
                  children: [
                    for (var column = 0; column < columns; column++)
                      Expanded(
                        child: Column(
                          spacing: 4,
                          children: [
                            for (
                              var i = column * rows;
                              i < (column + 1) * rows && i < count;
                              i++
                            )
                              if (loading)
                                const _HotTrendPlaceholder()
                              else
                                _HotTrendRow(
                                  rank: i + 1,
                                  music: topTracks[i],
                                  onSearch: () =>
                                      onSelectKeyword(topTracks[i].name),
                                  onPlay: () => onPlayMusic(topTracks[i]),
                                ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _HotTrendRow extends StatefulWidget {
  const _HotTrendRow({
    required this.rank,
    required this.music,
    required this.onSearch,
    required this.onPlay,
  });

  final int rank;
  final MusicInfo music;
  final VoidCallback onSearch;
  final VoidCallback onPlay;

  @override
  State<_HotTrendRow> createState() => _HotTrendRowState();
}

class _HotTrendRowState extends State<_HotTrendRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final top = widget.rank <= 3;
    final music = widget.music;
    final duration = music.interval?.trim() ?? '';
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: prism.PressSurface(
        fill: Colors.transparent,
        shape: prism.AppShape.md,
        look: prism.PressLook.tint,
        onPressed: widget.onSearch,
        child: prism.ListRow(
          minHeight: 56,
          minVerticalPadding: 10,
          horizontalTitleGap: 14,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              SizedBox(
                width: 22,
                child: Text(
                  widget.rank.toString().padLeft(2, '0'),
                  style: prism.AppTextStyle.footnote
                      .of(context, emphasized: top)
                      .copyWith(
                        color: top ? scheme.primary : scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              DesktopSearchTrackCover(
                music: music,
                size: 40,
                showPlayOverlay: _hovered,
                onPlayTap: widget.onPlay,
              ),
            ],
          ),
          title: Text(
            music.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: prism.AppTextStyle.subheadline
                .of(context, emphasized: true)
                .copyWith(color: scheme.onSurface),
          ),
          subtitle: Text(
            music.singer.trim().isEmpty
                ? music.source.label
                : music.singer.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: prism.AppTextStyle.caption1
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
          trailing: duration.isEmpty
              ? null
              : Text(
                  duration,
                  style: prism.AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
        ),
      ),
    );
  }
}

class _HotTrendPlaceholder extends StatelessWidget {
  const _HotTrendPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const prism.ListRow(
      minHeight: 56,
      minVerticalPadding: 10,
      horizontalTitleGap: 14,
      padding: EdgeInsets.symmetric(horizontal: 12),
      leading: Padding(
        padding: EdgeInsets.only(left: 34),
        child: prism.SkeletonPill(width: 40, height: 40),
      ),
      title: Align(
        alignment: Alignment.centerLeft,
        child: prism.SkeletonText(width: 124),
      ),
      subtitle: Align(
        alignment: Alignment.centerLeft,
        child: prism.SkeletonText(width: 80),
      ),
    );
  }
}
