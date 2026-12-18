import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/music_sources/music_source_models.dart';
import '../../../core/ui/music_action_glyphs.dart';

bool get _isDesktopSourcePlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

class MusicSourceCard extends StatelessWidget {
  const MusicSourceCard({
    super.key,
    required this.record,
    required this.enabled,
    required this.priority,
    required this.busy,
    required this.activating,
    required this.onToggle,
    required this.onDelete,
    this.onUpdate,
    this.dragIndex,
    this.canReorder = false,
    this.onPromotePrimary,
    this.showBottomDivider = false,
  }) : assert(!enabled || priority != null);

  final MusicSourceRecord record;
  final bool enabled;
  final int? priority;
  final bool busy;
  final bool activating;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  final VoidCallback? onUpdate;
  final int? dragIndex;
  final bool canReorder;
  final VoidCallback? onPromotePrimary;
  final bool showBottomDivider;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDesktop = _isDesktopSourcePlatform;
    final platforms = record.capabilities.keys
        .map((source) => source.label)
        .join(' · ');

    final row = Semantics(
      selected: enabled,
      label: enabled
          ? '${record.name}，已启用，优先级 $priority'
          : '${record.name}，未启用',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: (busy || isDesktop) ? null : () => onToggle(!enabled),
          child: Padding(
            padding: EdgeInsets.fromLTRB(enabled ? 10 : 16, 12, 16, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (activating) ...[
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (enabled && dragIndex != null) ...[
                  ReorderableDragStartListener(
                    index: dragIndex!,
                    enabled: canReorder && !busy,
                    child: MouseRegion(
                      opaque: true,
                      cursor: canReorder && !busy
                          ? SystemMouseCursors.grab
                          : SystemMouseCursors.basic,
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: Center(
                          child: Icon(
                            Icons.drag_indicator_rounded,
                            key: ValueKey('music-source-drag-${record.id}'),
                            size: 18,
                            color: scheme.outline.withValues(
                              alpha: canReorder && !busy ? 0.72 : 0.28,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ] else if (enabled)
                  const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (enabled) ...[
                            Container(
                              key: ValueKey(
                                'music-source-priority-${record.id}',
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: priority == 1
                                    ? scheme.primary.withValues(alpha: 0.14)
                                    : scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(
                                  isDesktop ? 5 : 6,
                                ),
                              ),
                              child: Text(
                                priority == 1 ? '首选' : '备用 ${priority! - 1}',
                                style: TextStyle(
                                  color: priority == 1
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  height: 1.15,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              record.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                              ),
                            ),
                          ),
                          if (record.version.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              record.version,
                              maxLines: 1,
                              style: TextStyle(
                                color: scheme.outline,
                                fontSize: 11.5,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        platforms.isEmpty ? '未通过校验' : platforms,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                      if (record.lastError != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          record.lastError!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.error,
                            fontSize: 11.5,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                prism.Switch(
                  key: ValueKey('music-source-enabled-${record.id}'),
                  value: enabled,
                  onChanged: busy ? null : onToggle,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final content = showBottomDivider
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              row,
              Divider(
                height: 1,
                thickness: 0.6,
                indent: enabled ? 44 : 16,
                endIndent: 16,
                color: scheme.outlineVariant.withValues(alpha: 0.28),
              ),
            ],
          )
        : row;

    return prism.ContextMenuArea(
      enabled: !busy,
      useRootNavigator: true,
      itemsBuilder: (_) => [
        if (onPromotePrimary != null)
          prism.PopupMenuItem(
            label: '设为首选',
            leading: const Icon(Icons.vertical_align_top_rounded, size: 18),
            executeImmediately: true,
            onPressed: onPromotePrimary,
          ),
        if (onUpdate != null)
          prism.PopupMenuItem(
            label: '检查更新',
            glyph: prism_glyphs.AppGlyphs.refresh,
            executeImmediately: true,
            onPressed: onUpdate,
          ),
        prism.PopupMenuItem(
          label: '删除',
          glyph: MusicActionGlyphs.trash,
          section: (onPromotePrimary != null || onUpdate != null)
              ? const prism.PopupMenuSection()
              : null,
          executeImmediately: true,
          onPressed: onDelete,
          danger: true,
        ),
      ],
      child: Slidable(
        key: ValueKey('music-source-${record.id}'),
        groupTag: 'music-sources',
        enabled: !busy && !isDesktop,
        endActionPane: ActionPane(
          motion: const BehindMotion(),
          extentRatio: onUpdate == null ? 0.28 : 0.52,
          children: [
            if (onUpdate != null)
              SlidableAction(
                key: const ValueKey('music-source-update-action'),
                onPressed: (_) => onUpdate!(),
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                icon: Icons.system_update_alt_rounded,
                label: '更新',
              ),
            SlidableAction(
              key: const ValueKey('music-source-delete-action'),
              onPressed: (_) => onDelete(),
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
              icon: Icons.delete_outline_rounded,
              label: '删除',
            ),
          ],
        ),
        child: content,
      ),
    );
  }
}
