import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' show AppGlyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/catalog_result.dart';
import '../../../core/models/search_category.dart';
import '../../shell/shell_bottom_area.dart';
import '../search_controller.dart';
import 'desktop_search_cards.dart';
import 'desktop_search_header.dart';
import 'desktop_search_shared.dart';

/// Responsive full-width grid view for `艺人`, `专辑`, and `歌单` categories on
/// Windows / desktop, with seamless infinite scroll continuation.
class DesktopSearchCatalogGrid extends ConsumerStatefulWidget {
  const DesktopSearchCatalogGrid({
    super.key,
    required this.state,
    required this.scrollController,
  });

  final SearchState state;
  final ScrollController scrollController;

  static int artistColumnsForWidth(double width) =>
      (width / 168).floor().clamp(2, 10);

  static int squareColumnsForWidth(double width) =>
      (width / 184).floor().clamp(2, 10);

  @override
  ConsumerState<DesktopSearchCatalogGrid> createState() =>
      _DesktopSearchCatalogGridState();
}

class _DesktopSearchCatalogGridState
    extends ConsumerState<DesktopSearchCatalogGrid> {
  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_onScroll);
    _scheduleFillCheck();
  }

  @override
  void didUpdateWidget(covariant DesktopSearchCatalogGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_onScroll);
      widget.scrollController.addListener(_onScroll);
    }
    if (oldWidget.state.response != widget.state.response ||
        oldWidget.state.category != widget.state.category) {
      _scheduleFillCheck();
    }
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_onScroll);
    super.dispose();
  }

  void _scheduleFillCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  }

  void _onScroll() => _maybeLoadMore();

  void _maybeLoadMore() {
    if (!mounted ||
        !widget.state.canLoadMore ||
        !widget.scrollController.hasClients ||
        widget.scrollController.position.extentAfter > 640) {
      return;
    }
    unawaited(ref.read(searchControllerProvider.notifier).loadMore());
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.state.category;
    final response = widget.state.response;
    final items = response?.catalog[category] ?? const <CatalogItem>[];
    final notices = response?.notices ?? const <String>[];
    final isArtists = category == SearchCategory.artists;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.5);

    return prism.Scrollbar(
      controller: widget.scrollController,
      child: CustomScrollView(
        controller: widget.scrollController,
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              kDesktopSearchHorizontalPadding,
              16,
              kDesktopSearchHorizontalPadding,
              ShellBottomArea.contentPadding(context, 128),
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (notices.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: DesktopSearchNoticeBanner(
                        notices: notices,
                        onRetry: () =>
                            ref.read(searchControllerProvider.notifier).retry(),
                      ),
                    ),
                  ),
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final available = constraints.crossAxisExtent;
                    const gap = 16.0;
                    final columns = isArtists
                        ? DesktopSearchCatalogGrid.artistColumnsForWidth(
                            available,
                          )
                        : DesktopSearchCatalogGrid.squareColumnsForWidth(
                            available,
                          );
                    final cardWidth =
                        (available - gap * (columns - 1)) / columns;
                    final footerHeight = (isArtists ? 68.0 : 74.0) * textScale;
                    final mainAxisExtent =
                        (isArtists ? cardWidth * 0.82 : cardWidth) +
                        footerHeight;

                    return SliverGrid.builder(
                      itemCount: items.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: gap,
                        crossAxisSpacing: gap,
                        mainAxisExtent: mainAxisExtent,
                      ),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return isArtists
                            ? DesktopArtistPortraitCard(
                                key: ValueKey('desktop-artist-${item.key}'),
                                item: item,
                              )
                            : DesktopSearchCollectionCard(
                                key: ValueKey('desktop-catalog-${item.key}'),
                                item: item,
                              );
                      },
                    );
                  },
                ),
                SliverToBoxAdapter(
                  child: DesktopSearchLoadMoreFooter(state: widget.state),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared infinite-scroll load-more status footer for desktop search tables and
/// catalog grids.
class DesktopSearchLoadMoreFooter extends ConsumerWidget {
  const DesktopSearchLoadMoreFooter({super.key, required this.state});

  final SearchState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(child: prism.ActivityIndicator(size: 22)),
      );
    }
    if (state.loadMoreError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: prism.TonalButton(
            onPressed: () => unawaited(
              ref.read(searchControllerProvider.notifier).loadMore(),
            ),
            glyph: AppGlyphs.refresh,
            label: '重新加载',
          ),
        ),
      );
    }
    return const SizedBox(height: 16);
  }
}
