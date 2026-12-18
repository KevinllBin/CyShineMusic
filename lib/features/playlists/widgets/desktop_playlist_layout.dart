import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/desktop_window_service.dart';
import '../../../core/ui/app_refresh_indicator.dart';
import '../../../core/ui/app_scrollbar.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../../theme/app_theme.dart';
import '../../shell/widgets/desktop_title_bar.dart';
import 'desktop_playlist_track_row.dart';
import 'immersive_playlist_chrome.dart';

bool get isDesktopPlaylistDetailPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

const double _kTopBarHeight = 52;
const double _kCaptionClearance = DesktopTitleBar.windowControlsWidth + 10;
const double _kHeroCollapseStart = 120;
const double _kHeroCollapseEnd = 210;

/// Scheme A desktop detail scaffold:
/// - Immersive pinned top bar starting at `y = 0` that blends seamlessly into
///   the Hero gradient behind Windows caption buttons, supports window drag and
///   double-click maximize, and fades in a compact play button + title on scroll.
/// - Full-width Hero banner tinted with [PlaylistArtworkTheme]'s dynamic color
///   scheme, using native Material 3 buttons while syncing [prism.Theme] for
///   Prism list/search/checkbox primitives.
/// - Pinned toolbar with [prism.SearchField], native inline batch controls, and
///   aligned multi-column table header (`# | 标题 | 专辑 | 时长`).
class DesktopPlaylistHeroScaffold extends StatefulWidget {
  const DesktopPlaylistHeroScaffold({
    super.key,
    this.scrollController,
    required this.title,
    required this.kindLabel,
    required this.metadata,
    required this.tracksHeading,
    required this.bodySlivers,
    this.scrollStorageKey,
    this.artworkProvider,
    this.artworkLoading = false,
    this.artworkHeroTag,
    this.description,
    this.descriptionLoading = false,
    this.onRefresh,
    this.onBack,
    this.playLabel = '播放全部',
    this.onPlayAll,
    this.showFavorite = false,
    this.favorited = false,
    this.favoriteLabel = '收藏歌单',
    this.favoriteBusy = false,
    this.onFavorite,
    this.extraHeroActions = const [],
    this.batchMode = false,
    this.batchBusy = false,
    this.selectedCount = 0,
    this.allSelected = false,
    this.onToggleBatch,
    this.onToggleSelectAll,
    this.batchActions = const [],
    this.searchController,
    this.searchFocusNode,
    this.searchHint = '搜索',
    this.onSearchChanged,
    this.onClearSearch,
    this.showTableHeader = true,
    this.showDurationColumn = true,
    this.headerNotice,
  });

  final ScrollController? scrollController;
  final Key? scrollStorageKey;
  final String title;
  final String kindLabel;
  final String metadata;
  final String tracksHeading;
  final ImageProvider<Object>? artworkProvider;
  final bool artworkLoading;
  final Object? artworkHeroTag;
  final String? description;
  final bool descriptionLoading;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onBack;
  final String playLabel;
  final VoidCallback? onPlayAll;
  final bool showFavorite;
  final bool favorited;
  final String favoriteLabel;
  final bool favoriteBusy;
  final VoidCallback? onFavorite;
  final List<Widget> extraHeroActions;
  final bool batchMode;
  final bool batchBusy;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback? onToggleBatch;
  final VoidCallback? onToggleSelectAll;
  final List<Widget> batchActions;
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final String searchHint;
  final ValueChanged<String>? onSearchChanged;
  final VoidCallback? onClearSearch;
  final bool showTableHeader;
  final bool showDurationColumn;
  final Widget? headerNotice;
  final List<Widget> bodySlivers;

  @override
  State<DesktopPlaylistHeroScaffold> createState() =>
      _DesktopPlaylistHeroScaffoldState();
}

class _DesktopPlaylistHeroScaffoldState
    extends State<DesktopPlaylistHeroScaffold> {
  final ValueNotifier<double> _collapseProgress = ValueNotifier<double>(0);
  ScrollController? _ownedScrollController;

  ScrollController get _effectiveController =>
      widget.scrollController ?? (_ownedScrollController ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _effectiveController.addListener(_syncScrollProgress);
  }

  @override
  void didUpdateWidget(covariant DesktopPlaylistHeroScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      final oldController =
          oldWidget.scrollController ?? _ownedScrollController;
      oldController?.removeListener(_syncScrollProgress);
      if (widget.scrollController != null) {
        _ownedScrollController?.dispose();
        _ownedScrollController = null;
      }
      _effectiveController.addListener(_syncScrollProgress);
      _syncScrollProgress();
    }
  }

  @override
  void dispose() {
    _effectiveController.removeListener(_syncScrollProgress);
    _ownedScrollController?.dispose();
    _collapseProgress.dispose();
    super.dispose();
  }

  void _syncScrollProgress() {
    final controller = _effectiveController;
    if (!controller.hasClients) return;
    final offset = controller.offset;
    final next =
        ((offset - _kHeroCollapseStart) /
                (_kHeroCollapseEnd - _kHeroCollapseStart))
            .clamp(0.0, 1.0);
    if ((next - _collapseProgress.value).abs() > 0.005) {
      _collapseProgress.value = next;
    }
  }

  void _handleBack(BuildContext context) {
    if (widget.onBack != null) {
      widget.onBack!();
      return;
    }
    if (context.canPop()) {
      context.pop();
      return;
    }
    final uri = GoRouterState.of(context).uri;
    context.go(
      uri.path.startsWith('/discover/')
          ? '/'
          : uri.queryParameters['from'] == 'manage'
          ? '/playlists'
          : '/songs',
    );
  }

  Color _heroTopColor(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    return Color.alphaBlend(
      scheme.primary.withValues(alpha: isDark ? 0.24 : 0.16),
      scheme.surface,
    );
  }

  Color _heroMidColor(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    return Color.alphaBlend(
      scheme.primary.withValues(alpha: isDark ? 0.10 : 0.07),
      scheme.surface,
    );
  }

  prism.ThemeData _syncedPrismTheme(ColorScheme scheme) {
    return prism.ThemeData(
      colorScheme: prism.ColorScheme(
        brightness: scheme.brightness,
        primary: scheme.primary,
        onPrimary: scheme.onPrimary,
        primaryContainer: scheme.primaryContainer,
        onPrimaryContainer: scheme.onPrimaryContainer,
        secondary: scheme.secondary,
        onSecondary: scheme.onSecondary,
        secondaryContainer: scheme.secondaryContainer,
        onSecondaryContainer: scheme.onSecondaryContainer,
        tertiary: scheme.tertiary,
        onTertiary: scheme.onTertiary,
        tertiaryContainer: scheme.tertiaryContainer,
        onTertiaryContainer: scheme.onTertiaryContainer,
        error: scheme.error,
        onError: scheme.onError,
        surface: scheme.surface,
        onSurface: scheme.onSurface,
        surfaceBright: scheme.surfaceBright,
        surfaceContainerLowest: scheme.surfaceContainerLowest,
        surfaceContainerLow: scheme.surfaceContainerLow,
        surfaceContainer: scheme.surfaceContainer,
        surfaceContainerHigh: scheme.surfaceContainerHigh,
        surfaceContainerHighest: scheme.surfaceContainerHighest,
        onSurfaceVariant: scheme.onSurfaceVariant,
        outline: scheme.outline,
        outlineVariant: scheme.outlineVariant,
        shadow: scheme.shadow,
        scrim: scheme.scrim,
      ),
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      fontFamilyFallback: AppTheme.fontFallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final heroTop = _heroTopColor(scheme);
    final heroMid = _heroMidColor(scheme);
    final showAlbum =
        MediaQuery.sizeOf(context).width >=
        DesktopPlaylistTableMetrics.albumBreakpoint;
    final toolbarHeight = widget.showTableHeader ? 90.0 : 54.0;
    final controller = _effectiveController;

    final scrollView = CustomScrollView(
      key: widget.scrollStorageKey,
      controller: controller,
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _PinnedHeaderDelegate(
            extent: _kTopBarHeight,
            child: ValueListenableBuilder<double>(
              valueListenable: _collapseProgress,
              builder: (context, progress, _) => _DesktopTopBar(
                progress: progress,
                title: widget.title,
                heroTopColor: heroTop,
                onBack: () => _handleBack(context),
                onPlayAll: widget.onPlayAll,
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: _DesktopHeroBanner(
            heroTopColor: heroTop,
            heroMidColor: heroMid,
            title: widget.title,
            kindLabel: widget.kindLabel,
            metadata: widget.metadata,
            description: widget.description,
            descriptionLoading: widget.descriptionLoading,
            artworkProvider: widget.artworkProvider,
            artworkLoading: widget.artworkLoading,
            artworkHeroTag: widget.artworkHeroTag,
            playLabel: widget.playLabel,
            onPlayAll: widget.onPlayAll,
            showFavorite: widget.showFavorite,
            favorited: widget.favorited,
            favoriteLabel: widget.favoriteLabel,
            favoriteBusy: widget.favoriteBusy,
            onFavorite: widget.onFavorite,
            batchMode: widget.batchMode,
            onToggleBatch: widget.onToggleBatch,
            extraActions: widget.extraHeroActions,
          ),
        ),
        if (widget.headerNotice != null)
          SliverPadding(
            padding: const EdgeInsets.symmetric(
              horizontal: DesktopPlaylistTableMetrics.horizontalPadding,
            ),
            sliver: SliverToBoxAdapter(child: widget.headerNotice!),
          ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _PinnedHeaderDelegate(
            extent: toolbarHeight,
            child: _DesktopStickyTableBar(
              tracksHeading: widget.tracksHeading,
              batchMode: widget.batchMode,
              batchBusy: widget.batchBusy,
              selectedCount: widget.selectedCount,
              allSelected: widget.allSelected,
              onToggleSelectAll: widget.onToggleSelectAll,
              batchActions: widget.batchActions,
              searchController: widget.searchController,
              searchFocusNode: widget.searchFocusNode,
              searchHint: widget.searchHint,
              onSearchChanged: widget.onSearchChanged,
              onClearSearch: widget.onClearSearch,
              showTableHeader: widget.showTableHeader,
              showAlbum: showAlbum,
              showDuration: widget.showDurationColumn,
            ),
          ),
        ),
        ...widget.bodySlivers,
      ],
    );

    final content = widget.onRefresh != null
        ? AppRefreshIndicator(onRefresh: widget.onRefresh!, child: scrollView)
        : scrollView;

    return prism.Theme(
      data: _syncedPrismTheme(scheme),
      child: KeyedSubtree(
        key: const ValueKey('desktop-playlist-hero-layout'),
        child: AppScrollbar(controller: controller, child: content),
      ),
    );
  }
}

class _PinnedHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PinnedHeaderDelegate({required this.extent, required this.child});

  final double extent;
  final Widget child;

  @override
  double get minExtent => extent;

  @override
  double get maxExtent => extent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(child: child);

  @override
  bool shouldRebuild(covariant _PinnedHeaderDelegate oldDelegate) =>
      extent != oldDelegate.extent || child != oldDelegate.child;
}

class _DesktopTopBar extends StatelessWidget {
  const _DesktopTopBar({
    required this.progress,
    required this.title,
    required this.heroTopColor,
    required this.onBack,
    required this.onPlayAll,
  });

  final double progress;
  final String title;
  final Color heroTopColor;
  final VoidCallback onBack;
  final VoidCallback? onPlayAll;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final collapsedBg = Color.lerp(
      heroTopColor,
      scheme.surface.withValues(alpha: 0.90),
      progress,
    )!;
    final bar = DecoratedBox(
      decoration: BoxDecoration(
        color: collapsedBg,
        border: progress > 0.85
            ? Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.22),
                ),
              )
            : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (DesktopWindowService.isSupported)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) =>
                    unawaited(DesktopWindowService.startDragging()),
                onDoubleTap: () =>
                    unawaited(DesktopWindowService.maximizeOrRestore()),
                child: const SizedBox.expand(),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              DesktopPlaylistTableMetrics.horizontalPadding - 4,
              4,
              DesktopWindowService.isSupported ? _kCaptionClearance : 24,
              4,
            ),
            child: Row(
              children: [
                IconButton.filledTonal(
                  tooltip: '返回上一页',
                  onPressed: onBack,
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(36),
                    minimumSize: const Size.square(36),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                    foregroundColor: scheme.onSurface,
                  ),
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: IgnorePointer(
                    ignoring: progress < 0.2,
                    child: Opacity(
                      opacity: progress,
                      child: Transform.translate(
                        offset: Offset(0, (1 - progress) * 4),
                        child: Row(
                          children: [
                            if (onPlayAll != null) ...[
                              IconButton.filled(
                                key: const ValueKey(
                                  'desktop-collapsed-play-button',
                                ),
                                tooltip: '播放全部',
                                onPressed: onPlayAll,
                                style: IconButton.styleFrom(
                                  fixedSize: const Size.square(32),
                                  minimumSize: const Size.square(32),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (progress <= 0.05) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16 * progress, sigmaY: 16 * progress),
        child: bar,
      ),
    );
  }
}

class _DesktopHeroBanner extends StatelessWidget {
  const _DesktopHeroBanner({
    required this.heroTopColor,
    required this.heroMidColor,
    required this.title,
    required this.kindLabel,
    required this.metadata,
    required this.description,
    required this.descriptionLoading,
    required this.artworkProvider,
    required this.artworkLoading,
    required this.artworkHeroTag,
    required this.playLabel,
    required this.onPlayAll,
    required this.showFavorite,
    required this.favorited,
    required this.favoriteLabel,
    required this.favoriteBusy,
    required this.onFavorite,
    required this.batchMode,
    required this.onToggleBatch,
    required this.extraActions,
  });

  final Color heroTopColor;
  final Color heroMidColor;
  final String title;
  final String kindLabel;
  final String metadata;
  final String? description;
  final bool descriptionLoading;
  final ImageProvider<Object>? artworkProvider;
  final bool artworkLoading;
  final Object? artworkHeroTag;
  final String playLabel;
  final VoidCallback? onPlayAll;
  final bool showFavorite;
  final bool favorited;
  final String favoriteLabel;
  final bool favoriteBusy;
  final VoidCallback? onFavorite;
  final bool batchMode;
  final VoidCallback? onToggleBatch;
  final List<Widget> extraActions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 680;
    final coverSize = compact ? 148.0 : 192.0;
    const radius = BorderRadius.all(Radius.circular(20));

    final artwork = PlaylistArtworkImage(
      provider: artworkProvider,
      loading: artworkLoading,
    );
    Widget coverChild;
    if (artworkHeroTag case final tag?) {
      if (ContainerTransformTransition.usesSpringHeroOf(context)) {
        coverChild = SpringArtworkHero(
          tag: tag,
          child: ClipRRect(borderRadius: radius, child: artwork),
        );
      } else {
        coverChild = Hero(
          tag: tag,
          transitionOnUserGestures: true,
          createRectTween: containerTransformHeroRectTween,
          flightShuttleBuilder: buildArtworkHeroFlightShuttle,
          child: HeroArtworkShape(borderRadius: radius, child: artwork),
        );
      }
    } else {
      coverChild = ClipRRect(borderRadius: radius, child: artwork);
    }

    final coverBox = Container(
      width: coverSize,
      height: coverSize,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.42 : 0.16,
            ),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: coverChild,
    );

    final trimmedDesc = description?.trim() ?? '';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                kindLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ),
            if (metadata.trim().isNotEmpty)
              Text(
                metadata.trim(),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: compact ? 22 : 27,
            height: 1.2,
            letterSpacing: -0.2,
            color: scheme.onSurface,
          ),
        ),
        if (descriptionLoading) ...[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('playlist-description-skeleton'),
            width: 320,
            height: 14,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ] else if (trimmedDesc.isNotEmpty) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Tooltip(
              message: trimmedDesc,
              waitDuration: const Duration(milliseconds: 500),
              child: Text(
                trimmedDesc,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.48,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.88),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const ValueKey('playlist-play-all'),
              onPressed: onPlayAll,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const StadiumBorder(),
                textStyle:
                    (Theme.of(context).textTheme.labelLarge ??
                            const TextStyle())
                        .copyWith(fontFamilyFallback: AppTheme.fontFallback),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 20),
              label: Text(playLabel),
            ),
            if (showFavorite)
              FilledButton.tonalIcon(
                key: const ValueKey('playlist-favorite'),
                onPressed: favoriteBusy ? null : onFavorite,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: scheme.secondaryContainer,
                  foregroundColor: scheme.onSecondaryContainer,
                  shape: const StadiumBorder(),
                  textStyle:
                      (Theme.of(context).textTheme.labelLarge ??
                              const TextStyle())
                          .copyWith(fontFamilyFallback: AppTheme.fontFallback),
                ),
                icon: favoriteBusy
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.onSecondaryContainer,
                        ),
                      )
                    : Icon(
                        favorited
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 18,
                      ),
                label: Text(favoriteLabel),
              ),
            if (onToggleBatch != null)
              DesktopHeroPillButton(
                key: const ValueKey('desktop-playlist-batch-toggle'),
                icon: batchMode ? Icons.close_rounded : Icons.checklist_rounded,
                label: batchMode ? '退出批量' : '批量操作',
                selected: batchMode,
                onPressed: onToggleBatch,
              ),
            ...extraActions,
          ],
        ),
      ],
    );

    return DecoratedBox(
      key: const ValueKey('desktop-playlist-hero-banner'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.62, 1.0],
          colors: [heroTopColor, heroMidColor, scheme.surface],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DesktopPlaylistTableMetrics.horizontalPadding,
          12,
          DesktopPlaylistTableMetrics.horizontalPadding,
          24,
        ),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [coverBox, const SizedBox(height: 16), details],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  coverBox,
                  const SizedBox(width: 24),
                  Expanded(child: details),
                ],
              ),
      ),
    );
  }
}

class _DesktopStickyTableBar extends StatelessWidget {
  const _DesktopStickyTableBar({
    required this.tracksHeading,
    required this.batchMode,
    required this.batchBusy,
    required this.selectedCount,
    required this.allSelected,
    required this.onToggleSelectAll,
    required this.batchActions,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchHint,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.showTableHeader,
    required this.showAlbum,
    required this.showDuration,
  });

  final String tracksHeading;
  final bool batchMode;
  final bool batchBusy;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback? onToggleSelectAll;
  final List<Widget> batchActions;
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final String searchHint;
  final ValueChanged<String>? onSearchChanged;
  final VoidCallback? onClearSearch;
  final bool showTableHeader;
  final bool showAlbum;
  final bool showDuration;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(color: scheme.surface),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DesktopPlaylistTableMetrics.horizontalPadding,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Text(
                            tracksHeading,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: scheme.onSurface,
                                ),
                          ),
                          if (batchMode) ...[
                            const SizedBox(width: 14),
                            Text(
                              '已选 $selectedCount 首',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                            if (onToggleSelectAll != null) ...[
                              const SizedBox(width: 8),
                              DesktopInlineBatchAction(
                                label: allSelected ? '取消全选' : '全选',
                                onPressed: batchBusy ? null : onToggleSelectAll,
                              ),
                            ],
                            for (final action in batchActions) ...[
                              const SizedBox(width: 8),
                              action,
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (searchController != null) ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 256,
                      child: prism.SearchField(
                        key: const ValueKey('desktop-playlist-inline-search'),
                        controller: searchController,
                        focusNode: searchFocusNode,
                        height: 36,
                        fill: scheme.onSurface.withValues(alpha: 0.055),
                        hintText: searchHint,
                        onChanged: (value) {
                          if (value.isEmpty && onClearSearch != null) {
                            onClearSearch!();
                          } else {
                            onSearchChanged?.call(value);
                          }
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (showTableHeader) ...[
              const SizedBox(height: 4),
              DesktopPlaylistTableHeader(
                showAlbum: showAlbum,
                showDuration: showDuration,
              ),
              const prism.Divider(height: 1),
            ],
          ],
        ),
      ),
    );
  }
}

/// Native Material pill button for secondary Hero actions (batch toggle,
/// shuffle, sort).
class DesktopHeroPillButton extends StatelessWidget {
  const DesktopHeroPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return FilledButton.tonalIcon(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: selected
            ? scheme.primaryContainer
            : scheme.onSurface.withValues(alpha: 0.07),
        foregroundColor: selected
            ? scheme.onPrimaryContainer
            : scheme.onSurface,
        shape: const StadiumBorder(),
        textStyle: (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
          fontFamilyFallback: AppTheme.fontFallback,
        ),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }
}

/// Native Material pill button for inline desktop batch actions (play selected,
/// download selected, add to playlist, remove from playlist).
class DesktopInlineBatchAction extends StatelessWidget {
  const DesktopInlineBatchAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.highlighted = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textStyle = (theme.textTheme.labelMedium ?? const TextStyle())
        .copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          height: 1.2,
          letterSpacing: 0,
          fontFamilyFallback: AppTheme.fontFallback,
        );
    return FilledButton.tonal(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: highlighted
            ? scheme.primaryContainer
            : scheme.surfaceContainerHigh,
        foregroundColor: highlighted
            ? scheme.onPrimaryContainer
            : scheme.onSurface,
        disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.06),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        textStyle: textStyle,
        shape: const StadiumBorder(),
      ),
      child: Text(label),
    );
  }
}
