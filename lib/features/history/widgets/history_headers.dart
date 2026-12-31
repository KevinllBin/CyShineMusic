import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/widgets/header_control_style.dart';
import '../../../theme/app_motion.dart';
import '../../playlists/widgets/expanding_header_search.dart';
import '../playback_history_entry.dart';
import 'history_collection_view.dart';
import 'history_helpers.dart';
import 'history_song_list.dart';

class HistoryMobileHeader extends StatelessWidget {
  const HistoryMobileHeader({
    super.key,
    required this.hasHistory,
    required this.searching,
    required this.searchController,
    required this.searchFocusNode,
    required this.onClear,
    required this.onOpenSearch,
    required this.onCloseSearch,
    required this.onSearchChanged,
  });

  final bool hasHistory;
  final bool searching;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final VoidCallback onClear;
  final VoidCallback onOpenSearch;
  final VoidCallback onCloseSearch;
  final ValueChanged<String> onSearchChanged;

  @override
  Widget build(BuildContext context) {
    const headerActionGap = 10.0;
    final clearButton = HeaderIconButton(
      key: const ValueKey('history-clear-button'),
      tooltip: '清空播放历史',
      onPressed: onClear,
      icon: glyph.GlyphIcon(
        MusicActionGlyphs.trash,
        size: prism.TonalButtonSize.bar.icon,
      ),
    );

    final closedBar = Row(
      children: [
        Expanded(
          child: Text(
            '播放历史',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: prism.AppTextStyle.pageTitle.of(context),
          ),
        ),
        const SizedBox(width: headerActionGap),
        SizedBox(width: prism.TonalButtonSize.bar.button),
        if (hasHistory) ...[
          const SizedBox(width: headerActionGap),
          clearButton,
        ],
      ],
    );

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: SizedBox(
          height: prism.TonalButtonSize.bar.button,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedOpacity(
                opacity: searching ? 0 : 1,
                duration: AppMotion.short,
                curve: AppMotion.emphasized,
                child: IgnorePointer(
                  ignoring: searching,
                  child: ExcludeSemantics(
                    excluding: searching,
                    child: closedBar,
                  ),
                ),
              ),
              Positioned.fill(
                child: ExpandingHeaderSearch(
                  title: '播放历史',
                  hint: '搜索播放历史',
                  tooltip: '搜索播放历史',
                  collapsedContent: const SizedBox.shrink(),
                  closedEndInset: hasHistory
                      ? headerActionGap + prism.TonalButtonSize.bar.button
                      : 0,
                  controller: searchController,
                  focusNode: searchFocusNode,
                  expanded: searching,
                  onOpen: onOpenSearch,
                  onClose: onCloseSearch,
                  onChanged: onSearchChanged,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HistoryDesktopHeader extends StatelessWidget {
  const HistoryDesktopHeader({
    super.key,
    required this.tab,
    required this.songCount,
    required this.collectionCount,
    required this.collections,
    required this.selectedCollectionType,
    required this.hasHistory,
    required this.showPlayAll,
    required this.canPlayAll,
    required this.searchController,
    required this.searchFocusNode,
    required this.onSearchChanged,
    required this.onTabChanged,
    required this.onCollectionTypeSelected,
    required this.onPlayAll,
    required this.onClear,
  });

  final HistoryTab tab;
  final int songCount;
  final int collectionCount;
  final List<PlaybackHistoryEntry> collections;
  final PlaybackHistoryType? selectedCollectionType;
  final bool hasHistory;
  final bool showPlayAll;
  final bool canPlayAll;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<HistoryTab> onTabChanged;
  final ValueChanged<PlaybackHistoryType?> onCollectionTypeSelected;
  final VoidCallback onPlayAll;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prismScheme = prism.Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        kHistoryDesktopHorizontalPadding,
        4,
        kHistoryDesktopHorizontalPadding,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '播放历史',
                key: const ValueKey('desktop-history-title'),
                style: TextStyle(
                  fontSize: 26,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: prism.SearchField(
                      key: const ValueKey('history-search-field'),
                      controller: searchController,
                      focusNode: searchFocusNode,
                      height: prism.TonalButtonSize.section.button,
                      fill: prism.SurfaceLevel.block.colorOf(prismScheme),
                      hintText: '搜索播放历史',
                      onChanged: onSearchChanged,
                    ),
                  ),
                ),
              ),
              if (showPlayAll) ...[
                const SizedBox(width: 12),
                prism.FilledButton.icon(
                  key: const ValueKey('history-play-all-button'),
                  onPressed: canPlayAll ? onPlayAll : null,
                  style: prism.ButtonStyle.from(
                    backgroundColor: scheme.secondaryContainer,
                    foregroundColor: scheme.onSecondaryContainer,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('播放全部'),
                ),
              ],
              if (hasHistory) ...[
                const SizedBox(width: 8),
                prism.FilledButton.icon(
                  key: const ValueKey('history-clear-button'),
                  onPressed: onClear,
                  style: prism.ButtonStyle.from(
                    backgroundColor: scheme.secondaryContainer,
                    foregroundColor: scheme.onSecondaryContainer,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('清空'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              prism.SegmentedControl<HistoryTab>(
                key: const ValueKey('history-tab-switcher'),
                segments: [
                  (HistoryTab.songs, '歌曲 $songCount'),
                  (HistoryTab.collections, '内容 $collectionCount'),
                ],
                value: tab,
                height: prism.TonalButtonSize.section.button,
                inset: 3,
                expand: false,
                tone: prism.SegmentedControlTone.surface,
                onChanged: onTabChanged,
              ),
              if (tab == HistoryTab.collections) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: HistoryCollectionTypeFilter(
                    selectedType: selectedCollectionType,
                    collections: collections,
                    horizontalPadding: 0,
                    onSelected: onCollectionTypeSelected,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
