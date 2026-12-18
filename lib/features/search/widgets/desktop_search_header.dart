import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/search_category.dart';
import '../../../core/storage/settings_store.dart';
import '../../playlists/widgets/desktop_playlist_layout.dart';
import '../../shell/desktop_shortcuts.dart';
import '../search_controller.dart';
import 'platform_identity.dart';

const double kDesktopSearchHorizontalPadding = 28;

const List<SearchCategory> kDesktopSearchCategoryOrder = <SearchCategory>[
  SearchCategory.all,
  SearchCategory.songs,
  SearchCategory.artists,
  SearchCategory.albums,
  SearchCategory.playlists,
];

/// Desktop search field and platform picker.
class DesktopSearchHeader extends ConsumerWidget {
  const DesktopSearchHeader({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.popoverController,
    required this.popover,
    required this.onTapOutside,
    required this.loading,
    required this.onChanged,
    required this.onSubmitted,
    required this.onTapField,
    required this.onKeyEvent,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final OverlayPortalController popoverController;
  final Widget? popover;
  final VoidCallback onTapOutside;
  final bool loading;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onTapField;
  final FocusOnKeyEventCallback onKeyEvent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final prismScheme = prism.Theme.of(context).colorScheme;
    final searchSource = ref.watch(
      searchControllerProvider.select((s) => s.source),
    );
    final enabled = ref.watch(effectiveSearchSourcesProvider);
    final order = ref.watch(
      settingsProvider.select((s) => s.discoverySourceOrder),
    );
    final shortcutKey = ref.watch(
      desktopShortcutsProvider.select((s) => s.local(DesktopAction.search)),
    );
    final resolvedSource =
        searchSource == MusicSource.all || enabled.contains(searchSource)
        ? searchSource
        : MusicSource.all;
    final sources = <MusicSource>[
      MusicSource.all,
      ...{...order, ...enabled}.where(enabled.contains),
    ];

    final field = TextFieldTapRegion(
      onTapOutside: (_) => onTapOutside(),
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: popoverController,
        overlayChildBuilder: (context, info) {
          final content = popover;
          if (content == null) return const SizedBox.shrink();
          final fieldRect = MatrixUtils.transformRect(
            info.childPaintTransform,
            Offset.zero & info.childSize,
          );
          final top = fieldRect.bottom + 8;
          return Positioned(
            left: fieldRect.left,
            top: top,
            width: fieldRect.width,
            child: TextFieldTapRegion(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: (info.overlaySize.height - top - 16).clamp(
                    0.0,
                    420.0,
                  ),
                ),
                child: content,
              ),
            ),
          );
        },
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: onKeyEvent,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => onTapField(),
            child: ListenableBuilder(
              listenable: focusNode,
              builder: (context, _) => prism.SearchField(
                key: const ValueKey('search-input-slot'),
                controller: controller,
                focusNode: focusNode,
                height: prism.TonalButtonSize.section.button,
                fill: prism.SurfaceLevel.block.colorOf(prismScheme),
                hintText: '搜索音乐',
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                trailing: loading
                    ? const prism.ActivityIndicator(size: 16)
                    : !focusNode.hasFocus &&
                          controller.text.isEmpty &&
                          shortcutKey != null
                    ? Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: prism.MetaChip(
                          label: shortcutKey.label(compact: true),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );

    final sourcePicker = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: prism.SegmentedControl<MusicSource>(
        key: const ValueKey('desktop-search-source-switcher'),
        segments: [for (final source in sources) (source, source.shortName)],
        value: resolvedSource,
        height: prism.TonalButtonSize.section.button,
        inset: 3,
        expand: false,
        tone: prism.SegmentedControlTone.surface,
        segmentPadding: const EdgeInsets.symmetric(horizontal: 11),
        segmentKey: (source) =>
            ValueKey('desktop-search-source-${source.code}'),
        segmentLabel: (source) => source.fullName,
        leadingBuilder: (context, source, _) => SizedBox.square(
          dimension: 16,
          child: FittedBox(child: MusicPlatformIcon(source: source)),
        ),
        onChanged: (source) =>
            ref.read(searchControllerProvider.notifier).setSource(source),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        kDesktopSearchHorizontalPadding,
        4,
        kDesktopSearchHorizontalPadding,
        12,
      ),
      child: prism.SurfaceScope(
        level: prism.SurfaceLevel.card,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Reserve space for the input before fitting the platform labels.
            final segmentWidth =
                46 + MediaQuery.textScalerOf(context).scale(26);
            final stacked =
                constraints.maxWidth < 380 + sources.length * segmentWidth;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Row(
                  spacing: 20,
                  children: [
                    Text(
                      '搜索',
                      key: const ValueKey('desktop-search-title'),
                      style: TextStyle(
                        fontSize: 26,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: scheme.onSurface,
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: stacked ? double.infinity : 520,
                          child: field,
                        ),
                      ),
                    ),
                    if (!stacked) sourcePicker,
                  ],
                ),
                if (stacked) sourcePicker,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Category selector and song actions.
class DesktopSearchCategoryToolbar extends ConsumerWidget {
  const DesktopSearchCategoryToolbar({
    super.key,
    required this.state,
    required this.batchMode,
    required this.batchBusy,
    required this.selectedCount,
    required this.allSelected,
    required this.onToggleBatch,
    required this.onToggleSelectAll,
    required this.onPlaySelected,
    required this.onDownloadSelected,
    required this.onAddSelectedToPlaylist,
  });

  final SearchState state;
  final bool batchMode;
  final bool batchBusy;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback onToggleBatch;
  final VoidCallback onToggleSelectAll;
  final VoidCallback? onPlaySelected;
  final VoidCallback? onDownloadSelected;
  final VoidCallback? onAddSelectedToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final songsCount = state.response?.list.length ?? 0;
    final categories = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: prism.SegmentedControl<SearchCategory>(
        key: const ValueKey('desktop-search-category-switcher'),
        segments: [
          for (final cat in kDesktopSearchCategoryOrder) (cat, cat.label),
        ],
        value: state.category,
        height: prism.TonalButtonSize.section.button,
        inset: 3,
        expand: false,
        segmentPadding: const EdgeInsets.symmetric(horizontal: 14),
        segmentKey: (cat) => ValueKey('desktop-search-category-${cat.name}'),
        onChanged: (cat) =>
            ref.read(searchControllerProvider.notifier).setCategory(cat),
      ),
    );

    return prism.SurfaceScope(
      level: prism.SurfaceLevel.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kDesktopSearchHorizontalPadding,
              0,
              kDesktopSearchHorizontalPadding,
              12,
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                categories,
                if (!state.loading &&
                    state.category == SearchCategory.songs &&
                    (batchMode || songsCount > 0))
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _songActions(context, scheme, songsCount),
                  ),
              ],
            ),
          ),
          const prism.Divider(height: 1),
        ],
      ),
    );
  }

  Widget _songActions(
    BuildContext context,
    ColorScheme scheme,
    int songsCount,
  ) {
    if (batchMode) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(
            '已选 $selectedCount 首',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
          DesktopInlineBatchAction(
            key: const ValueKey('desktop-search-batch-select-all'),
            label: allSelected ? '取消全选' : '全选',
            onPressed: batchBusy || songsCount == 0 ? null : onToggleSelectAll,
          ),
          DesktopInlineBatchAction(
            key: const ValueKey('desktop-search-batch-play'),
            label: '播放所选',
            onPressed: batchBusy || selectedCount == 0 ? null : onPlaySelected,
          ),
          DesktopInlineBatchAction(
            key: const ValueKey('desktop-search-batch-download'),
            label: '批量下载',
            highlighted: true,
            onPressed: batchBusy || selectedCount == 0
                ? null
                : onDownloadSelected,
          ),
          DesktopInlineBatchAction(
            key: const ValueKey('desktop-search-batch-add-playlist'),
            label: '加入歌单',
            onPressed: batchBusy || selectedCount == 0
                ? null
                : onAddSelectedToPlaylist,
          ),
          DesktopInlineBatchAction(
            key: const ValueKey('desktop-search-batch-exit'),
            label: '退出批量',
            onPressed: batchBusy ? null : onToggleBatch,
          ),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Text(
          '$songsCount 首',
          style: prism.AppTextStyle.footnote
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant),
        ),
        DesktopInlineBatchAction(
          key: const ValueKey('desktop-search-batch-toggle'),
          label: '批量操作',
          onPressed: onToggleBatch,
        ),
      ],
    );
  }
}
