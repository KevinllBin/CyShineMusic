import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/playlist_summary.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/container_transform.dart';
import '../discovery_controller.dart';
import 'discovery_helpers.dart';
import 'discovery_playlist_cover.dart';

class PlaylistPreviewDialog extends ConsumerWidget {
  const PlaylistPreviewDialog({super.key, required this.summary, this.origin});

  final PlaylistSummary summary;

  /// 长按弹出本弹窗的那张卡片的容器变换起点：「查看完整歌单」时详情页
  /// 仍从卡片展开，与直接点卡片的动效一致。
  final ContainerTransformOrigin? origin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = OnlinePlaylistKey(source: summary.source, id: summary.id);
    final detail = ref.watch(onlinePlaylistDetailProvider(key));
    final loaded = detail.asData?.value;
    final coverUrl = _firstNonEmpty(summary.coverUrl, loaded?.coverUrl);
    final creator = _firstNonEmpty(summary.creator, loaded?.creator);
    final description = _firstNonEmpty(
      summary.description,
      loaded?.description,
    );
    final trackCount = summary.trackCount ?? loaded?.totalTracks;
    final metadata = <String>[summary.source.label];
    if (creator != null) metadata.add(creator);
    if (trackCount != null) metadata.add('$trackCount 首');
    final scheme = Theme.of(context).colorScheme;
    return AppDialogLayout(
      heading: LayoutBuilder(
        builder: (context, constraints) {
          final sidebar = constraints.maxWidth < 200;
          final cover = ClipRRect(
            borderRadius: prism.AppRadius.md,
            child: SizedBox.square(
              dimension: sidebar ? constraints.maxWidth : 76,
              child: DiscoveryPlaylistCover(url: coverUrl, size: 30),
            ),
          );
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                namesRoute: true,
                header: true,
                child: Text(
                  summary.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: prism.AppTextStyle.headline.of(context),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                metadata.join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: prism.AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sidebar) ...[
                cover,
                const SizedBox(height: 14),
                info,
              ] else
                Row(
                  spacing: 14,
                  children: [
                    cover,
                    Expanded(child: info),
                  ],
                ),
              if (description != null) ...[
                const SizedBox(height: 12),
                Text(
                  description,
                  maxLines: sidebar ? 5 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: prism.AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ],
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            context.push(
              discoveryPlaylistDetailPath(summary),
              extra: ContainerTransformExtra(summary, origin: origin),
            );
          },
          child: const Text('查看完整歌单'),
        ),
      ],
      child: detail.when(
        loading: () => const Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: prism.ActivityIndicator(semanticLabel: '正在读取歌单'),
          ),
        ),
        error: (error, _) => Column(
          children: [
            Text(discoveryFriendlyError(error), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            prism.IconButton.filled(
              style: prism.ButtonStyle.from(
                backgroundColor: scheme.secondaryContainer,
                foregroundColor: scheme.onSecondaryContainer,
              ),
              tooltip: '重试',
              onPressed: () =>
                  ref.invalidate(onlinePlaylistDetailProvider(key)),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        data: (playlist) => Column(
          children: [
            for (final (index, music) in playlist.tracks.take(8).indexed) ...[
              if (index > 0)
                Divider(
                  height: 1,
                  indent: 36,
                  color: scheme.outlineVariant.withValues(alpha: 0.42),
                ),
              ListTile(
                dense: true,
                minTileHeight: 48,
                contentPadding: EdgeInsets.zero,
                minLeadingWidth: 20,
                leading: Center(
                  widthFactor: 1,
                  child: Text(
                    '${index + 1}',
                    style: prism.AppTextStyle.caption1.of(context),
                  ),
                ),
                title: Text(
                  music.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  music.singer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String? _firstNonEmpty(String? primary, String? fallback) {
  final first = primary?.trim();
  if (first != null && first.isNotEmpty) return first;
  final second = fallback?.trim();
  return second == null || second.isEmpty ? null : second;
}
