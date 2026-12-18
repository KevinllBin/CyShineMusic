import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/app_font_service.dart';
import '../../../core/services/desktop_window_service.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/widgets/app_navigation_button.dart';
import '../../../core/ui/widgets/header_control_style.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/app_theme.dart';
import '../../playlists/widgets/expanding_header_search.dart';
import '../../shell/shell_bottom_area.dart';

bool get _supportsSystemFontRefresh =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// Appearance settings entry card for app-wide font selection (including
/// lyrics), modeled after FlClash's PrismUI `_FontFamilyItem`.
class AppFontSettingsSection extends ConsumerWidget {
  const AppFontSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final font = ref.watch(appFontSettingsProvider);
    final colorScheme = prism.Theme.of(context).colorScheme;
    final fontFamily = font.fontFamily;
    final locales =
        View.maybeOf(context)?.platformDispatcher.locales ??
        WidgetsBinding.instance.platformDispatcher.locales;
    final fontFallback = AppTheme.fontFallbackFor(
      platform: Theme.of(context).platform,
      locales: locales,
      fontFamily: fontFamily,
    );
    final cardColor = prism.SurfaceLevel.card.colorOf(colorScheme);

    final preview = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: prism.listRowVerticalPadding + 2,
      ),
      child: Row(
        spacing: 12,
        children: [
          Text(
            'Aa',
            style: prism.AppTextStyle.headline
                .of(context)
                .copyWith(
                  fontFamily: fontFamily,
                  fontFamilyFallback: fontFallback,
                ),
          ),
          Expanded(
            child: Text(
              font.activeLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: prism.AppTextStyle.subheadline
                  .of(context)
                  .copyWith(
                    fontFamily: fontFamily,
                    fontFamilyFallback: fontFallback,
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          GlyphIcon(
            AppGlyphs.chevronForward,
            color: colorScheme.onSurfaceVariant,
          ),
        ],
      ),
    );

    Widget card(VoidCallback onTap) => prism.PressSurface(
      key: const ValueKey('app-font-entry'),
      fill: cardColor,
      shape: prism.AppShape.lg,
      childFills: true,
      clipsChild: true,
      onPressed: onTap,
      child: preview,
    );

    final isMobile = prism.ViewScope.isMobileOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const prism.InfoHeader(
          padding: EdgeInsets.only(top: 24, bottom: 8),
          info: prism.Info(label: '字体', glyph: AppGlyphs.font),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: isMobile
              ? prism.OpenContainer<void>(
                  closedShape: prism.AppShape.lg,
                  closedBuilder: (_, open) => card(open),
                  openBuilder: (_, _) => const FontFamilySheet(isPage: true),
                )
              : card(() => _openSideSheet(context)),
        ),
      ],
    );
  }

  void _openSideSheet(BuildContext context) {
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    final hostContext =
        rootContext.getInheritedWidgetOfExactType<prism.MeasureScope>() != null
        ? rootContext
        : context;
    unawaited(
      prism.showModalSideSheet<void>(
        context: hostContext,
        barrierColor: prism.Theme.of(hostContext).colorScheme.modalScrim,
        builder: (sheetContext) => const prism.SheetProvider(
          type: prism.SheetType.sideSheet,
          child: FontFamilySheet(isPage: false),
        ),
      ),
    );
  }
}

sealed class _FontChoice {
  const _FontChoice();
}

final class _DefaultFont extends _FontChoice {
  const _DefaultFont();

  @override
  bool operator ==(Object other) => other is _DefaultFont;

  @override
  int get hashCode => runtimeType.hashCode;
}

final class _PresetFont extends _FontChoice {
  const _PresetFont(this.preset);

  final AppFontPreset preset;

  @override
  bool operator ==(Object other) =>
      other is _PresetFont && other.preset == preset;

  @override
  int get hashCode => preset.hashCode;
}

final class _CustomImportedFont extends _FontChoice {
  const _CustomImportedFont({required this.name, required this.family});

  final String name;
  final String family;

  @override
  bool operator ==(Object other) =>
      other is _CustomImportedFont && other.family == family;

  @override
  int get hashCode => family.hashCode;
}

final class _InstalledFont extends _FontChoice {
  const _InstalledFont(this.font);

  final SystemFontFamily font;

  @override
  bool operator ==(Object other) =>
      other is _InstalledFont && other.font.family == font.family;

  @override
  int get hashCode => font.family.hashCode;
}

class _FontSection {
  const _FontSection({this.label, required this.items});

  final String? label;
  final List<_FontChoice> items;
}

/// PrismUI side sheet / page for picking app fonts, modeled after FlClash's
/// `FontFamilyView` + `SelectionSheet`, with a refresh action next to search.
class FontFamilySheet extends ConsumerStatefulWidget {
  const FontFamilySheet({super.key, this.isPage = false});

  final bool isPage;

  @override
  ConsumerState<FontFamilySheet> createState() => _FontFamilySheetState();
}

class _FontFamilySheetState extends ConsumerState<FontFamilySheet> {
  final _scrollController = ScrollController();
  final _revealController = prism.ListController();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _selectedKey = GlobalKey();

  bool _searching = false;
  bool _refreshing = false;
  bool _revealRequested = false;
  int? _pendingReveal;
  String _query = '';

  @override
  void dispose() {
    _scrollController.dispose();
    _revealController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openSearch() {
    if (_searching) return;
    setState(() => _searching = true);
  }

  void _closeSearch() {
    if (!_searching) return;
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  Future<void> _refreshFonts() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      ref.invalidate(installedSystemFontsProvider);
      await ref.read(installedSystemFontsProvider.future);
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _selectChoice(_FontChoice choice) async {
    final notifier = ref.read(appFontSettingsProvider.notifier);
    try {
      switch (choice) {
        case _DefaultFont():
          await notifier.selectPreset(AppFontPreset.system);
        case _PresetFont(:final preset):
          await notifier.selectPreset(preset);
        case _CustomImportedFont():
          await notifier.selectPreset(AppFontPreset.custom);
        case _InstalledFont(:final font):
          await notifier.selectSystemFont(font);
      }
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '无法应用字体：$error', type: AppToastType.error);
    }
  }

  Future<void> _importFont() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: '选择字体文件',
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
        withData: true,
      );
      if (result == null || !mounted) return;
      final file = result.files.single;
      final bytes =
          file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) throw StateError('无法读取字体文件');
      await ref
          .read(appFontSettingsProvider.notifier)
          .importFont(fileName: file.name, bytes: bytes);
      if (!mounted) return;
      showAppToast(context, '自定义字体已应用', type: AppToastType.success);
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '导入字体失败：$error', type: AppToastType.error);
    }
  }

  Future<void> _resetCustomFont() async {
    try {
      await ref.read(appFontSettingsProvider.notifier).resetCustomFont();
      if (!mounted) return;
      showAppToast(context, '已移除导入的字体', type: AppToastType.success);
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '无法移除字体：$error', type: AppToastType.error);
    }
  }

  String _labelOf(_FontChoice choice) => switch (choice) {
    _DefaultFont() => AppFontPreset.system.label,
    _PresetFont(:final preset) => preset.label,
    _CustomImportedFont(:final name) => name,
    _InstalledFont(:final font) => font.displayName,
  };

  String? _subtitleOf(_FontChoice choice) => switch (choice) {
    _InstalledFont(:final font) when font.displayName != font.family =>
      font.family,
    _ => null,
  };

  bool _matches(_FontChoice choice, String lowerQuery) {
    if (lowerQuery.isEmpty) return true;
    if (_labelOf(choice).toLowerCase().contains(lowerQuery)) return true;
    final sub = _subtitleOf(choice);
    return sub != null && sub.toLowerCase().contains(lowerQuery);
  }

  _FontChoice _selectedChoiceOf(AppFontSettings font) => switch (font.preset) {
    AppFontPreset.system => const _DefaultFont(),
    AppFontPreset.custom when font.hasCustomFont => _CustomImportedFont(
      name: font.customFontName ?? AppFontPreset.custom.label,
      family: font.customFontFamily!,
    ),
    AppFontPreset.systemInstalled when font.hasSystemFont => _InstalledFont(
      SystemFontFamily(
        family: font.systemFontFamily!,
        displayName: font.systemFontDisplayName ?? font.systemFontFamily!,
      ),
    ),
    _ => const _DefaultFont(),
  };

  ({int section, int index})? _locate(
    List<_FontSection> sections,
    _FontChoice selected,
  ) {
    for (final (sectionIndex, section) in sections.indexed) {
      final index = section.items.indexOf(selected);
      if (index != -1) {
        return (section: sectionIndex, index: index);
      }
    }
    return null;
  }

  void _revealPending() {
    final index = _pendingReveal;
    if (index == null || !mounted || !_revealController.isAttached) return;
    _pendingReveal = null;
    _revealSelected(index);
  }

  void _revealSelected(int index) {
    if (!_scrollController.hasClients) return;
    final itemContext = _selectedKey.currentContext;
    if (itemContext != null && itemContext.mounted) {
      _alignSelected(itemContext);
      return;
    }
    if (!_revealController.isAttached) return;
    _revealController.jumpToItem(
      index: index,
      scrollController: _scrollController,
      alignment: 0.5,
    );
    final position = _scrollController.position;
    if (position.pixels > position.maxScrollExtent) {
      _scrollController.jumpTo(position.maxScrollExtent);
    }
  }

  void _alignSelected(BuildContext itemContext) {
    final box = itemContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final position = _scrollController.position;
    final viewport = RenderAbstractViewport.of(box);
    final atTop = viewport.getOffsetToReveal(box, 0).offset;
    final atBottom = viewport.getOffsetToReveal(box, 1).offset;
    if (position.pixels >= atBottom && position.pixels <= atTop) return;
    _scrollController.jumpTo(
      viewport
          .getOffsetToReveal(box, 0.5)
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  Widget _buildChoiceRow(
    BuildContext context,
    _FontSection section,
    _FontChoice choice,
    int index, {
    required bool isSelected,
    required bool isRevealTarget,
  }) {
    final position = prism.ItemPosition.get(index, section.items.length);
    final label = _labelOf(choice);
    final subtitle = _subtitleOf(choice);
    final titleText = prism.TooltipText(
      text: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    final platform = Theme.of(context).platform;
    final locales =
        View.maybeOf(context)?.platformDispatcher.locales ??
        WidgetsBinding.instance.platformDispatcher.locales;
    final title = switch (choice) {
      _DefaultFont() => DefaultTextStyle.merge(
        style: TextStyle(
          fontFamily: prism.systemFontOf(platform).family,
          fontFamilyFallback: AppTheme.fontFallbackFor(
            platform: platform,
            locales: locales,
          ),
        ),
        child: titleText,
      ),
      _PresetFont(:final preset) when preset.family != null => _FontLabel(
        family: preset.family!,
        child: titleText,
      ),
      _CustomImportedFont(:final family) => _FontLabel(
        family: family,
        child: titleText,
      ),
      _InstalledFont(:final font) => _FontLabel(
        family: font.family,
        child: titleText,
      ),
      _ => titleText,
    };

    return prism.ItemPositionProvider(
      key: isRevealTarget ? _selectedKey : null,
      position: position,
      child: prism.DecorationListItem(
        onPressed: () => _selectChoice(choice),
        title: title,
        subtitle: subtitle != null
            ? Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis)
            : null,
        isSelected: isSelected,
        trailing: isSelected ? const prism.SelectionCheck() : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = prism.Theme.of(context).colorScheme;
    final pageBg = prism.SurfaceLevel.page.colorOf(colorScheme);
    final fontSettings = ref.watch(appFontSettingsProvider);
    final fontsAsync = ref.watch(installedSystemFontsProvider);
    final installed = fontsAsync.valueOrNull ?? const <SystemFontFamily>[];
    final isLoading = fontsAsync.isLoading && installed.isEmpty;

    final presetItems = <_FontChoice>[
      const _DefaultFont(),
      if (fontSettings.hasCustomFont)
        _CustomImportedFont(
          name: fontSettings.customFontName ?? AppFontPreset.custom.label,
          family: fontSettings.customFontFamily!,
        ),
    ];

    final rawSections = <_FontSection>[
      _FontSection(items: presetItems),
      if (installed.isNotEmpty)
        _FontSection(
          label: '已安装字体',
          items: [for (final font in installed) _InstalledFont(font)],
        ),
    ];

    final lowerQuery = _query.trim().toLowerCase();
    final sections = lowerQuery.isEmpty
        ? rawSections
        : [
            for (final section in rawSections)
              _FontSection(
                label: section.label,
                items: section.items
                    .where((item) => _matches(item, lowerQuery))
                    .toList(growable: false),
              ),
          ].where((section) => section.items.isNotEmpty).toList(growable: false);

    final selected = _selectedChoiceOf(fontSettings);
    final location = _locate(sections, selected);
    if (!_revealRequested && location != null && !isLoading) {
      _revealRequested = true;
      _pendingReveal = location.index;
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealPending());
    }

    const headerActionGap = 10.0;
    final showRefresh = _supportsSystemFontRefresh;
    final refreshButton = prism.TonalButtonTheme(
      size: prism.TonalButtonSize.bar,
      glass: prism.LiquidGlassScope.of(context),
      child: prism.ElasticPress(
        enabled: !_refreshing,
        child: prism.IconButton(
          key: const ValueKey('font-sheet-refresh-button'),
          tooltip: '刷新系统字体',
          onPressed: _refreshing ? null : _refreshFonts,
          style: headerControlButtonStyle(context),
          icon: _refreshing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              : GlyphIcon(
                  AppGlyphs.refresh,
                  size: prism.TonalButtonSize.bar.icon,
                ),
        ),
      ),
    );

    final closedBar = Row(
      children: [
        widget.isPage
            ? AppNavigationButton.back(
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : AppNavigationButton.close(
                onPressed: () => Navigator.of(context).maybePop(),
              ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '字体',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: prism.AppTextStyle.title3.of(context, emphasized: true),
          ),
        ),
        const SizedBox(width: headerActionGap),
        SizedBox(width: prism.TonalButtonSize.bar.button),
        if (showRefresh) ...[
          const SizedBox(width: headerActionGap),
          refreshButton,
        ],
      ],
    );

    final header = SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: SizedBox(
          height: prism.TonalButtonSize.bar.button,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedOpacity(
                opacity: _searching ? 0 : 1,
                duration: AppMotion.short,
                curve: AppMotion.emphasized,
                child: IgnorePointer(
                  ignoring: _searching,
                  child: ExcludeSemantics(
                    excluding: _searching,
                    child: closedBar,
                  ),
                ),
              ),
              Positioned.fill(
                child: ExpandingHeaderSearch(
                  title: '字体',
                  hint: '搜索字体名称',
                  tooltip: '搜索字体',
                  collapsedContent: const SizedBox.shrink(),
                  closedEndInset: showRefresh
                      ? headerActionGap + prism.TonalButtonSize.bar.button
                      : 0,
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  expanded: _searching,
                  onOpen: _openSearch,
                  onClose: _closeSearch,
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final topInset =
        MediaQuery.paddingOf(context).top + prism.pageToolbarHeight;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomArea = widget.isPage ? ShellBottomArea.maybeOf(context) : null;
    final bottomPadding =
        (widget.isPage
            ? math.max(bottomInset, bottomArea?.extent ?? 0.0)
            : bottomInset) +
        24;

    return prism.SurfaceScope(
      level: prism.SurfaceLevel.page,
      child: Material(
        color: pageBg,
        child: prism.FloatingHeaderBody(
          backgroundColor: pageBg,
          header: header,
          body: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _revealPending();
              return false;
            },
            child: CustomScrollView(
              controller: _scrollController,
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: topInset + 4)),
                if (isLoading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                else if (sections.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Text(
                        '没有匹配的字体',
                        style: prism.AppTextStyle.subheadline
                            .of(context)
                            .copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  )
                else ...[
                  for (final (sectionIndex, section) in sections.indexed) ...[
                    if (section.label != null)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverToBoxAdapter(
                          child: prism.ListHeader(title: section.label!),
                        ),
                      )
                    else if (sectionIndex > 0)
                      const SliverToBoxAdapter(child: SizedBox(height: 12)),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: prism.SliverPrismList(
                        listController: sectionIndex == location?.section
                            ? _revealController
                            : null,
                        itemCount: section.items.length,
                        itemBuilder: (context, index) {
                          final item = section.items[index];
                          return _buildChoiceRow(
                            context,
                            section,
                            item,
                            index,
                            isSelected: item == selected,
                            isRevealTarget:
                                sectionIndex == location?.section &&
                                index == location?.index,
                          );
                        },
                      ),
                    ),
                  ],
                ],
                if (lowerQuery.isEmpty) ...[
                  const SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: prism.ListHeader(title: '字体文件'),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: prism.generateGroup([
                        prism.DecorationListItem(
                          key: const ValueKey('app-font-import'),
                          title: const Text('导入本地字体文件'),
                          subtitle: Text(
                            fontSettings.hasCustomFont
                                ? fontSettings.customFontName!
                                : 'TTF / OTF',
                          ),
                          trailing: GlyphIcon(
                            AppGlyphs.importFile,
                            size: 20,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          onPressed: _importFont,
                        ),
                        if (fontSettings.hasCustomFont)
                          prism.DecorationListItem(
                            key: const ValueKey('app-font-reset'),
                            title: const Text('移除导入的字体'),
                            trailing: GlyphIcon(
                              AppGlyphs.delete,
                              size: 20,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            onPressed: _resetCustomFont,
                          ),
                      ]),
                    ),
                  ),
                ],
                SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Laying out a font family for the first time loads it on the UI thread,
/// longer for a large CJK one, so each name switches to its own family on a
/// frame of its own and never while the list or route is moving.
class _FontLabel extends StatefulWidget {
  const _FontLabel({required this.family, required this.child});

  final String family;
  final Widget child;

  @override
  State<_FontLabel> createState() => _FontLabelState();
}

class _FontLabelState extends State<_FontLabel> {
  static final _shown = <String>{};
  static final _waiting = Queue<_FontLabelState>();
  static var _scheduled = false;

  bool get _isShown => _shown.contains(widget.family);

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void didUpdateWidget(_FontLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.family != widget.family) {
      _request();
    }
  }

  @override
  void dispose() {
    _waiting.remove(this);
    super.dispose();
  }

  void _request() {
    if (_isShown || _waiting.contains(this)) return;
    _waiting.add(this);
    _schedule();
  }

  static void _schedule() {
    if (_scheduled || _waiting.isEmpty) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback(_showNext)
      ..ensureVisualUpdate();
  }

  static void _showNext(Duration _) {
    final next = _waiting.firstOrNull;
    if (next != null && next.mounted) {
      if (prism.isRouteMoving(next.context)) {
        SchedulerBinding.instance.addPostFrameCallback(_showNext);
        return;
      }
      final scrollPosition = Scrollable.maybeOf(next.context)?.position;
      if (scrollPosition?.isScrollingNotifier.value ?? false) {
        SchedulerBinding.instance
          ..addPostFrameCallback(_showNext)
          ..ensureVisualUpdate();
        return;
      }
    }
    _scheduled = false;
    while (_waiting.isNotEmpty) {
      final label = _waiting.removeFirst();
      if (!label.mounted || label._isShown) continue;
      _shown.add(label.widget.family);
      label.setState(() {});
      break;
    }
    _schedule();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isShown) return widget.child;
    final locales =
        View.maybeOf(context)?.platformDispatcher.locales ??
        WidgetsBinding.instance.platformDispatcher.locales;
    return DefaultTextStyle.merge(
      style: TextStyle(
        fontFamily: widget.family,
        fontFamilyFallback: AppTheme.fontFallbackFor(
          platform: Theme.of(context).platform,
          locales: locales,
          fontFamily: widget.family,
        ),
      ),
      child: widget.child,
    );
  }
}
