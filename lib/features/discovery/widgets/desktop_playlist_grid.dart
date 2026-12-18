import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/playlist_category.dart';
import '../../../core/models/playlist_summary.dart';
import '../../../theme/app_motion.dart';
import '../discovery_controller.dart';
import 'desktop_playlist_card.dart';

/// Section title + inline PrismUI category filter chips for the desktop
/// playlist grid.
class DesktopPlaylistSectionHeader extends ConsumerWidget {
  const DesktopPlaylistSectionHeader({super.key, required this.source});

  final MusicSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = playlistCatalogCategoriesFor(source);
    final selectedId = ref.watch(selectedDiscoveryCategoryProvider(source));
    final scheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Text(
          '精选歌单',
          style: TextStyle(
            fontSize: 18,
            height: 1.2,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: scheme.onSurface,
          ),
        ),
        if (categories.length > 1) ...[
          const SizedBox(width: 18),
          Expanded(
            child: prism.SurfaceScope(
              level: prism.SurfaceLevel.card,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  spacing: 8,
                  children: [
                    for (final category in categories)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: prism.Chip(
                          key: ValueKey(
                            'desktop-discovery-category-${category.id}',
                          ),
                          label: category.label,
                          selected: category.id == selectedId,
                          onPressed: () => ref
                              .read(
                                selectedDiscoveryCategoryProvider(
                                  source,
                                ).notifier,
                              )
                              .select(category.id),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ] else
          const Spacer(),
      ],
    );
  }
}

/// Uniform 1:1 square-cover responsive playlist grid filling the desktop screen.
///
/// Every card has an identical 1:1 square cover and uniform footer height —
/// no random aspect-ratio cropping or 3-column mobile cap.
class SliverDesktopPlaylistGrid extends StatefulWidget {
  const SliverDesktopPlaylistGrid({
    super.key,
    required this.items,
    this.animateInitialItems = false,
  });

  final List<PlaylistSummary> items;
  final bool animateInitialItems;

  static int columnsForWidth(double width) =>
      (width / 184).floor().clamp(2, 10);

  @override
  State<SliverDesktopPlaylistGrid> createState() =>
      _SliverDesktopPlaylistGridState();
}

class _SliverDesktopPlaylistGridState extends State<SliverDesktopPlaylistGrid> {
  static const _gap = 16.0;

  final _clock = Stopwatch()..start();
  final _arrivals = <String, Duration>{};

  @override
  void initState() {
    super.initState();
    _recordArrivals(animate: widget.animateInitialItems);
  }

  @override
  void didUpdateWidget(covariant SliverDesktopPlaylistGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items) ||
        oldWidget.items.length != widget.items.length) {
      _recordArrivals();
    }
  }

  void _recordArrivals({bool animate = true}) {
    final now = _clock.elapsed - (animate ? Duration.zero : AppMotion.medium);
    for (final item in widget.items) {
      _arrivals.putIfAbsent(item.key, () => now);
    }
  }

  bool _justArrived(PlaylistSummary item) {
    final arrival = _arrivals[item.key];
    return arrival != null && _clock.elapsed - arrival < AppMotion.medium;
  }

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(
      1.0,
      1.6,
    );
    final footerHeight = 76.0 * textScale;

    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.crossAxisExtent;
        final columns = SliverDesktopPlaylistGrid.columnsForWidth(available);
        final cardWidth = (available - _gap * (columns - 1)) / columns;
        final mainAxisExtent = cardWidth + footerHeight;

        return SliverGrid.builder(
          itemCount: widget.items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: _gap,
            crossAxisSpacing: _gap,
            mainAxisExtent: mainAxisExtent,
          ),
          itemBuilder: (context, index) {
            final summary = widget.items[index];
            return DesktopPlaylistCard(
              key: ValueKey('discovery-card-${summary.key}'),
              summary: summary,
              reveal: _justArrived(summary),
            );
          },
        );
      },
    );
  }
}
