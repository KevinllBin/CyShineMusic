import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/api/music_api.dart';
import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/storage/settings_store.dart';
import '../../shell/shell_bottom_area.dart';
import '../search_controller.dart';
import '../search_history_store.dart';
import 'desktop_search_header.dart';
import 'desktop_search_hot_trends_card.dart';

final _hotWordsProvider = FutureProvider.family<List<String>, MusicSource>(
  (ref, source) => ref.watch(musicApiProvider).searchHotWords(source),
);

/// Keep search keywords separate from the playable chart.
class DesktopSearchLanding extends ConsumerWidget {
  const DesktopSearchLanding({
    super.key,
    required this.scrollController,
    required this.onSelectKeyword,
    required this.onPlayOnlineMusic,
  });

  final ScrollController scrollController;
  final ValueChanged<String> onSelectKeyword;
  final ValueChanged<MusicInfo> onPlayOnlineMusic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider);
    final selectedSource = ref.watch(
      searchControllerProvider.select((s) => s.source),
    );
    final enabledSources = ref.watch(effectiveSearchSourcesProvider);
    final sourceOrder = ref.watch(
      settingsProvider.select((s) => s.discoverySourceOrder),
    );
    final orderedEnabled = <MusicSource>[
      ...{...sourceOrder, ...enabledSources}.where(enabledSources.contains),
    ];
    final trendSource = selectedSource == MusicSource.all
        ? orderedEnabled
              .where((s) => s != MusicSource.am && s != MusicSource.all)
              .firstOrNull
        : selectedSource;
    final showHotWords =
        selectedSource != MusicSource.am &&
        enabledSources.any((s) => s != MusicSource.am && s != MusicSource.all);

    return prism.Scrollbar(
      controller: scrollController,
      child: SingleChildScrollView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(
          kDesktopSearchHorizontalPadding,
          8,
          kDesktopSearchHorizontalPadding,
          ShellBottomArea.contentPadding(context, 124),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (history.isNotEmpty) ...[
              _RecentSearchSection(
                history: history,
                onSelect: onSelectKeyword,
                onRemove: (kw) =>
                    ref.read(searchHistoryProvider.notifier).remove(kw),
                onClear: () => ref.read(searchHistoryProvider.notifier).clear(),
              ),
              const SizedBox(height: 24),
            ],
            if (showHotWords)
              _HotWordsSection(
                source: selectedSource,
                onSelect: onSelectKeyword,
              ),
            if (trendSource != null && trendSource != MusicSource.am)
              DesktopSearchHotTrendsCard(
                source: trendSource,
                onSelectKeyword: onSelectKeyword,
                onPlayMusic: onPlayOnlineMusic,
              ),
          ],
        ),
      ),
    );
  }
}

class _HotWordsSection extends ConsumerWidget {
  const _HotWordsSection({required this.source, required this.onSelect});

  final MusicSource source;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = _hotWordsProvider(source);
    final result = ref.watch(provider);
    final words = result.asData?.value ?? const <String>[];
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                source == MusicSource.qs ? '推荐搜索' : '热门搜索',
                style: prism.AppTextStyle.callout
                    .of(context, emphasized: true)
                    .copyWith(color: scheme.onSurface),
              ),
              const Spacer(),
              prism.TextButton(
                onPressed: result.isLoading
                    ? null
                    : () => ref.invalidate(provider),
                style: prism.ButtonStyle.from(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurfaceVariant,
                ),
                child: const Text('刷新', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (words.isEmpty && !result.isLoading)
            Text(
              '暂时没有搜索词',
              style: prism.AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (words.isEmpty)
                  for (final width in const [
                    82.0,
                    114.0,
                    72.0,
                    104.0,
                    88.0,
                    70.0,
                  ])
                    prism.SkeletonPill(width: width, height: 32),
                for (final word in words)
                  prism.Chip(label: word, onPressed: () => onSelect(word)),
              ],
            ),
        ],
      ),
    );
  }
}

class _RecentSearchSection extends StatelessWidget {
  const _RecentSearchSection({
    required this.history,
    required this.onSelect,
    required this.onRemove,
    required this.onClear,
  });

  final List<String> history;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onRemove;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '最近搜索',
              style: prism.AppTextStyle.callout
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.onSurface),
            ),
            const Spacer(),
            prism.TextButton(
              onPressed: onClear,
              style: prism.ButtonStyle.from(
                minimumSize: const Size(0, 28),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: prism.TapTargetSize.shrinkWrap,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: const Text('清空', style: TextStyle(fontSize: 13)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final keyword in history)
              _DesktopHistoryPrismChip(
                key: ValueKey('desktop-history-chip-$keyword'),
                keyword: keyword,
                onTap: () => onSelect(keyword),
                onDelete: () => onRemove(keyword),
              ),
          ],
        ),
      ],
    );
  }
}

/// Prism Chip routes the whole chip to onDeleted when both handlers are set.
/// Keep the label and its remove button as separate targets.
class _DesktopHistoryPrismChip extends StatelessWidget {
  const _DesktopHistoryPrismChip({
    super.key,
    required this.keyword,
    required this.onTap,
    required this.onDelete,
  });

  final String keyword;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 252),
      child: SizedBox(
        height: prism.TonalButtonSize.section.button,
        child: prism.Card(
          shape: prism.AppShape.full,
          onPressed: onTap,
          padding: const EdgeInsets.only(left: 14, right: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Flexible(
                child: Text(
                  keyword,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: prism.AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: scheme.onSurface),
                ),
              ),
              prism.IconButton(
                tooltip: '删除记录',
                onPressed: onDelete,
                style: prism.ButtonStyle.from(
                  fixedSize: const Size.square(28),
                  minimumSize: Size.zero,
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                ),
                icon: glyph.GlyphIcon(
                  glyph.Glyphs.close,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
