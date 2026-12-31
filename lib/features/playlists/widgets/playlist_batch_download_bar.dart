import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/widgets/batch_selection_button.dart';

class PlaylistBatchDownloadBar extends StatelessWidget {
  const PlaylistBatchDownloadBar({
    super.key,
    required this.selectedCount,
    required this.downloadableCount,
    required this.submitting,
    required this.onRemove,
    required this.onDownload,
    required this.onPlaySelected,
    this.showRemove = true,
    this.onAddToPlaylist,
  });

  final int selectedCount;
  final int downloadableCount;
  final bool submitting;
  final VoidCallback? onRemove;
  final VoidCallback? onDownload;
  final VoidCallback? onPlaySelected;
  final bool showRemove;
  final VoidCallback? onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      key: const ValueKey('playlist-batch-bottom-bar'),
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: prism.GooSurface(
          color: scheme.surfaceContainer,
          glass: prism.LiquidGlassScope.of(context)
              ? prism.LiquidGlassStyle.pill(prism.Theme.of(context).colorScheme)
              : null,
          child: prism.GooPane(
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  if (showRemove)
                    Expanded(
                      child: BatchActionButton(
                        icon: MusicActionGlyphs.playlistRemove,
                        label: selectedCount == 0
                            ? '移出歌单'
                            : '移出 $selectedCount 首',
                        onPressed: submitting ? null : onRemove,
                        enabledColor: scheme.error,
                      ),
                    ),
                  if (!showRemove)
                    Expanded(
                      child: BatchActionButton(
                        icon: MusicActionGlyphs.playlistAdd,
                        label: '加入歌单',
                        onPressed: submitting ? null : onAddToPlaylist,
                      ),
                    ),
                  Expanded(
                    child: BatchActionButton(
                      icon: MusicActionGlyphs.download,
                      label: submitting
                          ? '处理中...'
                          : downloadableCount == 0
                          ? '下载选中'
                          : '下载 $downloadableCount 首',
                      onPressed: submitting ? null : onDownload,
                    ),
                  ),
                  Expanded(
                    child: BatchActionButton(
                      icon: MusicActionGlyphs.playNext,
                      label: selectedCount == 0
                          ? '播放选中'
                          : '播放 $selectedCount 首',
                      onPressed: submitting ? null : onPlaySelected,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
