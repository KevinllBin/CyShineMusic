import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/icons/icons.dart' show AppGlyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/leaderboard_info.dart';
import '../../../theme/app_motion.dart';
import '../discovery_controller.dart';
import 'desktop_leaderboard_card.dart';

/// Full-width responsive leaderboard grid for desktop screens.
///
/// Replaces the mobile horizontal touch-carousel with an edge-to-edge multi-
/// column grid that scales from 2 columns on narrow windows up to 6 columns on
/// wide desktop monitors, with mouse hover quick-play and Top 3 previews.
class DesktopLeaderboardSection extends ConsumerWidget {
  const DesktopLeaderboardSection({super.key, required this.source});

  final MusicSource source;

  static int columnsForWidth(double width) =>
      (width / 308).floor().clamp(2, 6);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boards = ref.watch(leaderboardBoardsProvider(source));
    final scheme = Theme.of(context).colorScheme;
    final totalCount = boards.asData?.value.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '官方排行榜',
              style: TextStyle(
                fontSize: 18,
                height: 1.2,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: scheme.onSurface,
              ),
            ),
            if (totalCount != null && totalCount > 0) ...[
              const SizedBox(width: 10),
              Text(
                '共 $totalCount 个榜单',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const Spacer(),
            _ViewAllBoardsButton(
              key: ValueKey('leaderboard-all-${source.code}'),
              onTap: () =>
                  context.push('/discover/leaderboards/${source.code}'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = columnsForWidth(constraints.maxWidth);
            return boards.when(
              loading: () => _DesktopLeaderboardSkeletonGrid(columns: columns),
              error: (_, _) => _DesktopLeaderboardError(
                onRetry: () =>
                    ref.invalidate(leaderboardBoardsProvider(source)),
              ),
              data: (items) {
                if (items.isEmpty) return const SizedBox.shrink();
                final effectiveCols = math.min(columns, items.length);
                // On narrow 2-column windows show a 2x2 grid (4 charts); on
                // 3..6-column desktop screens show one crisp full-width row.
                final targetCount = effectiveCols == 2 && items.length >= 4
                    ? 4
                    : effectiveCols;
                final featured = items
                    .take(targetCount)
                    .toList(growable: false);
                return _LeaderboardRows(
                  items: featured,
                  columns: effectiveCols,
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _LeaderboardRows extends StatelessWidget {
  const _LeaderboardRows({required this.items, required this.columns});

  final List<LeaderboardSummary> items;
  final int columns;

  @override
  Widget build(BuildContext context) {
    const gap = 14.0;
    final rowCount = (items.length / columns).ceil();
    return Column(
      children: [
        for (var row = 0; row < rowCount; row++) ...[
          if (row > 0) const SizedBox(height: gap),
          Row(
            children: [
              for (var col = 0; col < columns; col++) ...[
                if (col > 0) const SizedBox(width: gap),
                Expanded(
                  child: (row * columns + col) < items.length
                      ? DesktopLeaderboardCard(
                          board: items[row * columns + col],
                          index: row * columns + col,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _DesktopLeaderboardSkeletonGrid extends StatelessWidget {
  const _DesktopLeaderboardSkeletonGrid({required this.columns});

  final int columns;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Row(
      children: [
        for (var i = 0; i < columns; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          Expanded(
            child: Container(
              height: 136,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF222226) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.05),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DesktopLeaderboardError extends StatelessWidget {
  const _DesktopLeaderboardError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Container(
      height: 108,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF222226) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.black.withValues(alpha: 0.055),
        ),
      ),
      alignment: Alignment.center,
      child: prism.TonalButton(
        onPressed: onRetry,
        glyph: AppGlyphs.refresh,
        label: '重新加载排行榜',
      ),
    );
  }
}

class _ViewAllBoardsButton extends StatefulWidget {
  const _ViewAllBoardsButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ViewAllBoardsButton> createState() => _ViewAllBoardsButtonState();
}

class _ViewAllBoardsButtonState extends State<_ViewAllBoardsButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.short,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: _hovered
                ? (isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.05))
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '查看全部',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _hovered ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.arrow_forward_rounded,
                size: 15,
                color: _hovered ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
