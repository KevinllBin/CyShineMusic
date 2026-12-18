import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../core/services/embedded_artwork_cache.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/cover_radius.dart';
import '../../../theme/app_motion.dart';
import '../playback_history_entry.dart';

class HistoryArtwork extends StatefulWidget {
  const HistoryArtwork({
    super.key,
    required this.entry,
    required this.size,
    this.borderRadius,
    this.showPlayOverlay = false,
    this.onPlayTap,
  });

  final PlaybackHistoryEntry entry;
  final double size;
  final double? borderRadius;
  final bool showPlayOverlay;
  final VoidCallback? onPlayTap;

  @override
  State<HistoryArtwork> createState() => _HistoryArtworkState();
}

class _HistoryArtworkState extends State<HistoryArtwork> {
  Uint8List? _artworkBytes;
  EmbeddedArtworkRequest? _artworkRequest;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadEmbeddedArtwork();
  }

  @override
  void didUpdateWidget(covariant HistoryArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entry.localPath != oldWidget.entry.localPath) {
      _loadEmbeddedArtwork();
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _artworkRequest?.cancel();
    _artworkRequest = null;
    super.dispose();
  }

  void _loadEmbeddedArtwork() {
    final generation = ++_loadGeneration;
    _artworkRequest?.cancel();
    _artworkRequest = null;
    _artworkBytes = null;
    final path = widget.entry.localPath?.trim();
    if (path == null || path.isEmpty) return;

    _artworkBytes = EmbeddedArtworkCache.peek(path);
    final request = EmbeddedArtworkCache.subscribe(path);
    _artworkRequest = request;
    unawaited(
      request.future.then((bytes) {
        if (identical(_artworkRequest, request)) _artworkRequest = null;
        request.cancel();
        if (!mounted ||
            generation != _loadGeneration ||
            path != widget.entry.localPath?.trim() ||
            bytes == null ||
            bytes.isEmpty) {
          return;
        }
        setState(() => _artworkBytes = bytes);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final circular = widget.entry.type == PlaybackHistoryType.artist;
    final radius = circular
        ? widget.size / 2
        : (widget.borderRadius ?? CoverRadius.track(mobile: 10));
    final cachePx = (widget.size * 2.5).round();
    final placeholder = _HistoryArtworkPlaceholder(
      type: widget.entry.type,
      size: widget.size,
      radius: radius,
    );

    Widget artwork;
    final bytes = _artworkBytes;
    final url = CoverImageSource.normalizeUrl(
      widget.entry.coverUrl,
      size: cachePx.clamp(120, 500),
    );
    if (bytes != null && bytes.isNotEmpty) {
      artwork = Image.memory(
        bytes,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        cacheWidth: cachePx,
        cacheHeight: cachePx,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => placeholder,
      );
    } else if (url != null && url.isNotEmpty) {
      artwork = CachedNetworkImage(
        imageUrl: url,
        httpHeaders: CoverImageSource.headersFor(url),
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        memCacheWidth: cachePx,
        memCacheHeight: cachePx,
        filterQuality: FilterQuality.medium,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => placeholder,
      );
    } else {
      artwork = placeholder;
    }

    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            artwork,
            if (widget.showPlayOverlay)
              Positioned.fill(
                child: AnimatedContainer(
                  duration: AppMotion.short,
                  color: Colors.black.withValues(alpha: 0.42),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onPlayTap,
                    child: Center(
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: (widget.size * 0.52).clamp(18.0, 32.0),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (bytes != null || (url != null && url.isNotEmpty)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.2),
            width: 0.5,
          ),
        ),
        child: clipped,
      );
    }
    return clipped;
  }
}

class _HistoryArtworkPlaceholder extends StatelessWidget {
  const _HistoryArtworkPlaceholder({
    required this.type,
    required this.size,
    required this.radius,
  });

  final PlaybackHistoryType type;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (type) {
      PlaybackHistoryType.song => Icons.music_note_rounded,
      PlaybackHistoryType.album => Icons.album_rounded,
      PlaybackHistoryType.playlist => Icons.queue_music_rounded,
      PlaybackHistoryType.leaderboard => Icons.leaderboard_rounded,
      PlaybackHistoryType.artist => Icons.person_rounded,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.24),
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        size: (size * 0.44).clamp(16.0, 36.0),
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
