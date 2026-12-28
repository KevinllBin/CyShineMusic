import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../theme/app_theme.dart';
import '../search_history_store.dart';

class SearchHistorySuggestions extends ConsumerWidget {
  const SearchHistorySuggestions({
    super.key,
    required this.onSelected,
    this.chipStyle = false,
  });

  final ValueChanged<String> onSelected;

  /// Renders recent searches as a compact horizontal wrap of pill chips
  /// (used on the standalone Search empty state).
  final bool chipStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (history.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(chipStyle ? 4 : 18),
        child: Text(
          '暂无搜索记录',
          style: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
            fontSize: chipStyle ? 13 : null,
            color: scheme.onSurfaceVariant,
            fontFamilyFallback: AppTheme.fontFallback,
          ),
        ),
      );
    }

    final store = ref.read(searchHistoryProvider.notifier);
    if (chipStyle) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '最近搜索',
                  style: (theme.textTheme.bodySmall ?? const TextStyle())
                      .copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                        fontFamilyFallback: AppTheme.fontFallback,
                      ),
                ),
              ),
              prism.TextButton(
                onPressed: store.clear,
                style: prism.ButtonStyle.from(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: prism.VisualDensity.compact,
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurfaceVariant,
                  textStyle: (theme.textTheme.bodySmall ?? const TextStyle())
                      .copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        fontFamilyFallback: AppTheme.fontFallback,
                      ),
                ),
                child: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              for (final keyword in history)
                _HistoryPillChip(
                  key: ValueKey(keyword),
                  keyword: keyword,
                  onTap: () => onSelected(keyword),
                  onDelete: () => store.remove(keyword),
                ),
            ],
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(18, 4, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text('搜索记录', style: theme.textTheme.titleSmall)),
              prism.TextButton(onPressed: store.clear, child: const Text('清空')),
            ],
          ),
        ),
        for (final keyword in history)
          ListTile(
            key: ValueKey(keyword),
            minTileHeight: 54,
            contentPadding: const EdgeInsetsDirectional.fromSTEB(18, 0, 8, 0),
            leading: Icon(
              Icons.history_rounded,
              color: scheme.onSurfaceVariant,
              size: 20,
            ),
            title: Text(keyword, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: prism.IconButton(
              tooltip: '删除记录',
              icon: const Icon(Icons.close_rounded, size: 18),
              style: prism.ButtonStyle.from(
                visualDensity: prism.VisualDensity.compact,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              onPressed: () => store.remove(keyword),
            ),
            onTap: () => onSelected(keyword),
          ),
      ],
    );
  }
}

class _HistoryPillChip extends StatefulWidget {
  const _HistoryPillChip({
    super.key,
    required this.keyword,
    required this.onTap,
    required this.onDelete,
  });

  final String keyword;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_HistoryPillChip> createState() => _HistoryPillChipState();
}

class _HistoryPillChipState extends State<_HistoryPillChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fill = _hovered
        ? scheme.onSurface.withValues(alpha: 0.06)
        : scheme.onSurface.withValues(alpha: 0.03);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: prism.Surface(
        color: fill,
        shape: prism.AppShape.full,
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: prism.TextButton(
                onPressed: widget.onTap,
                style: prism.ButtonStyle.from(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.fromLTRB(14, 7, 4, 7),
                  visualDensity: prism.VisualDensity.standard,
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurface,
                  textStyle: (theme.textTheme.bodyMedium ?? const TextStyle())
                      .copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w400,
                        fontFamilyFallback: AppTheme.fontFallback,
                      ),
                ),
                child: Text(
                  widget.keyword,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            prism.IconButton(
              tooltip: '删除记录',
              onPressed: widget.onDelete,
              style: prism.ButtonStyle.from(
                minimumSize: const Size.square(28),
                padding: const EdgeInsets.fromLTRB(4, 7, 10, 7),
                tapTargetSize: prism.TapTargetSize.shrinkWrap,
                foregroundColor: scheme.onSurfaceVariant.withValues(
                  alpha: _hovered ? 0.9 : 0.62,
                ),
              ),
              icon: const Icon(Icons.close_rounded, size: 14),
            ),
          ],
        ),
      ),
    );
  }
}
