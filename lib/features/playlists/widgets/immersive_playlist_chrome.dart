import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/artwork_colors.dart';
import '../../../core/ui/container_transform.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../core/ui/cover_placeholder.dart';
import '../../../core/ui/route_settle.dart';
import '../../../core/ui/widgets/app_navigation_button.dart';
import '../../../core/ui/widgets/spring_artwork_hero.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/app_theme.dart';
import '../../shell/widgets/scrolling_page_header.dart';

ImageProvider<Object>? networkPlaylistArtworkProvider(
  String? rawUrl, {
  int size = 1200,
}) {
  final url = CoverImageSource.normalizeUrl(rawUrl, size: size);
  if (url == null || url.isEmpty) return null;
  return CachedNetworkImageProvider(
    url,
    headers: CoverImageSource.headersFor(url),
  );
}

class PlaylistArtworkTheme extends ConsumerStatefulWidget {
  const PlaylistArtworkTheme({
    super.key,
    required this.artworkProvider,
    required this.cacheKey,
    required this.child,
    this.immersiveStatusBar = true,
  });

  final ImageProvider<Object>? artworkProvider;
  final String cacheKey;
  final Widget child;

  /// true = 状态栏图标恒用浅色（压在头图暗色 scrim 上）；
  /// false = 跟随主题亮度（宽屏分栏没有头图垫底）。
  final bool immersiveStatusBar;

  @override
  ConsumerState<PlaylistArtworkTheme> createState() =>
      _PlaylistArtworkThemeState();
}

typedef _ArtworkSchemeCacheKey = ({
  String cacheKey,
  ImageProvider<Object> provider,
  Brightness brightness,
});

class _PlaylistArtworkThemeState extends ConsumerState<PlaylistArtworkTheme> {
  static const _schemeCacheLimit = 48;
  static final Map<_ArtworkSchemeCacheKey, ColorScheme> _resolvedSchemes = {};
  static final Map<_ArtworkSchemeCacheKey, Future<ColorScheme?>>
  _pendingSchemes = {};

  ColorScheme? _scheme;
  _ArtworkSchemeCacheKey? _activeRequestKey;

  /// 由 [_scheme] 生成的主题。构建完整 ThemeData 不便宜，页面每次重建
  /// （搜索输入、收藏状态）都重新生成会白白多花一截构建时间。
  ({ColorScheme scheme, TextTheme textTheme, ThemeData theme})? _artworkTheme;

  ThemeData _themeFor(ColorScheme scheme, TextTheme textTheme) {
    final cached = _artworkTheme;
    if (cached != null &&
        identical(cached.scheme, scheme) &&
        identical(cached.textTheme, textTheme)) {
      return cached.theme;
    }
    final theme = ThemeData.localize(AppTheme.fromScheme(scheme), textTheme);
    _artworkTheme = (scheme: scheme, textTheme: textTheme, theme: theme);
    return theme;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveScheme();
  }

  @override
  void didUpdateWidget(covariant PlaylistArtworkTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.artworkProvider != widget.artworkProvider) {
      _activeRequestKey = null;
      _resolveScheme();
    }
  }

  void _resolveScheme() {
    if (!ref.read(settingsProvider).playlistArtworkColorsEnabled) {
      _activeRequestKey = null;
      _scheme = null;
      return;
    }
    final base = Theme.of(context).colorScheme;
    final provider = widget.artworkProvider;
    if (provider == null) {
      _activeRequestKey = null;
      _scheme = null;
      return;
    }
    final requestKey = (
      cacheKey: widget.cacheKey,
      provider: provider,
      brightness: base.brightness,
    );
    if (_activeRequestKey == requestKey) return;
    _activeRequestKey = requestKey;

    final resolved = _resolvedSchemes[requestKey];
    if (resolved != null) {
      _scheme = resolved;
      return;
    }
    if (_scheme?.brightness != base.brightness) {
      _scheme = null;
    }

    _makeSchemeCacheRoom(requestKey);
    final future = _pendingSchemes.putIfAbsent(
      requestKey,
      () => _loadScheme(provider, base.brightness),
    );
    future.then(
      (scheme) {
        if (identical(_pendingSchemes[requestKey], future)) {
          _pendingSchemes.remove(requestKey);
          if (scheme != null) _resolvedSchemes[requestKey] = scheme;
        }
        void apply() {
          if (!mounted || _activeRequestKey != requestKey) return;
          setState(() => _scheme = scheme);
        }

        if (!mounted || _activeRequestKey != requestKey) return;
        // 主题插值会逐帧重建整页，不与进入动画叠在一起。
        if (!deferUntilRouteSettled(context, apply)) apply();
      },
      onError: (_) {
        if (identical(_pendingSchemes[requestKey], future)) {
          _pendingSchemes.remove(requestKey);
        }
        if (!mounted || _activeRequestKey != requestKey) return;
        setState(() => _scheme = null);
      },
    );
  }

  static Future<ColorScheme?> _loadScheme(
    ImageProvider<Object> provider,
    Brightness brightness,
  ) async {
    final colors = await loadArtworkColors(provider);
    if (colors == null) return null;
    var seed = colors.accent ?? colors.baseColor;
    // Keep monochrome covers neutral, as the player controls do. The flow
    // palette gives them a small artificial saturation for its animation.
    if (HSLColor.fromColor(seed).saturation <= 0.22) seed = colors.baseColor;
    return ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      contrastLevel: 0.1,
    );
  }

  static void _makeSchemeCacheRoom(_ArtworkSchemeCacheKey requestKey) {
    if (_resolvedSchemes.containsKey(requestKey) ||
        _pendingSchemes.containsKey(requestKey)) {
      return;
    }
    while (_resolvedSchemes.length + _pendingSchemes.length >=
        _schemeCacheLimit) {
      if (_resolvedSchemes.isNotEmpty) {
        _resolvedSchemes.remove(_resolvedSchemes.keys.first);
      } else {
        _pendingSchemes.remove(_pendingSchemes.keys.first);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ref.watch(
      settingsProvider.select((s) => s.playlistArtworkColorsEnabled),
    );
    ref.listen<bool>(
      settingsProvider.select((s) => s.playlistArtworkColorsEnabled),
      (_, next) {
        _activeRequestKey = null;
        _scheme = null;
        if (next) _resolveScheme();
      },
    );
    final baseTheme = Theme.of(context);
    final theme = enabled && _scheme != null
        ? _themeFor(_scheme!, baseTheme.textTheme)
        : baseTheme;
    final scheme = theme.colorScheme;
    final onDarkSurface =
        widget.immersiveStatusBar ||
        ThemeData.estimateBrightnessForColor(scheme.surface) == Brightness.dark;
    return AnimatedTheme(
      data: theme,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.long,
      curve: AppMotion.emphasized,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: onDarkSurface
              ? Brightness.light
              : Brightness.dark,
          statusBarBrightness: onDarkSurface
              ? Brightness.dark
              : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              ThemeData.estimateBrightnessForColor(scheme.surface) ==
                  Brightness.dark
              ? Brightness.light
              : Brightness.dark,
        ),
        child: widget.child,
      ),
    );
  }
}

class ImmersivePlaylistHeader extends StatelessWidget {
  const ImmersivePlaylistHeader({
    super.key,
    required this.artworkProvider,
    required this.topBar,
    this.artworkLoading = false,
    this.artworkHeroTag,
    this.showTopBar = true,
  });

  final ImageProvider<Object>? artworkProvider;
  final Widget topBar;
  final bool artworkLoading;
  final Object? artworkHeroTag;
  final bool showTopBar;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = _immersivePlaylistHeaderHeight(context);
    final springHero = ContainerTransformTransition.usesSpringHeroOf(context);
    final artwork = PlaylistArtworkImage(
      provider: artworkProvider,
      loading: artworkLoading,
    );
    // Hero 位于页面顶栏上方，飞行时也要绘制顶栏，才能在落地前接上。
    // showTopBar 只控制头图原位；外置滚动顶栏的页面应传入相同的静态外观。
    // 同一组 widget 会同时出现在两棵子树里，所以 [topBar] 不能带 GlobalKey。
    final overlays = <Widget>[
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: [Color(0x4D000000), Color(0x00000000)],
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.55, 0.78, 1],
            colors: [
              Colors.transparent,
              scheme.surface.withValues(alpha: 0.18),
              scheme.surface,
            ],
          ),
        ),
      ),
    ];
    final topBarOverlay = Positioned(left: 0, right: 0, top: 0, child: topBar);

    return SizedBox(
      key: const ValueKey('immersive-playlist-header'),
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (artworkHeroTag case final tag?)
            if (springHero)
              SpringArtworkHero(
                tag: tag,
                child: Stack(
                  fit: StackFit.expand,
                  children: [artwork, ...overlays],
                ),
              )
            else
              Hero(
                tag: tag,
                transitionOnUserGestures: true,
                createRectTween: containerTransformHeroRectTween,
                // 使用 Hero 默认占位保留布局，避免大头图与移动封面同时绘制。
                flightShuttleBuilder:
                    (flightContext, animation, direction, fromHero, toHero) =>
                        buildArtworkHeroFlightShuttle(
                          flightContext,
                          animation,
                          direction,
                          fromHero,
                          toHero,
                          overlay: Stack(
                            fit: StackFit.expand,
                            children: [...overlays, topBarOverlay],
                          ),
                        ),
                child: artwork,
              )
          else
            artwork,
          if (!springHero || artworkHeroTag == null) ...overlays,
          if (showTopBar) topBarOverlay,
        ],
      ),
    );
  }
}

double _immersivePlaylistHeaderHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * 0.4).clamp(320.0, 460.0);

TextStyle _playlistDetailTitleStyle(BuildContext context) =>
    DefaultTextStyle.of(context).style.copyWith(
      color: Theme.of(context).colorScheme.onSurface,
      fontSize: 27,
      height: 1.12,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
    );

/// 图片与大标题滚走后，顶部再淡入单行名称。
class ScrollingImmersivePlaylistBody extends StatelessWidget {
  const ScrollingImmersivePlaylistBody({
    super.key,
    required this.child,
    this.scrollStorageId,
    this.persistScrollOrigin = true,
    this.title = '',
    this.onBack,
    this.topBarBuilder,
  });

  final Widget child;
  final Object? scrollStorageId;
  final bool persistScrollOrigin;
  final String title;
  final VoidCallback? onBack;
  final Widget Function(
    BuildContext context,
    bool onImage,
    bool statusBarOnImage,
    double revealProgress,
  )?
  topBarBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final top = MediaQuery.viewPaddingOf(context).top;
        final headerHeight = _immersivePlaylistHeaderHeight(context);
        final painter =
            TextPainter(
              text: TextSpan(
                text: title,
                style: _playlistDetailTitleStyle(context),
              ),
              maxLines: 2,
              ellipsis: '…',
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              textHeightBehavior: DefaultTextStyle.of(
                context,
              ).textHeightBehavior,
              locale: Localizations.maybeLocaleOf(context),
            )..layout(
              maxWidth: math.min(900, math.max(1, constraints.maxWidth - 40)),
            );
        // 原标题底边进入状态栏遮罩后，再用 32dp 的滚动距离淡入。
        final titleRevealStart = headerHeight + 20 + painter.height - top;
        painter.dispose();
        return ScrollingPageHeader(
          topInset: 0,
          headerBuilder: (context, scrollOffset) {
            final imageEnd = headerHeight - top - 64;
            final revealProgress = Curves.easeOut.transform(
              ((scrollOffset - titleRevealStart) / 32).clamp(0.0, 1.0),
            );
            if (topBarBuilder != null) {
              return topBarBuilder!(
                context,
                scrollOffset < imageEnd,
                scrollOffset < headerHeight,
                revealProgress,
              );
            }
            return ImmersivePlaylistTopBar(
              title: title,
              titleOpacity: title.trim().isEmpty ? 0 : revealProgress,
              showGradient: revealProgress > 0,
              backdropOpacity: revealProgress,
              blurSigma: 24 * revealProgress,
              onImage: scrollOffset < imageEnd,
              statusBarOnImage: scrollOffset < headerHeight,
              onBack: onBack,
            );
          },
          child: ContainerTransformScrollRegion(
            key: ValueKey(('compact-scroll-origin', scrollStorageId)),
            storageId: scrollStorageId == null
                ? null
                : ('compact', scrollStorageId),
            persistScrollOrigin: persistScrollOrigin,
            child: child,
          ),
        );
      },
    );
  }
}

class PlaylistDetailInfo extends StatelessWidget {
  const PlaylistDetailInfo({
    super.key,
    required this.title,
    required this.metadata,
    this.description,
    this.descriptionLoading = false,
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 8),
  });

  final String title;
  final String metadata;
  final String? description;
  final bool descriptionLoading;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final descriptionText = description?.trim() ?? '';
    return ColoredBox(
      key: const ValueKey('playlist-detail-info'),
      color: scheme.surface,
      child: Padding(
        padding: padding,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  key: const ValueKey('playlist-detail-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _playlistDetailTitleStyle(context),
                ),
                const SizedBox(height: 8),
                Text(
                  metadata,
                  key: const ValueKey('playlist-detail-metadata'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  key: const ValueKey('playlist-description-slot'),
                  height: 40,
                  child: descriptionLoading && descriptionText.isEmpty
                      ? const _DescriptionSkeleton()
                      : descriptionText.isEmpty
                      ? null
                      : _DescriptionLongPressTooltip(text: descriptionText),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DescriptionLongPressTooltip extends StatefulWidget {
  const _DescriptionLongPressTooltip({required this.text});

  final String text;

  @override
  State<_DescriptionLongPressTooltip> createState() =>
      _DescriptionLongPressTooltipState();
}

class _DescriptionLongPressTooltipState
    extends State<_DescriptionLongPressTooltip> {
  final GlobalKey<TooltipState> _tooltipKey = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topLeft,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => _tooltipKey.currentState?.ensureTooltipVisible(),
        child: Tooltip(
          key: _tooltipKey,
          message: widget.text,
          triggerMode: TooltipTriggerMode.manual,
          showDuration: const Duration(seconds: 6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              widget.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
                fontSize: 12.5,
                height: 1.42,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DescriptionSkeleton extends StatelessWidget {
  const _DescriptionSkeleton();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Align(
      alignment: Alignment.topLeft,
      child: FractionallySizedBox(
        widthFactor: 0.72,
        child: Container(
          key: const ValueKey('playlist-description-skeleton'),
          height: 32,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ),
    );
  }
}

class ImmersivePlaylistTopBar extends StatelessWidget {
  const ImmersivePlaylistTopBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.onImage = true,
    this.showBack = true,
    this.showGradient = true,
    this.onBack,
    this.titleOpacity = 1,
    this.blurSigma = 0,
    this.backdropOpacity = 1,
    this.statusBarOnImage,
    this.titleContent,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;
  final bool showBack;
  final bool showGradient;
  final VoidCallback? onBack;
  final double titleOpacity;
  final double blurSigma;
  final double backdropOpacity;
  final bool? statusBarOnImage;
  final Widget? titleContent;

  /// true = 压在头图上（白字 + 阴影）；false = 直接放在 surface 上，
  /// 前景跟随主题（宽屏分栏没有头图，白字在浅色主题下不可见）。
  final bool onImage;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.viewPaddingOf(context).top;
    final scheme = Theme.of(context).colorScheme;
    final foreground = onImage ? Colors.white : scheme.onSurface;
    final lightStatusBar =
        (statusBarOnImage ?? onImage) || scheme.brightness == Brightness.dark;
    final back =
        leading ??
        (showBack
            ? AppNavigationButton.back(
                // The button owns a themed surface, even over artwork.
                // Its arrow must follow that surface rather than the title.
                onPressed:
                    onBack ??
                    () {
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
                    },
              )
            : null);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: lightStatusBar
            ? Brightness.light
            : Brightness.dark,
        statusBarBrightness: lightStatusBar
            ? Brightness.dark
            : Brightness.light,
      ),
      child: IconTheme(
        data: IconThemeData(color: foreground),
        child: DefaultTextStyle(
          style: TextStyle(
            color: foreground,
            fontSize: 17,
            fontWeight: FontWeight.w600,
            shadows: onImage
                ? const [Shadow(color: Color(0x85000000), blurRadius: 8)]
                : null,
          ),
          child: Stack(
            children: [
              if (showGradient)
                Positioned.fill(
                  bottom: 14,
                  child: IgnorePointer(
                    child: _PlaylistTopBarBackdrop(
                      onImage: onImage,
                      blurSigma: blurSigma,
                      opacity: backdropOpacity,
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, top + 8, 16, 20),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: back,
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (titleContent != null)
                        Expanded(child: titleContent!)
                      else ...[
                        Expanded(
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: titleOpacity,
                              child: Text(
                                title,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (actions.isEmpty)
                          const SizedBox(width: 44)
                        else
                          FloatingHeaderSurface(
                            onImage: onImage,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: actions,
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaylistTopBarBackdrop extends StatelessWidget {
  const _PlaylistTopBarBackdrop({
    required this.onImage,
    required this.blurSigma,
    required this.opacity,
  });

  final bool onImage;
  final double blurSigma;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final background = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.58, 1],
          colors: onImage
              ? [
                  Colors.black.withValues(alpha: 0.4 * opacity),
                  Colors.black.withValues(alpha: (0x30 / 255) * opacity),
                  Colors.transparent,
                ]
              : [
                  surface.withValues(alpha: 0.96 * opacity),
                  surface.withValues(alpha: 0.82 * opacity),
                  surface.withValues(alpha: 0),
                ],
        ),
      ),
    );
    if (blurSigma <= 0) return background;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: background,
      ),
    );
  }
}

class ImmersiveTopIconButton extends StatelessWidget {
  const ImmersiveTopIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.onImage = true,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  /// 与 [ImmersivePlaylistTopBar.onImage] 同义。
  final bool onImage;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 44,
      child: prism.IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        style: prism.ButtonStyle.from(
          foregroundColor: onImage ? Colors.white : scheme.onSurfaceVariant,
          disabledForegroundColor: onImage
              ? Colors.white.withValues(alpha: 0.38)
              : scheme.onSurface.withValues(alpha: 0.34),
          backgroundColor: Colors.transparent,
        ),
        icon: Icon(icon, size: 20),
      ),
    );
  }
}

/// 头图/封面卡片共用的封面渲染：null → 占位，loading → 骨架，
/// 加载中淡入、失败回落占位。
class PlaylistArtworkImage extends StatelessWidget {
  const PlaylistArtworkImage({
    super.key,
    required this.provider,
    required this.loading,
  });

  final ImageProvider<Object>? provider;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final provider = this.provider;
    if (provider == null) {
      return loading
          ? const CoverLoadingSkeleton()
          : const CoverUnavailablePlaceholder(iconSize: 56);
    }
    return Image(
      image: provider,
      fit: BoxFit.cover,
      alignment: Alignment.center,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        return Stack(
          fit: StackFit.expand,
          children: [
            const CoverLoadingSkeleton(),
            AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: AppMotion.medium,
              curve: AppMotion.emphasizedDecelerate,
              child: child,
            ),
          ],
        );
      },
      errorBuilder: (_, _, _) =>
          const CoverUnavailablePlaceholder(iconSize: 56),
    );
  }
}
