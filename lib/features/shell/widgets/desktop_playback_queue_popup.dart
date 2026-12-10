import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../downloads/download_history_entry.dart';
import '../../player/player_controller.dart';

/// The desktop queue uses the same anchored PrismUI surface as the other
/// capsule actions. It stays close to the queue button and does not displace
/// the page underneath it.
class DesktopPlaybackQueuePopup extends ConsumerWidget {
  const DesktopPlaybackQueuePopup({
    super.key,
    this.maxHeight = defaultMaxHeight,
  });

  static const double preferredWidth = 392;
  static const double defaultMaxHeight = 520;

  final double maxHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vm = ref.watch(
      playerControllerProvider.select(
        (state) => (
          queue: state.queue,
          queueIndex: state.queueIndex,
          track: state.track,
          playing: state.playing,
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

    return ConstrainedBox(
      key: const ValueKey('desktop-queue-popup'),
      constraints: BoxConstraints(
        minWidth: 336,
        maxWidth: preferredWidth,
        maxHeight: maxHeight,
      ),
      child: Material(
        color: Colors.transparent,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh.withValues(alpha: 0.96),
              border: Border.all(color: scheme.outline.withValues(alpha: 0.18)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
                      IconButton(
                        key: const ValueKey('desktop-queue-clear'),
                        tooltip: '清空队列',
                        visualDensity: VisualDensity.compact,
                        onPressed: vm.queue.isEmpty
                            ? null
                            : () => unawaited(
                                _removeUpcoming(
                                  controller,
                                  vm.queue,
                                  vm.queueIndex,
                                ),
                              ),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                  Divider(
                    height: 18,
                    color: scheme.outline.withValues(alpha: 0.18),
                  ),
                  Flexible(
                    child: vm.queue.isNotEmpty
                        ? ListView.separated(
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            itemCount: vm.queue.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 4),
                            itemBuilder: (context, index) {
                              final entry = vm.queue[index];
                              final active = index == vm.queueIndex;
                              return _QueuePopupRow(
                                title: active
                                    ? vm.track?.title ?? entry.name
                                    : entry.name,
                                subtitle: active
                                    ? vm.track?.artist ?? entry.singer
                                    : entry.singer,
                                active: active,
                                playing: active && vm.playing,
                                onTap: () {
                                  Navigator.of(context).pop();
                                  unawaited(controller.playQueueItem(index));
                                },
                                onRemove: active && vm.loading
                                    ? null
                                    : () => unawaited(
                                        controller.removeQueueEntry(entry),
                                      ),
                              );
                            },
                          )
                        : vm.track == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 28),
                              child: Text(
                                '暂无播放队列',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          )
                        : _QueuePopupRow(
                            title: vm.track!.title,
                            subtitle: vm.track!.artist,
                            active: true,
                            playing: vm.playing,
                            onTap: () {},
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

  static Future<void> _removeUpcoming(
    PlayerController controller,
    List<DownloadHistoryEntry> queue,
    int currentIndex,
  ) async {
    final entries = [
      for (var index = queue.length - 1; index >= 0; index--)
        if (index != currentIndex) queue[index],
    ];
    for (final entry in entries) {
      await controller.removeQueueEntry(entry);
    }
  }
}

class _QueuePopupRow extends StatelessWidget {
  const _QueuePopupRow({
    required this.title,
    required this.subtitle,
    required this.active,
    required this.playing,
    required this.onTap,
    this.onRemove,
  });

  final String title;
  final String subtitle;
  final bool active;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return prism.Card(
      key: ValueKey('desktop-queue-row-$title'),
      isSelected: active,
      onPressed: onTap,
      radius: 12,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 14,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (subtitle.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (active)
            Icon(
              playing ? Icons.equalizer_rounded : Icons.play_arrow_rounded,
              size: 20,
              color: scheme.primary,
            )
          else if (onRemove != null)
            IconButton(
              tooltip: '从队列移除',
              visualDensity: VisualDensity.compact,
              onPressed: onRemove,
              icon: const Icon(Icons.remove_rounded, size: 18),
            ),
        ],
      ),
    );
  }
}
