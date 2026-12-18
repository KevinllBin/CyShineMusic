import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/cover_placeholder.dart';
import '../../../core/ui/cover_radius.dart';
import '../../downloads/download_progress.dart';

/// Shared column geometry between the pinned table header, data rows, and
/// loading skeletons so columns stay pixel-aligned across all window widths.
class DesktopPlaylistTableMetrics {
  const DesktopPlaylistTableMetrics._();

  static const double horizontalPadding = 28;
  static const double rowInnerPadding = 10;
  static const double rowContentHorizontalPadding =
      horizontalPadding + rowInnerPadding;
  static const double indexWidth = 48;
  static const int titleFlex = 26;
  static const int albumFlex = 16;
  static const double durationWidth = 72;
  static const double albumBreakpoint = 720;
  static const double rowHeight = 58;
  static const double coverSize = 42;
  static const double coverRadius = CoverRadius.desktopTrack;
}

class DesktopPlaylistTableHeader extends StatelessWidget {
  const DesktopPlaylistTableHeader({
    super.key,
    required this.showAlbum,
    required this.showDuration,
  });

  final bool showAlbum;
  final bool showDuration;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DesktopPlaylistTableMetrics.rowInnerPadding,
      ),
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            SizedBox(
              width: DesktopPlaylistTableMetrics.indexWidth,
              child: Center(child: Text('#', style: labelStyle)),
            ),
            Expanded(
              flex: DesktopPlaylistTableMetrics.titleFlex,
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text('标题', style: labelStyle),
              ),
            ),
            if (showAlbum)
              Expanded(
                flex: DesktopPlaylistTableMetrics.albumFlex,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text('专辑', style: labelStyle),
                ),
              ),
            if (showDuration)
              SizedBox(
                width: DesktopPlaylistTableMetrics.durationWidth,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text('时长', style: labelStyle),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// High-performance PrismUI multi-column desktop track row:
/// - `#` (rank / Prism [prism.Checkbox] in batch mode / active eq icon)
/// - `标题` (cover + title + source badge + artist)
/// - `专辑` (independent column on wide windows)
/// - `时长` (right-aligned duration, plus compact download progress if busy)
///
/// Supports left-click double-tap to play, right-click [prism.ContextMenuArea],
/// and single-click selection in batch mode.
class DesktopPlaylistTrackRow extends StatefulWidget {
  const DesktopPlaylistTrackRow({
    super.key,
    required this.rank,
    required this.cover,
    required this.title,
    required this.artist,
    required this.album,
    this.sourceBadge,
    this.duration,
    this.showDuration = true,
    this.highlightTopRanks = false,
    this.playing = false,
    this.playingActive = false,
    this.batchMode = false,
    this.selected = false,
    this.selectionEnabled = true,
    this.downloaded = false,
    this.downloadTask,
    this.onPlay,
    this.onToggleSelected,
    this.contextMenuItemsBuilder,
  });

  final int rank;
  final Widget cover;
  final String title;
  final String artist;
  final String album;
  final String? sourceBadge;
  final String? duration;
  final bool showDuration;
  final bool highlightTopRanks;
  final bool playing;
  final bool playingActive;
  final bool batchMode;
  final bool selected;
  final bool selectionEnabled;
  final bool downloaded;
  final DownloadTask? downloadTask;
  final VoidCallback? onPlay;
  final VoidCallback? onToggleSelected;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  contextMenuItemsBuilder;

  @override
  State<DesktopPlaylistTrackRow> createState() =>
      _DesktopPlaylistTrackRowState();
}

class _DesktopPlaylistTrackRowState extends State<DesktopPlaylistTrackRow> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final task = widget.downloadTask;
    final downloading = task?.isBusy == true;
    final failed = task?.stage == DownloadStage.failed;
    final showAlbum =
        MediaQuery.sizeOf(context).width >=
        DesktopPlaylistTableMetrics.albumBreakpoint;

    final isDark = scheme.brightness == Brightness.dark;
    final Color fill;
    if (widget.batchMode && widget.selected) {
      fill = scheme.primary.withValues(alpha: isDark ? 0.16 : 0.08);
    } else if (widget.playing) {
      fill = scheme.primary.withValues(alpha: isDark ? 0.12 : 0.06);
    } else if (failed) {
      fill = scheme.errorContainer.withValues(alpha: 0.16);
    } else {
      fill = Colors.transparent;
    }

    final titleColor = widget.playing ? scheme.primary : scheme.onSurface;
    final mutedColor = widget.playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;
    final subtleColor = scheme.onSurfaceVariant.withValues(alpha: 0.72);

    final isTopRank = widget.highlightTopRanks && widget.rank <= 3;
    final rankText = widget.rank.toString().padLeft(2, '0');
    final albumText = widget.album.trim().isEmpty ? '—' : widget.album.trim();
    final durationText = widget.duration?.trim() ?? '';

    final content = SizedBox(
      height: DesktopPlaylistTableMetrics.rowHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal:
                    DesktopPlaylistTableMetrics.rowContentHorizontalPadding,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: DesktopPlaylistTableMetrics.indexWidth,
                    child: Center(
                      child: _buildLeadingCell(
                        scheme: scheme,
                        rankText: rankText,
                        isTopRank: isTopRank,
                        subtleColor: subtleColor,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: DesktopPlaylistTableMetrics.titleFlex,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              DesktopPlaylistTableMetrics.coverRadius,
                            ),
                            child: SizedBox.square(
                              dimension: DesktopPlaylistTableMetrics.coverSize,
                              child: widget.cover,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: widget.playing
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: titleColor,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    if (widget.sourceBadge case final badge?
                                        when badge.isNotEmpty) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.primary.withValues(
                                            alpha: isDark ? 0.18 : 0.10,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                        child: Text(
                                          badge,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            height: 1.1,
                                            fontWeight: FontWeight.w600,
                                            color: scheme.primary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Expanded(
                                      child: Text(
                                        widget.artist.trim().isEmpty
                                            ? '未知歌手'
                                            : widget.artist.trim(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: mutedColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (showAlbum)
                    Expanded(
                      flex: DesktopPlaylistTableMetrics.albumFlex,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 16),
                        child: Text(
                          albumText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: mutedColor),
                        ),
                      ),
                    ),
                  if (widget.showDuration || downloading)
                    SizedBox(
                      width: DesktopPlaylistTableMetrics.durationWidth,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (downloading) ...[
                            SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(
                                value: task?.fraction,
                                strokeWidth: 2,
                                color: scheme.primary,
                              ),
                            ),
                            if (widget.showDuration) const SizedBox(width: 8),
                          ],
                          if (widget.showDuration)
                            Text(
                              durationText.isEmpty ? '—' : durationText,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 12,
                                color: subtleColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.7,
            indent:
                DesktopPlaylistTableMetrics.rowContentHorizontalPadding +
                DesktopPlaylistTableMetrics.indexWidth,
            endIndent: DesktopPlaylistTableMetrics.rowContentHorizontalPadding,
            color: scheme.outlineVariant.withValues(alpha: 0.28),
          ),
        ],
      ),
    );

    final surface = prism.PressSurface(
      fill: fill,
      shape: prism.AppShape.none,
      look: prism.PressLook.tint,
      selected: widget.batchMode && widget.selected,
      showsHover: true,
      onPressed: widget.batchMode
          ? (widget.selectionEnabled ? widget.onToggleSelected : null)
          : (widget.onPlay != null ? () {} : null),
      child: content,
    );

    final interactive = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: !widget.batchMode ? widget.onPlay : null,
      child: surface,
    );

    final itemsBuilder = widget.contextMenuItemsBuilder;
    if (itemsBuilder == null) return interactive;
    return prism.ContextMenuArea(
      useRootNavigator: true,
      itemsBuilder: itemsBuilder,
      child: interactive,
    );
  }

  Widget _buildLeadingCell({
    required ColorScheme scheme,
    required String rankText,
    required bool isTopRank,
    required Color subtleColor,
  }) {
    if (widget.batchMode) {
      return prism.Checkbox(
        value: widget.selected,
        isCircle: true,
        onChanged: widget.selectionEnabled && widget.onToggleSelected != null
            ? (_) => widget.onToggleSelected!()
            : null,
      );
    }
    if (widget.playing) {
      return Icon(Icons.graphic_eq_rounded, size: 18, color: scheme.primary);
    }
    return Text(
      rankText,
      style: TextStyle(
        fontSize: isTopRank ? 13.5 : 12.5,
        fontWeight: isTopRank ? FontWeight.w700 : FontWeight.w500,
        color: isTopRank ? scheme.primary : subtleColor,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class DesktopPlaylistTrackSkeleton extends StatelessWidget {
  const DesktopPlaylistTrackSkeleton({super.key, this.showDuration = true});

  final bool showDuration;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final showAlbum =
        MediaQuery.sizeOf(context).width >=
        DesktopPlaylistTableMetrics.albumBreakpoint;
    return SizedBox(
      key: const ValueKey('detail-track-skeleton'),
      height: DesktopPlaylistTableMetrics.rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DesktopPlaylistTableMetrics.rowContentHorizontalPadding,
        ),
        child: Row(
          children: [
            SizedBox(
              width: DesktopPlaylistTableMetrics.indexWidth,
              child: Center(
                child: Container(
                  width: 18,
                  height: 10,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
            ),
            Expanded(
              flex: DesktopPlaylistTableMetrics.titleFlex,
              child: Row(
                children: [
                  const ClipRRect(
                    borderRadius: BorderRadius.all(
                      Radius.circular(DesktopPlaylistTableMetrics.coverRadius),
                    ),
                    child: SizedBox.square(
                      dimension: DesktopPlaylistTableMetrics.coverSize,
                      child: CoverLoadingSkeleton(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: 0.56,
                          child: Container(
                            height: 12,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FractionallySizedBox(
                          widthFactor: 0.34,
                          child: Container(
                            height: 9,
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (showAlbum)
              Expanded(
                flex: DesktopPlaylistTableMetrics.albumFlex,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 0.62,
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ),
              ),
            if (showDuration)
              SizedBox(
                width: DesktopPlaylistTableMetrics.durationWidth,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: 34,
                    height: 10,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
