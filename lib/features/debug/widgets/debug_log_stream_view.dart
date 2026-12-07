import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/animated_empty_state.dart';
import '../../../theme/app_motion.dart';
import '../debug_log_entry.dart';
import 'debug_log_item_row.dart';

class DebugLogStreamView extends StatelessWidget {
  const DebugLogStreamView({
    super.key,
    required this.scrollController,
    required this.contentPadding,
    required this.floatingOverlap,
    required this.listBottomPadding,
    required this.loading,
    required this.hasAnyEntries,
    required this.entries,
    required this.queryTokens,
    required this.followTail,
    required this.showJumpPill,
    required this.unreadCount,
    required this.scrollbarHintBuilder,
    required this.onPauseFollowTail,
    required this.onResumeFollowTail,
    required this.onJumpToLatest,
    required this.onResetFilters,
    required this.onInspectEntry,
    required this.onCopyEntry,
  });

  final ScrollController scrollController;
  final EdgeInsets contentPadding;
  final double floatingOverlap;
  final double listBottomPadding;
  final bool loading;
  final bool hasAnyEntries;
  final List<DebugLogEntry> entries;
  final List<String> queryTokens;
  final bool followTail;
  final bool showJumpPill;
  final int unreadCount;
  final String Function(double fraction) scrollbarHintBuilder;
  final VoidCallback onPauseFollowTail;
  final VoidCallback onResumeFollowTail;
  final VoidCallback onJumpToLatest;
  final VoidCallback onResetFilters;
  final ValueChanged<DebugLogEntry> onInspectEntry;
  final ValueChanged<DebugLogEntry> onCopyEntry;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        prism.BottomInsetScope(
          inset: floatingOverlap,
          child: ScrollConfiguration(
            behavior: prism.BaseScrollBehavior(
              scrollbarPadding: EdgeInsets.only(bottom: floatingOverlap),
            ),
            child: prism.FloatingScrollbar(
              controller: scrollController,
              hintBuilder: scrollbarHintBuilder,
              child: prism.ScrollToEndBox(
                controller: scrollController,
                enable: followTail,
                onCancelToEnd: onPauseFollowTail,
                onResumeToEnd: onResumeFollowTail,
                child: CustomScrollView(
                  key: const PageStorageKey('debug-log-scroll'),
                  controller: scrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  physics: prism.FollowEndScrollPhysics(
                    isFollowing: () => followTail,
                    parent: const AlwaysScrollableScrollPhysics(),
                  ),
                  slivers: [
                    if (loading)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: listBottomPadding),
                          child: const Center(
                            child: prism.ActivityIndicator(
                              size: 28,
                              semanticLabel: '正在加载日志',
                            ),
                          ),
                        ),
                      )
                    else if (!hasAnyEntries)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: AnimatedEmptyState(
                          kind: EmptyStateKind.logs,
                          title: '等待日志输出',
                          message: '点上方「采集」开启日志分类后，实时日志会显示在这里',
                          bottomPadding: listBottomPadding,
                        ),
                      )
                    else if (entries.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: AnimatedEmptyState(
                          kind: EmptyStateKind.search,
                          title: '没有匹配的日志',
                          message: '试试调整搜索关键词或切换分类筛选',
                          actionLabel: '重置筛选',
                          onAction: onResetFilters,
                          bottomPadding: listBottomPadding,
                        ),
                      )
                    else ...[
                      SliverPadding(
                        padding: contentPadding.copyWith(top: 2),
                        sliver: prism.SliverPrismList(
                          itemCount: entries.length,
                          estimatedItemExtent: 74,
                          anchorAtEnd: followTail,
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            return DebugLogItemRow(
                              key: ValueKey('debug-log-row-${entry.id}'),
                              entry: entry,
                              position: prism.ItemPosition.get(
                                index,
                                entries.length,
                              ),
                              queryTokens: queryTokens,
                              onTap: () => onInspectEntry(entry),
                              onLongPress: () => onCopyEntry(entry),
                            );
                          },
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: SizedBox(height: listBottomPadding),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: floatingOverlap + 12,
          child: ExcludeSemantics(
            excluding: !showJumpPill,
            child: IgnorePointer(
              ignoring: !showJumpPill,
              child: Center(
                child: AnimatedSlide(
                  offset: showJumpPill ? Offset.zero : const Offset(0, 0.35),
                  duration: AppMotion.short,
                  curve: AppMotion.emphasized,
                  child: AnimatedOpacity(
                    opacity: showJumpPill ? 1 : 0,
                    duration: AppMotion.short,
                    child: _JumpToLatestPill(
                      unreadCount: unreadCount,
                      onPressed: onJumpToLatest,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _JumpToLatestPill extends StatelessWidget {
  const _JumpToLatestPill({required this.unreadCount, required this.onPressed});

  final int unreadCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final prismScheme = prism.Theme.of(context).colorScheme;
    final glass = prism.LiquidGlassScope.of(context);
    final label = unreadCount > 0 ? '有 $unreadCount 条新日志' : '回到底部';

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          glyph.GlyphIcon(
            prism_glyphs.AppGlyphs.arrowDown,
            size: 16,
            color: prismScheme.onPrimary,
          ),
          Text(
            label,
            style: prism.AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(
                  color: prismScheme.onPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
      ),
    );

    return prism.ElasticPress(
      child: prism.PressSurface(
        key: const ValueKey('debug-log-jump-bottom'),
        fill: glass ? Colors.transparent : prismScheme.primary,
        inkColor: prismScheme.onPrimary,
        shape: prism.AppShape.full,
        onPressed: onPressed,
        child: glass
            ? prism.LiquidGlass(
                style: prism.LiquidGlassStyle.tinted(
                  prismScheme,
                  prismScheme.primary,
                ),
                child: content,
              )
            : DecoratedBox(
                decoration: ShapeDecoration(
                  color: prismScheme.primary,
                  shape: prism.AppShape.full,
                  shadows: prism.dockShadows(prismScheme),
                ),
                child: content,
              ),
      ),
    );
  }
}
