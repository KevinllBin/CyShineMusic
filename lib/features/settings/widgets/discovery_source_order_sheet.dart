import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../search/widgets/platform_identity.dart';
import 'settings_sheet.dart';

bool get _isDesktopDiscoveryOrderSheet =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

Future<void> showDiscoverySourceOrderSheet(
  BuildContext context, {
  required List<MusicSource> order,
  required Future<void> Function(List<MusicSource>) onChanged,
}) {
  return showSettingsSheet<void>(
    context: context,
    showDragHandle: true,
    heightFraction: 0.68,
    maxHeight: 560,
    detents: _isDesktopDiscoveryOrderSheet ? null : const [0.5, 2 / 3, 0.9],
    builder: (context) =>
        _DiscoverySourceOrderSheet(initialOrder: order, onChanged: onChanged),
  );
}

class _DiscoverySourceOrderSheet extends StatefulWidget {
  const _DiscoverySourceOrderSheet({
    required this.initialOrder,
    required this.onChanged,
  });

  final List<MusicSource> initialOrder;
  final Future<void> Function(List<MusicSource>) onChanged;

  @override
  State<_DiscoverySourceOrderSheet> createState() =>
      _DiscoverySourceOrderSheetState();
}

class _DiscoverySourceOrderSheetState
    extends State<_DiscoverySourceOrderSheet> {
  late final List<MusicSource> _order = List<MusicSource>.of(
    widget.initialOrder,
  );

  void _reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _order.length ||
        newIndex < 0 ||
        newIndex >= _order.length ||
        oldIndex == newIndex) {
      return;
    }
    setState(() {
      final source = _order.removeAt(oldIndex);
      _order.insert(newIndex, source);
    });
    unawaited(widget.onChanged(List<MusicSource>.unmodifiable(_order)));
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = _isDesktopDiscoveryOrderSheet;
    final scheme = Theme.of(context).colorScheme;
    final cardColor = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );

    return SettingsSheetLayout(
      title: '发现页平台顺序',
      subtitle: '拖拽调整顺序，首位将作为默认平台',
      body: Column(
        children: [
          Divider(
            height: 1,
            thickness: 0.6,
            color: scheme.outlineVariant.withValues(alpha: 0.28),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: PrimaryScrollController.maybeOf(context),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Container(
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(isDesktop ? 10 : 18),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(
                      alpha: isDesktop ? 0.28 : 0.22,
                    ),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: ReorderableListView.builder(
                  key: const ValueKey('discovery-source-order-list'),
                  primary: false,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _order.length,
                  onReorderItem: _reorder,
                  proxyDecorator: (child, index, animation) {
                    return Material(
                      color: cardColor,
                      elevation: 6,
                      shadowColor: scheme.shadow.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(isDesktop ? 8 : 14),
                      clipBehavior: Clip.antiAlias,
                      child: child,
                    );
                  },
                  itemBuilder: (context, index) {
                    final source = _order[index];
                    return _DiscoverySourceOrderRow(
                      key: ValueKey(source.code),
                      source: source,
                      index: index,
                      isDesktop: isDesktop,
                      showBottomDivider: index != _order.length - 1,
                      onMakeDefault: index > 0 ? () => _reorder(index, 0) : null,
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        prism.FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }
}

class _DiscoverySourceOrderRow extends StatelessWidget {
  const _DiscoverySourceOrderRow({
    super.key,
    required this.source,
    required this.index,
    required this.isDesktop,
    required this.showBottomDivider,
    this.onMakeDefault,
  });

  final MusicSource source;
  final int index;
  final bool isDesktop;
  final bool showBottomDivider;
  final VoidCallback? onMakeDefault;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isPrimary = index == 0;

    final row = Padding(
      padding: const EdgeInsets.fromLTRB(10, 11, 16, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ReorderableDragStartListener(
            index: index,
            child: MouseRegion(
              opaque: true,
              cursor: SystemMouseCursors.grab,
              child: SizedBox(
                width: 28,
                height: 28,
                child: Center(
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    key: ValueKey('discovery-order-drag-${source.code}'),
                    size: 18,
                    color: scheme.outline.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            key: ValueKey('discovery-order-rank-${source.code}'),
            constraints: const BoxConstraints(minWidth: 28),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isPrimary
                  ? scheme.primary.withValues(alpha: 0.14)
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(isDesktop ? 5 : 6),
            ),
            child: Text(
              isPrimary ? '默认' : '${index + 1}',
              style: TextStyle(
                color: isPrimary ? scheme.primary : scheme.onSurfaceVariant,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox.square(
            dimension: 20,
            child: FittedBox(child: MusicPlatformIcon(source: source)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              source.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 14.5,
                fontWeight: isPrimary ? FontWeight.w600 : FontWeight.w500,
                height: 1.25,
              ),
            ),
          ),
        ],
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
                indent: 44,
                endIndent: 16,
                color: scheme.outlineVariant.withValues(alpha: 0.28),
              ),
            ],
          )
        : row;

    return prism.ContextMenuArea(
      enabled: onMakeDefault != null,
      useRootNavigator: true,
      itemsBuilder: (_) => [
        if (onMakeDefault != null)
          prism.PopupMenuItem(
            label: '设为默认',
            leading: const Icon(Icons.vertical_align_top_rounded, size: 18),
            executeImmediately: true,
            onPressed: onMakeDefault,
          ),
      ],
      child: content,
    );
  }
}
