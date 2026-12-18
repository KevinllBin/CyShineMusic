import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/cover_placeholder.dart';
import '../../../core/ui/cover_radius.dart';
import '../../../theme/app_motion.dart';
import '../../discovery/discovery_controller.dart';

/// Cap-height centered PrismUI badge showing the highest audio quality offered
/// by [music] (`Hi-Res`, `臻品`, `Atmos+`, `Atmos`, `FLAC`/`ALAC`, `320K`/`AAC`).
class DesktopQualityChip extends StatelessWidget {
  const DesktopQualityChip({super.key, required this.quality, this.source});

  final Quality quality;
  final MusicSource? source;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final (label, bg, fg) = switch (quality) {
      Quality.master => (
        '臻品',
        scheme.tertiaryContainer.withValues(alpha: isDark ? 0.56 : 0.82),
        scheme.onTertiaryContainer,
      ),
      Quality.atmosPlus => (
        'Atmos+',
        scheme.primaryContainer.withValues(alpha: isDark ? 0.64 : 0.88),
        scheme.onPrimaryContainer,
      ),
      Quality.atmos => (
        'Atmos',
        scheme.primaryContainer.withValues(alpha: isDark ? 0.52 : 0.78),
        scheme.onPrimaryContainer,
      ),
      Quality.hires || Quality.flac24bit => (
        'Hi-Res',
        scheme.tertiary.withValues(alpha: isDark ? 0.24 : 0.14),
        isDark ? scheme.tertiary : scheme.onTertiaryContainer,
      ),
      Quality.flac || Quality.wav || Quality.ape => (
        source == MusicSource.am ? 'ALAC' : 'FLAC',
        scheme.primary.withValues(alpha: isDark ? 0.20 : 0.11),
        scheme.primary,
      ),
      Quality.k320 => (
        source == MusicSource.am ? 'AAC' : '320K',
        scheme.surfaceContainerHighest.withValues(alpha: isDark ? 0.65 : 0.9),
        scheme.onSurfaceVariant,
      ),
      Quality.k192 ||
      Quality.k128 => ('', Colors.transparent, Colors.transparent),
    };
    if (label.isEmpty) return const SizedBox.shrink();
    return prism.TonalChip(
      label: label,
      color: bg,
      foregroundColor: fg,
      shape: prism.AppShape.all(3),
    );
  }
}

/// Online track cover for desktop search views with automatic lazy fallback via
/// [onlineTrackCoverProvider] and optional hover single-click play overlay.
class DesktopSearchTrackCover extends ConsumerStatefulWidget {
  const DesktopSearchTrackCover({
    super.key,
    required this.music,
    this.size = 42,
    this.borderRadius,
    this.showPlayOverlay = false,
    this.onPlayTap,
  });

  final MusicInfo music;
  final double size;
  final double? borderRadius;
  final bool showPlayOverlay;
  final VoidCallback? onPlayTap;

  @override
  ConsumerState<DesktopSearchTrackCover> createState() =>
      _DesktopSearchTrackCoverState();
}

class _DesktopSearchTrackCoverState
    extends ConsumerState<DesktopSearchTrackCover> {
  late bool _fallbackRequested = _embeddedCover.isEmpty;

  String get _embeddedCover => widget.music.meta.picUrl?.trim() ?? '';

  @override
  void didUpdateWidget(covariant DesktopSearchTrackCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.music.id != widget.music.id ||
        oldWidget.music.source != widget.music.source) {
      _fallbackRequested = _embeddedCover.isEmpty;
    }
  }

  void _requestFallback() {
    if (_fallbackRequested || !mounted) return;
    setState(() => _fallbackRequested = true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = widget.borderRadius ?? CoverRadius.desktopTrack;
    final fallbackAsync = _fallbackRequested
        ? ref.watch(onlineTrackCoverProvider(OnlineTrackCoverKey(widget.music)))
        : null;
    final resolved = fallbackAsync?.asData?.value?.trim() ?? '';
    final rawUrl = resolved.isNotEmpty ? resolved : _embeddedCover;
    final targetPx = (widget.size * 2.5).round().clamp(120, 360);
    final normalizedUrl = CoverImageSource.normalizeUrl(rawUrl, size: targetPx);
    final loading = fallbackAsync?.isLoading ?? false;

    Widget fallbackBox() => Container(
      width: widget.size,
      height: widget.size,
      color: scheme.secondaryContainer.withValues(alpha: 0.72),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: (widget.size * 0.44).clamp(15, 34),
        color: scheme.onSecondaryContainer,
      ),
    );

    final Widget image;
    if (normalizedUrl == null || normalizedUrl.isEmpty) {
      image = loading ? const CoverLoadingSkeleton() : fallbackBox();
    } else {
      image = CachedNetworkImage(
        imageUrl: normalizedUrl,
        httpHeaders: CoverImageSource.headersFor(normalizedUrl),
        width: widget.size,
        height: widget.size,
        memCacheWidth: targetPx,
        memCacheHeight: targetPx,
        fit: BoxFit.cover,
        placeholder: (_, _) => const CoverLoadingSkeleton(),
        errorWidget: (_, _, _) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _requestFallback(),
          );
          return fallbackBox();
        },
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (widget.onPlayTap != null)
              AnimatedOpacity(
                opacity: widget.showPlayOverlay ? 1 : 0,
                duration: AppMotion.short,
                child: IgnorePointer(
                  ignoring: !widget.showPlayOverlay,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onPlayTap,
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.48),
                      child: Center(
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: (widget.size * 0.54).clamp(18, 32),
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shared inline notice banner for partial platform errors in desktop search.
class DesktopSearchNoticeBanner extends StatelessWidget {
  const DesktopSearchNoticeBanner({
    super.key,
    required this.notices,
    required this.onRetry,
  });

  final List<String> notices;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (notices.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return prism.Card(
      inert: true,
      child: prism.ListRow(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minHeight: 44,
        minVerticalPadding: 8,
        horizontalTitleGap: 10,
        leading: const Icon(Icons.info_outline_rounded, size: 18),
        title: Text(
          notices.join('；'),
          style: prism.AppTextStyle.footnote
              .of(context)
              .copyWith(color: scheme.onSurfaceVariant),
        ),
        trailing: TextButton(
          onPressed: onRetry,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('重试'),
        ),
      ),
    );
  }
}
