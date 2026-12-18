import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueListenable, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/desktop_window_service.dart';
import '../../../core/services/embedded_artwork_cache.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/cover_radius.dart';
import '../../../theme/app_motion.dart';
import '../../downloads/download_history_store.dart';
import '../../downloads/download_progress.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import 'song_actions_menu.dart';

bool get _isDesktopSongRow =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

const double _songRowCoverSize = 52;
const double _songRowMinHeight = 68;
const double _songCoverRadius = 10;

class SongRow extends ConsumerWidget {
  const SongRow({
    super.key,
    required this.entry,
    required this.artworkVersion,
    required this.playing,
    this.playingActive = false,
    required this.batchMode,
    required this.selected,
    required this.onToggleSelected,
    required this.onAddNext,
    required this.onAddToPlaylist,
    required this.onPlay,
    required this.onDelete,
    this.onDownload,
    this.playlistMode = false,
    this.batchContextMenuItemsBuilder,
  });

  final DownloadHistoryEntry entry;
  final Object? artworkVersion;
  final bool playing;
  final bool playingActive;
  final bool batchMode;
  final bool selected;
  final VoidCallback onToggleSelected;
  final VoidCallback onAddNext;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onPlay;
  final VoidCallback onDelete;
  final VoidCallback? onDownload;
  final bool playlistMode;
  final List<prism.PopupMenuItem> Function(BuildContext context)?
  batchContextMenuItemsBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final music = playlistMode ? entry.musicInfo : null;
    final task = music == null
        ? null
        : ref.watch(
            downloadProgressProvider.select(
              (value) => value.latestTaskForMusic(music.id),
            ),
          );
    final subtitle = _subtitle(entry);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final shortDuration = reduceMotion ? Duration.zero : AppMotion.short;
    final mediumDuration = reduceMotion ? Duration.zero : AppMotion.medium;
    final backgroundColor = selected
        ? scheme.primaryContainer.withValues(alpha: 0.56)
        : playing
        ? scheme.primaryContainer.withValues(alpha: 0.2)
        : Colors.transparent;
    final titleColor = selected
        ? scheme.onPrimaryContainer
        : playing
        ? scheme.primary
        : scheme.onSurface;
    final supportingColor = selected
        ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
        : playing
        ? scheme.primary.withValues(alpha: 0.86)
        : scheme.onSurfaceVariant;

    final isDesktop = _isDesktopSongRow;
    final batchItemsBuilder = batchContextMenuItemsBuilder;
    final savedPath = entry.savedPath?.trim();
    final contextMenuEnabled =
        !batchMode || (batchMode && batchItemsBuilder != null);

    return prism.ContextMenuArea(
      enabled: contextMenuEnabled,
      useRootNavigator: true,
      itemsBuilder: (menuContext) {
        if (batchMode && batchItemsBuilder != null) {
          return batchItemsBuilder(menuContext);
        }
        if (playlistMode) {
          return SongActionsMenu.playlistItems(
            onPlay: onPlay,
            onRemove: onDelete,
            onAddNext: onAddNext,
            onDownload: onDownload,
            downloadTask: task,
            downloaded: entry.savedPath?.trim().isNotEmpty == true,
          );
        }
        final submenuItems = isDesktop
            ? buildAddEntriesToPlaylistSubmenuItems(
                context: menuContext,
                ref: ref,
                entriesBuilder: () => [entry],
              )
            : const <prism.PopupMenuItem>[];
        return SongActionsMenu.localItems(
          onPlay: onPlay,
          onDelete: onDelete,
          onAddToPlaylist: onAddToPlaylist,
          onOpenInExplorer:
              defaultTargetPlatform == TargetPlatform.windows &&
                  savedPath != null &&
                  savedPath.isNotEmpty
              ? () => unawaited(DesktopWindowService.showInExplorer(savedPath))
              : null,
          addToPlaylistSubItems: submenuItems,
          onAddNext: onAddNext,
        );
      },
      child: AnimatedContainer(
        duration: shortDuration,
        curve: AppMotion.emphasized,
        constraints: const BoxConstraints(minHeight: _songRowMinHeight),
        color: backgroundColor,
        child: Material(
          color: Colors.transparent,
          child: Semantics(
            button: true,
            selected: batchMode && selected,
            hint: batchMode ? '轻触选择歌曲' : '轻触播放',
            child: InkWell(
              onTap: batchMode ? onToggleSelected : onPlay,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _SongCover(entry: entry, artworkVersion: artworkVersion),
                    SizedBox(width: isDesktop ? 12 : 10),
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          const titleHeight = 1.25;
                          const subtitleHeight = 1.2;
                          final subtitleFontSize = isDesktop ? 12.0 : 11.0;
                          const textHeightBehavior = TextHeightBehavior(
                            leadingDistribution: TextLeadingDistribution.even,
                          );
                          final titleText = Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            strutStyle: const StrutStyle(
                              fontSize: 14,
                              height: titleHeight,
                              forceStrutHeight: true,
                              leadingDistribution:
                                  TextLeadingDistribution.even,
                            ),
                            textHeightBehavior: textHeightBehavior,
                            style: TextStyle(
                              color: titleColor,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              height: titleHeight,
                              leadingDistribution:
                                  TextLeadingDistribution.even,
                              letterSpacing: 0,
                            ),
                          );
                          final subtitleText = Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            strutStyle: StrutStyle(
                              fontSize: subtitleFontSize,
                              height: subtitleHeight,
                              forceStrutHeight: true,
                              leadingDistribution:
                                  TextLeadingDistribution.even,
                            ),
                            textHeightBehavior: textHeightBehavior,
                            style: TextStyle(
                              color: supportingColor,
                              fontSize: subtitleFontSize,
                              fontWeight: isDesktop
                                  ? FontWeight.w400
                                  : FontWeight.w500,
                              height: subtitleHeight,
                              leadingDistribution:
                                  TextLeadingDistribution.even,
                            ),
                          );
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  if (playing) ...[
                                    _PlayingEqualizer(
                                      key: ValueKey('song-playing-${entry.id}'),
                                      active: playingActive,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Expanded(child: titleText),
                                ],
                              ),
                              SizedBox(height: isDesktop ? 6 : 4),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  _QualityBadge(code: entry.qualityCode),
                                  const SizedBox(width: 6),
                                  Expanded(child: subtitleText),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedSize(
                      duration: mediumDuration,
                      curve: AppMotion.emphasized,
                      alignment: Alignment.centerRight,
                      child: AnimatedSwitcher(
                        duration: mediumDuration,
                        switchInCurve: AppMotion.emphasizedDecelerate,
                        switchOutCurve: AppMotion.emphasizedAccelerate,
                        transitionBuilder: (child, animation) {
                          final offset = Tween<Offset>(
                            begin: const Offset(0.18, 0),
                            end: Offset.zero,
                          ).animate(animation);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: offset,
                              child: child,
                            ),
                          );
                        },
                        child: batchMode
                            ? SizedBox.square(
                                key: const ValueKey('song-select-action'),
                                dimension: 48,
                                child: Center(
                                  child: prism.Checkbox(
                                    value: selected,
                                    isCircle: true,
                                    onChanged: (_) => onToggleSelected(),
                                  ),
                                ),
                              )
                            : isDesktop
                            ? const SizedBox.shrink(
                                key: ValueKey('song-menu-hidden-desktop'),
                              )
                            : playlistMode
                            ? SongActionsMenu.playlist(
                                key: ValueKey('song-menu-${entry.id}'),
                                onRemove: onDelete,
                                onAddNext: onAddNext,
                                onDownload: onDownload,
                                downloadTask: task,
                                downloaded:
                                    entry.savedPath?.trim().isNotEmpty == true,
                              )
                            : SongActionsMenu.local(
                                key: ValueKey('song-menu-${entry.id}'),
                                onDelete: onDelete,
                                onAddToPlaylist: onAddToPlaylist,
                                onAddNext: onAddNext,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _subtitle(DownloadHistoryEntry entry) {
    final singer = entry.singer.trim().isEmpty ? '未知歌手' : entry.singer.trim();
    final album = entry.albumName.trim();
    return album.isEmpty ? singer : '$singer · $album';
  }
}

class _PlayingEqualizer extends StatefulWidget {
  const _PlayingEqualizer({super.key, required this.active});

  final bool active;

  @override
  State<_PlayingEqualizer> createState() => _PlayingEqualizerState();
}

class _PlayingEqualizerState extends State<_PlayingEqualizer> {
  static const _kPeriodMicros = 920000;
  static const _kInterval = Duration(milliseconds: 50); // 20 FPS

  final ValueNotifier<double> _progress = ValueNotifier<double>(0.32);
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _timer;
  int _lastMicros = 0;
  bool _motionDisabled = false;
  bool _windowVisible = DesktopWindowService.isWindowVisibleSync;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  bool _tickerModeEnabled = true;

  @override
  void initState() {
    super.initState();
    _windowVisible = DesktopWindowService.isWindowVisibleSync;
    DesktopWindowService.windowVisibleListenable.addListener(
      _handleWindowVisibilityChanged,
    );
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionDisabled = MediaQuery.disableAnimationsOf(context);
    final nextTickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(_tickerModeNotifier, nextTickerMode)) {
      _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
      _tickerModeNotifier = nextTickerMode;
      nextTickerMode.addListener(_handleTickerModeChanged);
    }
    _tickerModeEnabled = nextTickerMode.value.enabled;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _PlayingEqualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _syncAnimation();
  }

  void _handleWindowVisibilityChanged() {
    final visible = DesktopWindowService.isWindowVisibleSync;
    if (_windowVisible == visible) return;
    _windowVisible = visible;
    _syncAnimation();
  }

  void _handleTickerModeChanged() {
    final enabled = _tickerModeNotifier?.value.enabled ?? true;
    if (_tickerModeEnabled == enabled) return;
    _tickerModeEnabled = enabled;
    _syncAnimation();
  }

  void _syncAnimation() {
    final run =
        widget.active &&
        !_motionDisabled &&
        _tickerModeEnabled &&
        _windowVisible;
    if (run) {
      if (_timer == null) {
        _stopwatch.start();
        _lastMicros = _stopwatch.elapsedMicroseconds;
        _timer = Timer.periodic(_kInterval, _onStep);
      }
    } else {
      _timer?.cancel();
      _timer = null;
      _stopwatch.stop();
      if (!widget.active || _motionDisabled) {
        _progress.value = 0.32;
      }
    }
  }

  void _onStep(Timer _) {
    final now = _stopwatch.elapsedMicroseconds;
    final rawDelta = now - _lastMicros;
    _lastMicros = now;
    final step = rawDelta <= 0 || rawDelta > 200000
        ? _kInterval.inMicroseconds
        : rawDelta;
    _progress.value = (_progress.value + step / _kPeriodMicros) % 1.0;
  }

  @override
  void dispose() {
    DesktopWindowService.windowVisibleListenable.removeListener(
      _handleWindowVisibilityChanged,
    );
    _tickerModeNotifier?.removeListener(_handleTickerModeChanged);
    _timer?.cancel();
    _timer = null;
    _stopwatch.stop();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return RepaintBoundary(
      child: ExcludeSemantics(
        child: SizedBox(
          width: 14,
          height: 16,
          child: ValueListenableBuilder<double>(
            valueListenable: _progress,
            builder: (context, value, _) {
              final phase = value * math.pi * 2;
              final heights = _motionDisabled
                  ? const [7.0, 13.0, 9.0]
                  : [
                      6 + 5 * (0.5 + 0.5 * math.sin(phase)),
                      7 + 7 * (0.5 + 0.5 * math.sin(phase + 2.1)),
                      5 + 6 * (0.5 + 0.5 * math.sin(phase + 4.2)),
                    ];
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final height in heights)
                    Container(
                      width: 2.6,
                      height: height,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SongCover extends StatefulWidget {
  const _SongCover({required this.entry, required this.artworkVersion});

  final DownloadHistoryEntry entry;
  final Object? artworkVersion;

  @override
  State<_SongCover> createState() => _SongCoverState();
}

class _SongCoverState extends State<_SongCover> {
  Uint8List? _artworkBytes;
  EmbeddedArtworkRequest? _artworkRequest;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadEmbeddedArtwork();
  }

  @override
  void didUpdateWidget(covariant _SongCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entry.savedPath != oldWidget.entry.savedPath ||
        widget.artworkVersion != oldWidget.artworkVersion) {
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
    final path = widget.entry.savedPath?.trim();
    if (path == null || path.isEmpty) return;
    final version = widget.artworkVersion;
    _artworkBytes = EmbeddedArtworkCache.peek(path, version: version);
    final request = EmbeddedArtworkCache.subscribe(path, version: version);
    _artworkRequest = request;
    unawaited(
      request.future.then((bytes) {
        if (identical(_artworkRequest, request)) _artworkRequest = null;
        request.cancel();
        if (!mounted ||
            generation != _loadGeneration ||
            path != widget.entry.savedPath?.trim() ||
            version != widget.artworkVersion ||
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
    final coverRadius = CoverRadius.track(mobile: _songCoverRadius);
    final placeholder = Container(
      width: _songRowCoverSize,
      height: _songRowCoverSize,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(coverRadius),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.24),
        ),
      ),
      child: Icon(
        Icons.album_rounded,
        color: scheme.onSurfaceVariant,
        size: 22,
      ),
    );
    final url = CoverImageSource.normalizeUrl(widget.entry.picUrl, size: 300);
    final artworkBytes = _artworkBytes;
    if (artworkBytes != null && artworkBytes.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(coverRadius),
        child: Image.memory(
          artworkBytes,
          width: _songRowCoverSize,
          height: _songRowCoverSize,
          fit: BoxFit.cover,
          cacheWidth: 156,
          cacheHeight: 156,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => placeholder,
        ),
      );
    }
    if (url == null || url.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(coverRadius),
      child: CachedNetworkImage(
        imageUrl: url,
        httpHeaders: CoverImageSource.headersFor(url),
        width: _songRowCoverSize,
        height: _songRowCoverSize,
        fit: BoxFit.cover,
        memCacheWidth: 156,
        memCacheHeight: 156,
        filterQuality: FilterQuality.medium,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => placeholder,
      ),
    );
  }
}

class _QualityBadge extends StatelessWidget {
  const _QualityBadge({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final raw = code.trim();
    final normalized = raw.toLowerCase();
    final isAtmosPlus =
        normalized == 'atmos_plus' ||
        normalized == 'atmos+' ||
        normalized == 'atmosplus';
    final isAtmos = !isAtmosPlus && normalized.contains('atmos');
    final isHiRes =
        normalized.contains('hi') ||
        normalized.contains('hr') ||
        normalized.contains('master') ||
        normalized.contains('24bit');
    final isAlac = normalized == 'alac';
    final isLossless =
        normalized.contains('flac') ||
        normalized.contains('lossless') ||
        normalized.contains('sq');
    final isOtherLosslessFormat =
        normalized == 'wav' ||
        normalized == 'ape' ||
        normalized == 'aiff' ||
        normalized == 'aif' ||
        normalized == 'wv' ||
        normalized == 'dsf';

    final (label, backgroundColor, foregroundColor) = isAtmosPlus
        ? ('Atmos+', scheme.primaryContainer, scheme.onPrimaryContainer)
        : isAtmos
        ? ('Atmos', scheme.primaryContainer, scheme.onPrimaryContainer)
        : isHiRes
        ? ('Hi-Res', scheme.tertiaryContainer, scheme.onTertiaryContainer)
        : isAlac
        ? ('ALAC', scheme.secondaryContainer, scheme.onSecondaryContainer)
        : isLossless
        ? ('无损', scheme.secondaryContainer, scheme.onSecondaryContainer)
        : isOtherLosslessFormat
        ? (
            raw.toUpperCase(),
            scheme.secondaryContainer,
            scheme.onSecondaryContainer,
          )
        : (
            raw.isEmpty ? '标准' : raw.toUpperCase(),
            scheme.surfaceContainerHighest,
            scheme.onSurfaceVariant,
          );

    final isDesktop = _isDesktopSongRow;
    final badgeHeight = isDesktop ? 14.0 : 15.0;
    final badgeFontSize = isDesktop ? 9.0 : 8.5;

    return Container(
      key: const ValueKey('song-quality-badge'),
      constraints: BoxConstraints(
        minWidth: isDesktop ? 22 : 24,
        minHeight: badgeHeight,
        maxHeight: badgeHeight,
      ),
      padding: EdgeInsets.symmetric(horizontal: isDesktop ? 4.0 : 4.5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(isDesktop ? 2 : 6),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        maxLines: 1,
        textAlign: TextAlign.center,
        strutStyle: StrutStyle(
          fontSize: badgeFontSize,
          height: 1.0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        textHeightBehavior: const TextHeightBehavior(
          applyHeightToFirstAscent: false,
          applyHeightToLastDescent: false,
          leadingDistribution: TextLeadingDistribution.even,
        ),
        style: TextStyle(
          color: foregroundColor,
          fontSize: badgeFontSize,
          fontWeight: FontWeight.w600,
          height: 1.0,
          leadingDistribution: TextLeadingDistribution.even,
          letterSpacing: 0.08,
        ),
      ),
    );
  }
}
