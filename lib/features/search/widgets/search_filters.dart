import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/search_category.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/ui/widgets/header_control_style.dart';
import '../../../theme/app_motion.dart';
import '../../discovery/discovery_controller.dart';
import '../search_controller.dart';
import 'platform_identity.dart';

class SearchPlatformMenu extends ConsumerWidget {
  const SearchPlatformMenu({super.key, this.standaloneSearch = false});

  /// True when mounted on the dedicated Search page (separated from Discovery),
  /// so the capsule always displays and controls the active search source
  /// rather than Discovery's platform selection.
  final bool standaloneSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final searchSource = ref.watch(
      searchControllerProvider.select((s) => s.source),
    );
    final isSearchActive = ref.watch(
      searchControllerProvider.select((s) => s.isSearchActive),
    );
    final controlsSearch = standaloneSearch || isSearchActive;
    final discoverySource = ref.watch(selectedDiscoverySourceProvider);
    final enabled = ref.watch(effectiveSearchSourcesProvider);
    final order = ref.watch(
      settingsProvider.select((s) => s.discoverySourceOrder),
    );
    final resolvedSearchSource =
        searchSource == MusicSource.all || enabled.contains(searchSource)
        ? searchSource
        : MusicSource.all;
    final selected = controlsSearch ? resolvedSearchSource : discoverySource;
    final sources = controlsSearch
        ? [
            MusicSource.all,
            ...{...order, ...enabled}.where(enabled.contains),
          ]
        : order;
    final scheme = Theme.of(context).colorScheme;
    return prism.PopupAnchor(
      key: const ValueKey('search-platform-menu-anchor'),
      targetBuilder: (open) {
        final selectedLabel = selected.fullName;
        return Semantics(
          button: true,
          label: '${controlsSearch ? '搜索' : '发现'}平台：$selectedLabel',
          child: prism.TonalButtonTheme(
            glass: prism.LiquidGlassScope.of(context),
            child: prism.ElasticPress(
              child: prism.IconButton(
                tooltip: '平台：$selectedLabel',
                onPressed: open,
                style: prism.ButtonStyle(
                  fixedSize: const Size(double.infinity, 52),
                  minimumSize: const Size(88, 52),
                  shape: const StadiumBorder(),
                  side: WidgetStatePropertyAll(headerControlBorder(context)),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: prism.TapTargetSize.shrinkWrap,
                  pressLook: prism.PressLook.none,
                ).merge(headerControlButtonStyle(context)),
                icon: ExcludeSemantics(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : AppMotion.short,
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected.brandColor ?? scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Equal space for all short labels keeps the search bar
                      // steady when switching between QQ and Chinese names.
                      SizedBox(
                        width: MediaQuery.textScalerOf(context).scale(28),
                        child: Text(
                          selected.shortName,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.expand_more_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
      popupBuilder: (_) => prism.PopupMenu(
        items: [
          for (final source in sources)
            prism.PopupMenuItem(
              label: source.fullName,
              leading: MusicPlatformIcon(source: source),
              checked: source == selected,
              executeImmediately: true,
              onPressed: () {
                if (controlsSearch) {
                  ref.read(searchControllerProvider.notifier).setSource(source);
                }
                if (!standaloneSearch && order.contains(source)) {
                  ref.read(selectedDiscoverySourceProvider.notifier).state =
                      source;
                }
              },
            ),
        ],
      ),
    );
  }
}

class SearchCategoryTabs extends ConsumerWidget {
  const SearchCategoryTabs({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      searchControllerProvider.select((s) => s.category),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: prism.SegmentedControl<SearchCategory>(
        segments: [
          for (final category in SearchCategory.values)
            (category, category.label),
        ],
        value: selected,
        height: prism.TonalButtonSize.section.button,
        inset: 2,
        onChanged: (category) =>
            ref.read(searchControllerProvider.notifier).setCategory(category),
      ),
    );
  }
}
