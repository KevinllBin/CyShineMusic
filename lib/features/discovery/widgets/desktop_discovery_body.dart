import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' show AppGlyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/api/music_api.dart';
import '../../../core/models/enums.dart';
import '../../../core/models/playlist_summary.dart';
import '../../../core/ui/app_scrollbar.dart';
import '../../../theme/app_motion.dart';
import '../../shell/shell_bottom_area.dart';
import '../discovery_browse_cache.dart';
import '../discovery_controller.dart';
import 'desktop_leaderboard_section.dart';
import 'desktop_playlist_grid.dart';
import 'discovery_helpers.dart';
import 'discovery_placeholders.dart';

class DesktopDiscoverySourceView extends ConsumerWidget {
  const DesktopDiscoverySourceView({super.key, required this.source});

  final MusicSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoryId = ref.watch(selectedDiscoveryCategoryProvider(source));
    return _DesktopDiscoveryScrollBody(
      source: source,
      categoryId: categoryId,
      browseCache: ref.watch(discoveryBrowseCacheProvider),
      featured: ref.watch(featuredPlaylistsProvider(source)),
      onRetry: () => ref.invalidate(featuredPlaylistsProvider(source)),
      onLoadMore: (page) => ref
          .read(musicApiProvider)
          .featuredPlaylists(
            source: source,
            page: page,
            limit: discoveryPlaylistPageSize,
            categoryId: categoryId,
          ),
    );
  }
}

class _DesktopDiscoveryScrollBody extends StatefulWidget {
  const _DesktopDiscoveryScrollBody({
    required this.source,
    required this.categoryId,
    required this.browseCache,
    required this.featured,
    required this.onRetry,
    required this.onLoadMore,
  });

  final MusicSource source;
  final String categoryId;
  final DiscoveryBrowseCache browseCache;
  final AsyncValue<List<PlaylistSummary>> featured;
  final VoidCallback onRetry;
  final Future<List<PlaylistSummary>> Function(int page) onLoadMore;

  @override
  State<_DesktopDiscoveryScrollBody> createState() =>
      _DesktopDiscoveryScrollBodyState();
}

class _DesktopDiscoveryScrollBodyState
    extends State<_DesktopDiscoveryScrollBody> {
  late final ScrollController _scrollController;
  late List<PlaylistSummary> _items;
  double _scrollOffset = 0;
  int _requestGeneration = 0;
  bool _scrollResetPending = false;
  var _nextPage = 2;
  var _loadingMore = false;
  var _hasMore = true;
  Object? _loadMoreError;

  List<PlaylistSummary>? get _loadedItems =>
      widget.featured.isLoading ? null : widget.featured.asData?.value;

  @override
  void initState() {
    super.initState();
    _reset(_loadedItems);
    final saved = widget.browseCache.restore(
      source: widget.source,
      categoryId: widget.categoryId,
      firstPage: _loadedItems,
    );
    if (saved != null) {
      _items = saved.items;
      _nextPage = saved.nextPage;
      _hasMore = saved.hasMore;
      _scrollOffset = saved.scrollOffset;
    }
    _scrollController = ScrollController(
      initialScrollOffset: _scrollOffset,
      keepScrollOffset: false,
    )..addListener(_onScroll);
    _scheduleFillViewport();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (TickerMode.valuesOf(context).enabled) _scheduleFillViewport();
  }

  @override
  void didUpdateWidget(covariant _DesktopDiscoveryScrollBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldItems = oldWidget.featured.isLoading
        ? null
        : oldWidget.featured.asData?.value;
    if (oldWidget.source != widget.source ||
        oldWidget.categoryId != widget.categoryId ||
        !identical(oldItems, _loadedItems)) {
      _reset(_loadedItems);
      final categoryOnlyChange =
          oldWidget.source == widget.source &&
          oldWidget.categoryId != widget.categoryId;
      if (!categoryOnlyChange) {
        _scrollResetPending = true;
      }
      final generation = _requestGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _requestGeneration) return;
        if (_scrollResetPending) {
          _scrollResetPending = false;
          if (_scrollController.hasClients) _scrollController.jumpTo(0);
        }
        _maybeLoadMore();
      });
      _scheduleFillViewport();
    }
  }

  @override
  void dispose() {
    _requestGeneration++;
    widget.browseCache.save(
      source: widget.source,
      categoryId: widget.categoryId,
      firstPage: _loadedItems,
      items: _items,
      nextPage: _nextPage,
      hasMore: _hasMore,
      scrollOffset: _scrollOffset,
    );
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _reset(List<PlaylistSummary>? items) {
    _requestGeneration++;
    _items = List<PlaylistSummary>.from(items ?? const <PlaylistSummary>[]);
    _nextPage = 2;
    _loadingMore = false;
    _hasMore = items != null && items.isNotEmpty;
    _loadMoreError = null;
  }

  void _scheduleFillViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  }

  void _onScroll() {
    if (!_scrollResetPending && _scrollController.hasClients) {
      _scrollOffset = _scrollController.offset;
    }
    _maybeLoadMore();
  }

  void _maybeLoadMore() {
    if (!mounted ||
        _scrollResetPending ||
        !TickerMode.valuesOf(context).enabled ||
        !_scrollController.hasClients ||
        _scrollController.position.extentAfter > 720) {
      return;
    }
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loadedItems == null) return;
    final generation = _requestGeneration;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final page = await widget.onLoadMore(_nextPage);
      if (!mounted || generation != _requestGeneration) return;
      final seen = _items.map((item) => item.key).toSet();
      final additions = [
        for (final item in page)
          if (seen.add(item.key)) item,
      ];
      setState(() {
        _items = [..._items, ...additions];
        _nextPage++;
        _hasMore = page.isNotEmpty && additions.isNotEmpty;
      });
      if (_hasMore) _scheduleFillViewport();
    } catch (error) {
      if (!mounted || generation != _requestGeneration) return;
      setState(() => _loadMoreError = error);
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  List<Widget> _buildFeaturedSlivers() {
    final loaded = _loadedItems;
    final Widget status;
    final Key key;
    if (loaded == null) {
      key = ValueKey(
        widget.featured.hasError ? 'featured-error' : 'featured-loading',
      );
      status = widget.featured.hasError && !widget.featured.isLoading
          ? DiscoverySectionError(
              message: discoveryFriendlyError(widget.featured.error!),
              onRetry: widget.onRetry,
            )
          : const DiscoverySectionLoading();
    } else if (_items.isEmpty) {
      key = const ValueKey('featured-empty');
      status = const DiscoverySectionEmpty();
    } else {
      key = ValueKey('featured-grid-${widget.categoryId}');
      status = const SizedBox.shrink();
    }

    return [
      SliverToBoxAdapter(
        key: const ValueKey('desktop-featured-status'),
        child: AnimatedSwitcher(
          duration: AppMotion.medium,
          switchInCurve: AppMotion.emphasizedDecelerate,
          switchOutCurve: AppMotion.emphasizedAccelerate,
          layoutBuilder: (current, previous) => Stack(
            clipBehavior: Clip.none,
            children: [
              for (final child in previous)
                Positioned(top: 0, left: 0, right: 0, child: child),
              ?current,
            ],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: child,
          ),
          child: KeyedSubtree(key: key, child: status),
        ),
      ),
      if (loaded != null && _items.isNotEmpty) ...[
        SliverDesktopPlaylistGrid(
          key: ValueKey('desktop-featured-grid-${widget.categoryId}'),
          items: _items,
          animateInitialItems: false,
        ),
        if (_loadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 22),
              child: Center(
                child: SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.4),
                ),
              ),
            ),
          )
        else if (_loadMoreError != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Center(
                child: prism.TonalButton(
                  onPressed: _loadMore,
                  glyph: AppGlyphs.refresh,
                  label: '加载更多失败，点击重试',
                ),
              ),
            ),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    return AppScrollbar(
      controller: _scrollController,
      child: CustomScrollView(
        key: PageStorageKey('desktop-discovery-${widget.source.code}-scroll'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              28,
              2,
              28,
              ShellBottomArea.contentPadding(context, 128),
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: DesktopLeaderboardSection(source: widget.source),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 26)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: DesktopPlaylistSectionHeader(source: widget.source),
                  ),
                ),
                ..._buildFeaturedSlivers(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
