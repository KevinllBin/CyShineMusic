import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/app_scrollbar.dart';
import '../../downloads/download_history_entry.dart';
import '../../player/player_controller.dart';

const double _kQueueRowGap = 4;

/// The desktop queue uses the same anchored PrismUI surface as the other
/// capsule actions. It stays close to the queue button and does not displace
/// the page underneath it.
class DesktopPlaybackQueuePopup extends ConsumerStatefulWidget {
  const DesktopPlaybackQueuePopup({
    super.key,
    this.maxHeight = defaultMaxHeight,
  });

  static const double preferredWidth = 392;
  static const double defaultMaxHeight = 520;

  final double maxHeight;

  @override
  ConsumerState<DesktopPlaybackQueuePopup> createState() =>
      _DesktopPlaybackQueuePopupState();
}

class _DesktopPlaybackQueuePopupState
    extends ConsumerState<DesktopPlaybackQueuePopup> {
  final ScrollController _scrollController = ScrollController();
  bool _scrolledToActive = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  double _rowExtentFor(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cardHeight = math.max(
      58.0,
      20.0 + (14.0 * 1.25 + 3.0 + 11.5 * 1.25) * textScale,
    );
    return cardHeight + _kQueueRowGap;
  }

  void _scheduleScrollToActive(int queueIndex, int queueLength, double extent) {
    if (_scrolledToActive || queueLength == 0) return;
    _scrolledToActive = true;
    if (queueIndex < 0 || queueIndex >= queueLength) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final itemCenter = queueIndex * extent + (extent - _kQueueRowGap) / 2;
      final targetOffset = (itemCenter - position.viewportDimension / 2).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (targetOffset > 0) {
        _scrollController.jumpTo(targetOffset);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final vm = ref.watch(
      playerControllerProvider.select(
        (state) => (
          queue: state.queue,
          queueIndex: state.queueIndex,
          track: state.track,
          loading: state.loading,
        ),
      ),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final queueCount = vm.queue.isNotEmpty
        ? vm.queue.length
        : (vm.track == null ? 0 : 1);
    final currentPosition = vm.queueIndex >= 0 && vm.queueIndex < queueCount
        ? vm.queueIndex + 1
        : (vm.queue.isEmpty && vm.track != null ? 1 : null);
    final scheme = Theme.of(context).colorScheme;
    final itemExtent = _rowExtentFor(context);
    _scheduleScrollToActive(vm.queueIndex, vm.queue.length, itemExtent);

    return ConstrainedBox(
      key: const ValueKey('desktop-queue-popup'),
      constraints: BoxConstraints(
        minWidth: 336,
        maxWidth: DesktopPlaybackQueuePopup.preferredWidth,
        maxHeight: widget.maxHeight,
      ),
      child: Material(
        color: Colors.transparent,
        child: prism.PopupGlassCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          currentPosition == null
                              ? '0/$queueCount'
                              : '$currentPosition/$queueCount',
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        prism.IconButton(
                          key: const ValueKey('desktop-queue-clear'),
                          tooltip: '清空队列',
                          style: const prism.ButtonStyle(
                            visualDensity: prism.VisualDensity.compact,
                          ),
                          onPressed: vm.queue.isEmpty && vm.track == null
                              ? null
                              : () => unawaited(controller.clearQueue()),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    ),
                    Divider(
                      height: 18,
                      color: scheme.outline.withValues(alpha: 0.18),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: vm.queue.isNotEmpty
                    ? ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: vm.queue.length * itemExtent + 12,
                        ),
                        child: AppScrollbar(
                          controller: _scrollController,
                          child: ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            itemCount: vm.queue.length,
                            itemExtent: itemExtent,
                            findChildIndexCallback: (key) {
                              final entry =
                                  (key as ValueKey<DownloadHistoryEntry>).value;
                              final index = vm.queue.indexOf(entry);
                              return index < 0 ? null : index;
                            },
                            itemBuilder: (context, index) {
                              final entry = vm.queue[index];
                              final active = index == vm.queueIndex;
                              return Padding(
                                key: ValueKey(entry),
                                padding: const EdgeInsets.only(
                                  bottom: _kQueueRowGap,
                                ),
                                child: _QueuePopupRow(
                                  rowKey: entry.id,
                                  title: active
                                      ? vm.track?.title ?? entry.name
                                      : entry.name,
                                  subtitle: active
                                      ? vm.track?.artist ?? entry.singer
                                      : entry.singer,
                                  active: active,
                                  onTap: () {
                                    Navigator.of(context).pop();
                                    unawaited(controller.playQueueItem(index));
                                  },
                                  onRemove: active && vm.loading
                                      ? null
                                      : () => unawaited(
                                          controller.removeQueueEntry(entry),
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      )
                    : vm.track == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 28,
                          ),
                          child: Text(
                            '暂无播放队列',
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: _QueuePopupRow(
                          rowKey: vm.track!.id,
                          title: vm.track!.title,
                          subtitle: vm.track!.artist,
                          active: true,
                          onTap: () {},
                          onRemove: vm.loading
                              ? null
                              : () => unawaited(
                                  controller.removeStandaloneTrack(
                                    vm.track!.id,
                                  ),
                                ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueuePopupRow extends StatefulWidget {
  const _QueuePopupRow({
    required this.rowKey,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.onRemove,
  });

  final String rowKey;
  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  State<_QueuePopupRow> createState() => _QueuePopupRowState();
}

class _QueuePopupRowState extends State<_QueuePopupRow> {
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (_hovered == hovered) return;
    setState(() => _hovered = hovered);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final rowColor = _hovered
        ? (widget.active
              ? scheme.primary.withValues(alpha: isDark ? 0.14 : 0.09)
              : (isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.05)))
        : Colors.transparent;
    return MouseRegion(
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: prism.Card(
        key: ValueKey('desktop-queue-row-${widget.rowKey}'),
        isSelected: widget.active,
        onPressed: widget.onTap,
        radius: 10,
        color: rowColor,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.active ? scheme.primary : scheme.onSurface,
                      fontSize: 14,
                      height: 1.2,
                      fontWeight: widget.active
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  if (widget.subtitle.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11.5,
                        height: 1.2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            prism.IconButton(
              key: ValueKey('desktop-queue-remove-${widget.rowKey}'),
              tooltip: '从队列移除',
              style: const prism.ButtonStyle(
                fixedSize: Size.square(34),
                minimumSize: Size.zero,
                padding: EdgeInsets.zero,
                tapTargetSize: prism.TapTargetSize.shrinkWrap,
              ),
              onPressed: widget.onRemove,
              icon: const Icon(Icons.remove_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
