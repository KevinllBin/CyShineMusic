import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/tagger.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../theme/app_motion.dart';
import '../../downloads/download_history_store.dart';
import '../player_controller.dart';
import 'player_palette.dart';

const _queueEntryHeight = 66.0;
const _queueEntrySpacing = 6.0;
const _queueEntryRadius = 18.0;
const _queueItemExtent = _queueEntryHeight + _queueEntrySpacing;
const _queueListTopPadding = 12.0;

class PlaybackQueueButton extends StatelessWidget {
  const PlaybackQueueButton({
    super.key,
    this.color,
    required this.count,
    required this.enabled,
    required this.onPressed,
  });

  final int count;
  final Color? color;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? (this.color ?? playerInk(context))
        : playerMuted(context);
    return IconButton(
      tooltip: count > 0 ? '播放列表，共 $count 首' : '播放列表',
      onPressed: enabled ? onPressed : null,
      style: IconButton.styleFrom(fixedSize: const Size.square(48)),
      icon: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 30,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Align(
                alignment: Alignment.center,
                child: Icon(Icons.queue_music_rounded, color: color, size: 27),
              ),
              if (enabled && count > 0)
                Positioned(
                  top: -3,
                  right: -4,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 16,
                      minHeight: 16,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: playerSurface(context).withValues(alpha: 0.92),
                        width: 1.5,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      style: TextStyle(
                        color: playerSurface(context),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w600,
                        height: 1,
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

Future<void> showPlaybackQueueSheet(BuildContext context) {
  return showAppSheet<void>(
    context: context,
    detents: const [0.72, 0.92],
    maxHeight: 1000,
    floating: false,
    builder: (_) => const _PlaybackQueueSheet(),
  );
}

class _PlaybackQueueSheet extends ConsumerWidget {
  const _PlaybackQueueSheet();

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
          mode: state.playbackMode,
        ),
      ),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final track = vm.track;
    final count = vm.queue.isNotEmpty
        ? vm.queue.length
        : (track == null ? 0 : 1);
    final currentPosition = vm.queueIndex >= 0 && vm.queueIndex < count
        ? vm.queueIndex + 1
        : (vm.queue.isEmpty && track != null ? 1 : null);
    final countLabel = currentPosition == null
        ? '$count 首'
        : '$currentPosition / $count 首';
    return AppSheetLayout(
      title: '播放列表',
      subtitle: '$countLabel · ${vm.mode.label}${count > 0 ? ' · 左滑可移除' : ''}',
      body: vm.queue.isNotEmpty
          ? _PlaybackQueueList(
              queue: vm.queue,
              queueIndex: vm.queueIndex,
              track: track,
              playing: vm.playing,
              loading: vm.loading,
              onSelect: controller.playQueueItem,
              onRemove: controller.removeQueueEntry,
            )
          : track == null
          ? const _PlaybackQueueEmpty()
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                _PlaybackQueueSwipeRow(
                  key: ValueKey(track.id),
                  onRemove: vm.loading
                      ? null
                      : () => controller.removeStandaloneTrack(track.id),
                  child: _PlaybackQueueCurrentTrackTile(
                    track: track,
                    playing: vm.playing,
                  ),
                ),
              ],
            ),
    );
  }
}

class _PlaybackQueueList extends StatefulWidget {
  const _PlaybackQueueList({
    required this.queue,
    required this.queueIndex,
    required this.track,
    required this.playing,
    required this.loading,
    required this.onSelect,
    required this.onRemove,
  });

  final List<DownloadHistoryEntry> queue;
  final int queueIndex;
  final PlayerTrack? track;
  final bool playing;
  final bool loading;
  final ValueChanged<int> onSelect;
  final ValueChanged<DownloadHistoryEntry> onRemove;

  @override
  State<_PlaybackQueueList> createState() => _PlaybackQueueListState();
}

class _PlaybackQueueListState extends State<_PlaybackQueueList> {
  ScrollController? _scrollController;
  bool _ownsController = false;

  @override
  void dispose() {
    if (_ownsController) _scrollController?.dispose();
    super.dispose();
  }

  double _initialScrollOffset(double viewportHeight) {
    final currentIndex =
        widget.queueIndex >= 0 && widget.queueIndex < widget.queue.length
        ? widget.queueIndex
        : 0;
    final currentItemCenter =
        _queueListTopPadding +
        currentIndex * _queueItemExtent +
        _queueEntryHeight / 2;
    return math.max(0, currentItemCenter - viewportHeight / 2);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_scrollController == null) {
          final inherited = PrimaryScrollController.maybeOf(context);
          _ownsController = inherited == null;
          _scrollController = inherited ?? ScrollController();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final controller = _scrollController;
            if (!mounted || controller == null || !controller.hasClients) {
              return;
            }
            controller.jumpTo(
              _initialScrollOffset(
                constraints.maxHeight,
              ).clamp(0.0, controller.position.maxScrollExtent),
            );
          });
        }
        return SlidableAutoCloseBehavior(
          child: ListView.builder(
            key: const ValueKey('playback-queue-list'),
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(
              14,
              _queueListTopPadding,
              14,
              18,
            ),
            itemCount: widget.queue.length,
            itemExtent: _queueItemExtent,
            findChildIndexCallback: (key) {
              final entry = (key as ValueKey<DownloadHistoryEntry>).value;
              final index = widget.queue.indexOf(entry);
              return index < 0 ? null : index;
            },
            itemBuilder: (context, index) {
              final entry = widget.queue[index];
              final active = index == widget.queueIndex;
              return Padding(
                key: ValueKey(entry),
                padding: const EdgeInsets.only(bottom: _queueEntrySpacing),
                child: _PlaybackQueueSwipeRow(
                  onRemove: active && widget.loading
                      ? null
                      : () => widget.onRemove(entry),
                  child: _PlaybackQueueEntryTile(
                    key: ValueKey('playback-queue-entry-$index'),
                    entry: entry,
                    active: active,
                    playing: active && widget.playing,
                    currentTrack: active ? widget.track : null,
                    onTap: () => widget.onSelect(index),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _PlaybackQueueSwipeRow extends StatelessWidget {
  const _PlaybackQueueSwipeRow({super.key, this.onRemove, required this.child});

  final VoidCallback? onRemove;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final onRemove = this.onRemove;
    if (onRemove == null) return child;
    final scheme = prism.Theme.of(context).colorScheme;
    return Semantics(
      customSemanticsActions: {
        const CustomSemanticsAction(label: '从播放列表移除'): onRemove,
      },
      child: ClipRSuperellipse(
        borderRadius: const BorderRadius.all(
          Radius.circular(_queueEntryRadius),
        ),
        child: Slidable(
          groupTag: 'playback-queue',
          endActionPane: ActionPane(
            motion: const BehindMotion(),
            extentRatio: 0.26,
            children: [
              SlidableAction(
                onPressed: (_) => onRemove(),
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
                icon: Icons.remove_circle_outline_rounded,
                label: '移除',
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class _PlaybackQueueEntryTile extends StatelessWidget {
  const _PlaybackQueueEntryTile({
    super.key,
    required this.entry,
    required this.active,
    required this.playing,
    required this.currentTrack,
    required this.onTap,
  });

  final DownloadHistoryEntry entry;
  final bool active;
  final bool playing;
  final PlayerTrack? currentTrack;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = active ? currentTrack?.title ?? entry.name : entry.name;
    final artist = active ? currentTrack?.artist ?? entry.singer : entry.singer;
    final album = active
        ? currentTrack?.album ?? entry.albumName
        : entry.albumName;
    final subtitle = [
      artist.trim().isEmpty ? '未知歌手' : artist.trim(),
      if (album.trim().isNotEmpty) album.trim(),
    ].join(' · ');

    return prism.Card(
      radius: _queueEntryRadius,
      isSelected: active,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
        child: Row(
          children: [
            _QueueArtwork(
              path: entry.savedPath,
              url: entry.picUrl,
              bytes: active ? currentTrack?.coverBytes : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active
                          ? prism.Theme.of(context).colorScheme.onSurface
                          : prism.Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.86),
                      fontSize: 14.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: prism.Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (active)
              _PlaybackStateIcon(playing: playing)
            else
              Text(
                entry.qualityCode.toUpperCase(),
                style: TextStyle(
                  color: prism.Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackQueueCurrentTrackTile extends StatelessWidget {
  const _PlaybackQueueCurrentTrackTile({
    required this.track,
    required this.playing,
  });

  final PlayerTrack track;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      track.artist,
      if (track.album.trim().isNotEmpty) track.album.trim(),
    ].join(' · ');
    return prism.Card(
      radius: _queueEntryRadius,
      inert: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
      child: Row(
        children: [
          _QueueArtwork(
            path: track.localPath,
            url: track.coverUrl,
            bytes: track.coverBytes,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: prism.Theme.of(context).colorScheme.onSurface,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: prism.Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          _PlaybackStateIcon(playing: playing),
        ],
      ),
    );
  }
}

class _PlaybackStateIcon extends StatefulWidget {
  const _PlaybackStateIcon({required this.playing});

  final bool playing;

  @override
  State<_PlaybackStateIcon> createState() => _PlaybackStateIconState();
}

class _PlaybackStateIconState extends State<_PlaybackStateIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animationsDisabled = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animationsDisabled = MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PlaybackStateIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing != oldWidget.playing) _syncAnimation();
  }

  void _syncAnimation() {
    if (widget.playing && !_animationsDisabled) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 24,
      child: AnimatedSwitcher(
        duration: _animationsDisabled ? Duration.zero : AppMotion.short,
        child: widget.playing
            ? _AnimatedPlayingBars(
                key: const ValueKey('playing-bars'),
                animation: _controller,
                animate: !_animationsDisabled,
              )
            : Icon(
                Icons.play_arrow_rounded,
                key: ValueKey('play-arrow'),
                color: prism.Theme.of(context).colorScheme.onSurface,
                size: 24,
              ),
      ),
    );
  }
}

class _AnimatedPlayingBars extends AnimatedWidget {
  const _AnimatedPlayingBars({
    super.key,
    required Animation<double> animation,
    required this.animate,
  }) : super(listenable: animation);

  final bool animate;

  @override
  Widget build(BuildContext context) {
    final progress = (listenable as Animation<double>).value;
    const barHeights = [12.0, 19.0, 15.0, 20.0, 11.0];

    return RepaintBoundary(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: List.generate(barHeights.length, (index) {
          final wave = animate
              ? (math.sin((progress * math.pi * 2) + (index * 1.18)) + 1) / 2
              : 0.55;
          final scaleY = 0.32 + (wave * 0.68);
          return Padding(
            padding: EdgeInsets.only(
              right: index == barHeights.length - 1 ? 0 : 1.5,
            ),
            child: Transform.scale(
              alignment: Alignment.bottomCenter,
              scaleY: scaleY,
              child: Container(
                width: 2.6,
                height: barHeights[index],
                decoration: BoxDecoration(
                  color: prism.Theme.of(context).colorScheme.onSurface,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _QueueArtwork extends StatefulWidget {
  const _QueueArtwork({this.path, this.url, this.bytes});

  final String? path;
  final String? url;
  final Uint8List? bytes;

  @override
  State<_QueueArtwork> createState() => _QueueArtworkState();
}

class _QueueArtworkState extends State<_QueueArtwork> {
  // Process-wide LRU of embedded artwork reads plus inflight de-dup. Static
  // on purpose: the cache must survive sheet rebuilds and there must be
  // exactly one copy in the app.
  static const _maxArtworkCacheEntries = 36;
  static final Map<String, Uint8List?> _artworkCache = {};
  static final Map<String, Future<Uint8List?>> _inflightArtworkReads = {};

  Uint8List? _embeddedBytes;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _rememberDirectArtwork();
    _resolveEmbeddedArtwork();
  }

  @override
  void didUpdateWidget(covariant _QueueArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rememberDirectArtwork();
    if (_hasBytes(widget.bytes)) {
      _loadGeneration++;
      _embeddedBytes = null;
      return;
    }
    if (widget.path != oldWidget.path || _hasBytes(oldWidget.bytes)) {
      _resolveEmbeddedArtwork();
    }
  }

  void _rememberDirectArtwork() {
    final path = _normalizedPath(widget.path);
    final bytes = widget.bytes;
    if (path == null || !_hasBytes(bytes)) return;
    _cacheArtwork(path, bytes);
  }

  void _resolveEmbeddedArtwork() {
    final generation = ++_loadGeneration;
    final path = _normalizedPath(widget.path);
    if (_hasBytes(widget.bytes) || path == null) {
      _embeddedBytes = null;
      return;
    }

    if (_artworkCache.containsKey(path)) {
      final cached = _artworkCache.remove(path);
      _artworkCache[path] = cached;
      _embeddedBytes = cached;
      return;
    }

    _embeddedBytes = null;
    unawaited(
      _loadArtwork(path).then((bytes) {
        if (!mounted ||
            generation != _loadGeneration ||
            path != _normalizedPath(widget.path) ||
            _hasBytes(widget.bytes)) {
          return;
        }
        setState(() => _embeddedBytes = bytes);
      }),
    );
  }

  static Future<Uint8List?> _loadArtwork(String path) {
    if (_artworkCache.containsKey(path)) {
      final cached = _artworkCache.remove(path);
      _artworkCache[path] = cached;
      return Future<Uint8List?>.value(cached);
    }
    final inflight = _inflightArtworkReads[path];
    if (inflight != null) return inflight;

    final future = _readArtwork(path);
    _inflightArtworkReads[path] = future;
    unawaited(
      future
          .then((bytes) {
            _cacheArtwork(path, bytes);
          })
          .whenComplete(() {
            _inflightArtworkReads.remove(path);
          }),
    );
    return future;
  }

  static Future<Uint8List?> _readArtwork(String path) async {
    try {
      final bytes = (await Tagger.readEmbeddedTags(
        path,
        includeLyrics: false,
      ))?.artworkBytes;
      return _hasBytes(bytes) ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  static void _cacheArtwork(String path, Uint8List? bytes) {
    _artworkCache.remove(path);
    _artworkCache[path] = bytes;
    while (_artworkCache.length > _maxArtworkCacheEntries) {
      _artworkCache.remove(_artworkCache.keys.first);
    }
  }

  static String? _normalizedPath(String? path) {
    final trimmed = path?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static bool _hasBytes(Uint8List? bytes) => bytes != null && bytes.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      key: const ValueKey('queue-artwork-placeholder'),
      width: 50,
      height: 50,
      decoration: BoxDecoration(
        color: prism.Theme.of(
          context,
        ).colorScheme.onSurface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        color: prism.Theme.of(
          context,
        ).colorScheme.onSurface.withValues(alpha: 0.42),
        size: 22,
      ),
    );
    final resolvedBytes = _hasBytes(widget.bytes)
        ? widget.bytes
        : _embeddedBytes;
    final Widget artwork;
    if (_hasBytes(resolvedBytes)) {
      artwork = ClipRRect(
        key: ValueKey(
          'queue-artwork-memory:${_normalizedPath(widget.path) ?? identityHashCode(resolvedBytes)}',
        ),
        borderRadius: BorderRadius.circular(13),
        child: Image.memory(
          resolvedBytes!,
          width: 50,
          height: 50,
          fit: BoxFit.cover,
          cacheWidth: 150,
          cacheHeight: 150,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    } else {
      final normalized = CoverImageSource.normalizeUrl(widget.url, size: 180);
      artwork = normalized == null || normalized.isEmpty
          ? placeholder
          : ClipRRect(
              key: ValueKey('queue-artwork-network:$normalized'),
              borderRadius: BorderRadius.circular(13),
              child: CachedNetworkImage(
                imageUrl: normalized,
                httpHeaders: CoverImageSource.headersFor(normalized),
                width: 50,
                height: 50,
                fit: BoxFit.cover,
                memCacheWidth: 150,
                memCacheHeight: 150,
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
            );
    }
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.short,
      switchInCurve: AppMotion.emphasizedDecelerate,
      switchOutCurve: AppMotion.emphasizedAccelerate,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: artwork,
    );
  }
}

class _PlaybackQueueEmpty extends StatelessWidget {
  const _PlaybackQueueEmpty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        '当前没有可显示的播放列表',
        style: TextStyle(
          color: prism.Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
