import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/app_logger.dart';
import '../../../core/services/log_category.dart';
import '../../../core/ui/app_toast.dart';
import '../debug_log_entry.dart';

class DebugLogControls extends StatelessWidget {
  const DebugLogControls({
    super.key,
    required this.searchController,
    required this.searchFocusNode,
    required this.onSearchChanged,
    required this.selectedFilter,
    required this.onFilterSelected,
    required this.errorCount,
    required this.totalCount,
    required this.visibleCount,
    required this.followTail,
    required this.hasActiveFilters,
    required this.onResetFilters,
  });

  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final ValueChanged<String> onSearchChanged;
  final DebugLogFilter selectedFilter;
  final ValueChanged<DebugLogFilter> onFilterSelected;
  final int errorCount;
  final int totalCount;
  final int visibleCount;
  final bool followTail;
  final bool hasActiveFilters;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final prismScheme = prism.Theme.of(context).colorScheme;
    final cardFill = prism.SurfaceLevel.card.colorOf(prismScheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: prism.SearchField(
                key: const ValueKey('debug-log-search-field'),
                controller: searchController,
                focusNode: searchFocusNode,
                fill: cardFill,
                height: 40,
                hintText: '搜索关键词、模块或错误',
                onChanged: onSearchChanged,
              ),
            ),
            const _LogRecordingPill(menuId: 'debug-log-recording-menu'),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            spacing: 8,
            children: [
              for (final filter in DebugLogFilter.values)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: prism.Chip(
                    key: ValueKey('debug-log-filter-${filter.name}'),
                    label: filter == DebugLogFilter.errors && errorCount > 0
                        ? '${filter.label} $errorCount'
                        : filter.label,
                    selected: selectedFilter == filter,
                    onPressed: () => onFilterSelected(filter),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _StreamStatusBar(
          totalCount: totalCount,
          visibleCount: visibleCount,
          followTail: followTail,
          hasActiveFilters: hasActiveFilters,
          onResetFilters: onResetFilters,
        ),
      ],
    );
  }
}

class _LogRecordingPill extends StatefulWidget {
  const _LogRecordingPill({required this.menuId});

  final String menuId;

  @override
  State<_LogRecordingPill> createState() => _LogRecordingPillState();
}

class _LogRecordingPillState extends State<_LogRecordingPill> {
  var _saving = false;

  Future<void> _save(Set<AppLogCategory> categories) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await AppLogger.setRecordingCategories(categories);
    } catch (_) {
      if (mounted) {
        showAppToast(context, '日志设置保存失败，请重试', type: AppToastType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prismScheme = prism.Theme.of(context).colorScheme;
    final cardFill = prism.SurfaceLevel.card.colorOf(prismScheme);

    return ValueListenableBuilder<Set<AppLogCategory>>(
      valueListenable: AppLogger.recordingCategories,
      builder: (context, enabled, _) {
        final active = enabled.isNotEmpty;
        final label = active ? '采集 ${enabled.length}' : '未采集';
        return prism.PopupAnchor(
          key: ValueKey(widget.menuId),
          targetBuilder: (open) => SizedBox(
            height: 40,
            child: prism.PressSurface(
              fill: cardFill,
              shape: prism.AppShape.full,
              onPressed: _saving ? null : open,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  glyph.GlyphIcon(
                    prism_glyphs.AppGlyphs.sliders,
                    size: 16,
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  Text(
                    label,
                    style: prism.AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(
                          color: active
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                  glyph.GlyphIcon(
                    glyph.Glyphs.picker,
                    size: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          popupBuilder: (_) => ValueListenableBuilder<Set<AppLogCategory>>(
            valueListenable: AppLogger.recordingCategories,
            builder: (_, current, _) => prism.PopupMenu(
              items: [
                for (final category in AppLogCategory.values)
                  prism.PopupMenuItem(
                    label: category.label,
                    checked: current.contains(category),
                    keepsOpen: true,
                    executeImmediately: true,
                    onPressed: _saving
                        ? null
                        : () => _save({
                            ...current.where((item) => item != category),
                            if (!current.contains(category)) category,
                          }),
                  ),
                prism.PopupMenuItem(
                  label: '全部关闭',
                  checked: current.isEmpty,
                  keepsOpen: true,
                  executeImmediately: true,
                  section: const prism.PopupMenuSection(),
                  onPressed: _saving || current.isEmpty
                      ? null
                      : () => _save({}),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StreamStatusBar extends StatelessWidget {
  const _StreamStatusBar({
    required this.totalCount,
    required this.visibleCount,
    required this.followTail,
    required this.hasActiveFilters,
    required this.onResetFilters,
  });

  final int totalCount;
  final int visibleCount;
  final bool followTail;
  final bool hasActiveFilters;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final countText = hasActiveFilters
        ? '匹配 $visibleCount / 共 $totalCount 条'
        : '共 $totalCount 条';

    return ValueListenableBuilder<Set<AppLogCategory>>(
      valueListenable: AppLogger.recordingCategories,
      builder: (context, enabled, _) {
        final recording = enabled.isNotEmpty;
        final dotColor = !recording
            ? scheme.outline
            : followTail
            ? (dark ? const Color(0xFF5BD47A) : const Color(0xFF1F9D4E))
            : (dark ? const Color(0xFFFFB74D) : const Color(0xFFD98200));
        final statusText = !recording
            ? '未开启采集'
            : followTail
            ? '实时尾随'
            : '已暂停尾随';

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                statusText,
                style: prism.AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              Text(
                '·',
                style: prism.AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: scheme.outline),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  countText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: prism.AppTextStyle.footnote
                      .of(context)
                      .copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              if (hasActiveFilters)
                prism.TextButton(
                  key: const ValueKey('debug-log-reset-filter'),
                  onPressed: onResetFilters,
                  style: prism.ButtonStyle.from(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: prism.TapTargetSize.shrinkWrap,
                    textStyle: prism.AppTextStyle.footnote.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  child: const Text('重置筛选'),
                ),
            ],
          ),
        );
      },
    );
  }
}
