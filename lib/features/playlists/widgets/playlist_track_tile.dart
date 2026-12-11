import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import '../../../core/ui/cover_radius.dart';
import '../../../theme/app_motion.dart';
import '../../downloads/download_progress.dart';
import '../../songs/widgets/song_actions_menu.dart';
import '../resolved_playlist_track.dart';
import 'playlist_artwork.dart';

bool get _isDesktopPlaylistTrackTile =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

const double _trackCoverSize = 52;
const double _trackRowMinHeight = 68;
const double _trackCoverRadius = 10;

class PlaylistTrackTile extends ConsumerWidget {
  const PlaylistTrackTile({
    super.key,
    required this.playlistId,
    required this.index,
    required this.item,
    required this.playing,
    required this.batchMode,
    required this.batchSubmitting,
    required this.selected,
    required this.onToggleSelected,
    required this.onPlay,
    required this.onDownload,
    required this.onAddNext,
    required this.onRemove,
    this.batchContextMenuItemsBuilder,
  });

  final String playlistId;
  final int index;
  final ResolvedPlaylistTrack item;
  final bool playing;
  final bool batchMode;
  final bool batchSubmitting;
  final bool selected;
  final VoidCallback onToggleSelected;
  final VoidCallback onPlay;
  final VoidCallback? onDownload;
  final VoidCallback? onAddNext;
  final VoidCallback onRemove;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final music = item.track.musicInfo;
    final task = music == null
        ? null
        : ref.watch(
            downloadProgressProvider.select(
              (value) => value.latestTaskForMusic(music.id),
            ),
          );
    final isLocal = item.localEntry != null;
    final selectionEnabled = !batchSubmitting && task?.isBusy != true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final shortDuration = reduceMotion ? Duration.zero : AppMotion.short;
    final mediumDuration = reduceMotion ? Duration.zero : AppMotion.medium;

    final backgroundColor = batchMode && selected
        ? scheme.primaryContainer.withValues(alpha: 0.56)
        : playing
        ? scheme.primaryContainer.withValues(alpha: 0.2)
        : Colors.transparent;
    final titleColor = batchMode && selected
        ? scheme.onPrimaryContainer
        : playing
        ? scheme.primary
        : scheme.onSurface;
    final supportingColor = batchMode && selected
        ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
        : playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;

    final isDesktop = _isDesktopPlaylistTrackTile;
    final batchItemsBuilder = batchContextMenuItemsBuilder;
    final contextMenuEnabled =
        !batchMode || (batchMode && batchItemsBuilder != null);

    return prism.ContextMenuArea(
      enabled: contextMenuEnabled,
      useRootNavigator: true,
      itemsBuilder: (menuContext) {
        if (batchMode && batchItemsBuilder != null) {
          return batchItemsBuilder(menuContext);
        }
        return SongActionsMenu.playlistItems(
          onPlay: onPlay,
          onRemove: onRemove,
          onAddNext: onAddNext,
          onDownload: onDownload,
          downloadTask: task,
          downloaded: isLocal,
        );
      },
      child: AnimatedContainer(
      duration: shortDuration,
      curve: AppMotion.emphasized,
      constraints: const BoxConstraints(minHeight: _trackRowMinHeight),
      color: backgroundColor,
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          button: true,
          selected: batchMode && selected,
          hint: batchMode ? '轻触选择歌曲' : '轻触播放',
          child: InkWell(
            onTap: batchMode
                ? (selectionEnabled ? onToggleSelected : null)
                : onPlay,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 2, 8),
              child: Row(
                children: [
                  ResolvingPlaylistTrackArtwork(
                    playlistId: playlistId,
                    track: item.track,
                    size: _trackCoverSize,
                    radius: CoverRadius.track(mobile: _trackCoverRadius),
                    placeholder: Container(
                      width: _trackCoverSize,
                      height: _trackCoverSize,
                      color: scheme.secondaryContainer,
                      alignment: Alignment.center,
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          color: scheme.onSecondaryContainer,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (playing) ...[
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 16,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                item.track.name.trim().isEmpty
                                    ? '未知歌曲'
                                    : item.track.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: titleColor,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  height: 1.1,
                                  letterSpacing: 0,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            item.track.singer.trim().isEmpty
                                ? '未知歌手'
                                : item.track.singer,
                            isLocal ? '本地' : item.track.source.label,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: supportingColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            height: 1.08,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedSize(
                    duration: mediumDuration,
                    curve: AppMotion.emphasized,
                    alignment: Alignment.centerRight,
                    child: AnimatedSwitcher(
                      duration: mediumDuration,
                      switchInCurve: AppMotion.emphasizedDecelerate,
                      switchOutCurve: AppMotion.emphasizedAccelerate,
                      transitionBuilder: (child, animation) {
                        final offset = Tween<Offset>(
                          begin: const Offset(0.18, 0),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: offset,
                            child: child,
                          ),
                        );
                      },
                      child: batchMode
                          ? SizedBox.square(
                              key: const ValueKey('playlist-select-action'),
                              dimension: 48,
                              child: Center(
                                child: prism.Checkbox(
                                  value: selected,
                                  isCircle: true,
                                  onChanged: selectionEnabled
                                      ? (_) => onToggleSelected()
                                      : null,
                                ),
                              ),
                            )
                          : isDesktop
                          ? const SizedBox.shrink(
                              key: ValueKey('playlist-menu-hidden-desktop'),
                            )
                          : SongActionsMenu.playlist(
                              key: ValueKey('playlist-menu-${item.track.id}'),
                              onRemove: onRemove,
                              onAddNext: onAddNext,
                              onDownload: onDownload,
                              downloadTask: task,
                              downloaded: isLocal,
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
    );
  }
}
