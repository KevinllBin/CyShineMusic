import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' as glyph;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/storage/settings_store.dart';
import '../../search/widgets/platform_identity.dart';
import '../../settings/widgets/discovery_source_order_sheet.dart';
import '../discovery_controller.dart';

/// Desktop-native header for the Discovery page: page title on the left,
/// PrismUI segmented platform switcher and tonal action group on the right.
class DesktopDiscoveryHeader extends ConsumerWidget {
  const DesktopDiscoveryHeader({
    super.key,
    required this.refreshing,
    required this.onRefresh,
  });

  final bool refreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sources = ref.watch(discoverySourcesProvider);
    final selected = ref.watch(selectedDiscoverySourceProvider);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 14),
      child: prism.SurfaceScope(
        level: prism.SurfaceLevel.card,
        child: Row(
          children: [
            Text(
              '发现',
              style: TextStyle(
                fontSize: 26,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: prism.SegmentedControl<MusicSource>(
                    key: const ValueKey('desktop-discovery-source-switcher'),
                    segments: [
                      for (final source in sources) (source, source.label),
                    ],
                    value: selected,
                    height: prism.TonalButtonSize.section.button,
                    inset: 3,
                    expand: false,
                    tone: prism.SegmentedControlTone.surface,
                    segmentPadding: const EdgeInsets.symmetric(horizontal: 11),
                    segmentKey: (source) =>
                        ValueKey('desktop-discovery-source-${source.code}'),
                    segmentLabel: (source) => source.fullName,
                    leadingBuilder: (context, source, isSelected) =>
                        SizedBox.square(
                          dimension: 15,
                          child: FittedBox(
                            child: MusicPlatformIcon(source: source),
                          ),
                        ),
                    onChanged: (source) {
                      ref.read(selectedDiscoverySourceProvider.notifier).state =
                          source;
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            prism.TonalButtonGroup(
              size: prism.TonalButtonSize.section,
              children: [
                prism.IconButton(
                  key: const ValueKey('desktop-discovery-order-button'),
                  tooltip: '调整平台顺序',
                  onPressed: () => unawaited(
                    showDiscoverySourceOrderSheet(
                      context,
                      order: ref.read(discoverySourcesProvider),
                      onChanged: (order) => ref
                          .read(settingsProvider.notifier)
                          .setDiscoverySourceOrder(order),
                    ),
                  ),
                  icon: const glyph.GlyphIcon(
                    prism_glyphs.AppGlyphs.sliders,
                    size: 18,
                  ),
                ),
                prism.IconButton(
                  key: const ValueKey('desktop-discovery-refresh-button'),
                  tooltip: refreshing ? '正在刷新...' : '刷新当前平台',
                  onPressed: refreshing ? null : onRefresh,
                  icon: refreshing
                      ? const prism.ActivityIndicator(size: 16)
                      : const glyph.GlyphIcon(
                          prism_glyphs.AppGlyphs.refresh,
                          size: 18,
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
