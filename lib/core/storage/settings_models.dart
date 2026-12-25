import 'package:flutter/material.dart';

import '../api/dio_factory.dart';
import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../../theme/color_style.dart';
import '../../theme/liquid_glass_mode.dart';
import '../../theme/seed_palette.dart';
import 'base_url.dart';

const kLyricFontWeightMin = 100.0;
const kLyricFontWeightMax = 1000.0;
const kLyricFontWeightDefault = 200.0;
const kLyricFontSizeMin = 16.0;
const kLyricFontSizeMax = 56.0;
const kLyricFontSizeDefault = 28.0;

double normalizeLyricFontWeight(double value) =>
    (value.clamp(kLyricFontWeightMin, kLyricFontWeightMax) / 100)
        .roundToDouble() *
    100;

double normalizeLyricFontSize(double value) =>
    value.clamp(kLyricFontSizeMin, kLyricFontSizeMax).roundToDouble();

const List<MusicSource> kDefaultDiscoverySourceOrder = <MusicSource>[
  MusicSource.wy,
  MusicSource.tx,
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.mg,
  MusicSource.qs,
];

enum AppNavigationMode {
  native('native', '原生底栏', '系统风格底部导航栏搭配悬浮播放条'),
  floatingCapsule('floating_capsule', '悬浮胶囊', '液态悬浮底栏，支持拖拽跟随和弹性选中动画');

  const AppNavigationMode(this.code, this.label, this.description);

  final String code;
  final String label;
  final String description;

  // Kept as source-compatible aliases for older integrations and persisted
  // settings. They are intentionally absent from [values], so the settings
  // UI only exposes the two supported shell layouts.
  static const AppNavigationMode singleCapsule =
      AppNavigationMode.floatingCapsule;
  static const AppNavigationMode dualCapsule =
      AppNavigationMode.floatingCapsule;

  static AppNavigationMode fromCode(String? code) {
    if (code == 'single_capsule' || code == 'dual_capsule') {
      return AppNavigationMode.floatingCapsule;
    }
    for (final mode in values) {
      if (mode.code == code) return mode;
    }
    return floatingCapsule;
  }
}

@immutable
class AppSettings {
  const AppSettings({
    required this.downloadDir,
    this.downloadFileNameFormat = DownloadFileNameFormat.artistTitle,
    required this.localMusicDirs,
    this.useBuiltInSourceFilePicker = false,
    required this.themeMode,
    required this.themeSeed,
    this.themePalette = SeedPalette.defaultColors,
    required this.colorStyle,
    required this.useDynamicColor,
    this.liquidGlassMode = LiquidGlassMode.standard,
    this.desktopSidebarBlur = false,
    this.desktopMinimizeOnExit = true,
    this.desktopAudioFileAssociation = true,
    this.playlistArtworkColorsEnabled = true,
    required this.flowingLightEnabled,
    this.lyricViewBlurDisabled = false,
    this.squareAlbumCoverEnabled = false,
    this.immersivePlayerEnabled = false,
    this.lyricFontWeight = kLyricFontWeightDefault,
    this.lyricFontSize = kLyricFontSizeDefault,
    required this.carPadModeEnabled,
    this.carDisplayEnabled = false,
    this.carDisplaySize = 1.0,
    this.autoPlayOnStartup = false,
    this.skipStartupScreen = false,
    this.checkForUpdatesOnStartup = true,
    required this.navigationMode,
    required this.networkAdapterMode,
    this.appleMusicStorefront = AppleMusicStorefront.hk,
    this.appleMusicService = AppleMusicService.ceru,
    required this.enabledSearchSources,
    this.defaultSearchSource = MusicSource.all,
    this.replaceQueueOnSearchPlay = true,
    required this.discoverySourceOrder,
    this.platformButtonOnLeft = false,
    required this.onlinePlaybackQuality,
    required this.batchDownloadQuality,
    required this.showMiniLyrics,
    this.grooveShiftEnabled = false,
    required this.allowMixWithOthers,
    required this.bluetoothLyricEnabled,
    required this.bluetoothFullLyricEnabled,
    required this.bluetoothLyricNoticeSeen,
    required this.debugMode,
  });

  final String downloadDir;
  final DownloadFileNameFormat downloadFileNameFormat;
  final List<String> localMusicDirs;
  String get localMusicDir => localMusicDirs.first;
  final bool useBuiltInSourceFilePicker;
  final ThemeMode themeMode;
  final Color themeSeed;
  final List<int> themePalette;
  final AppColorStyle colorStyle;
  final bool useDynamicColor;
  final LiquidGlassMode liquidGlassMode;
  final bool desktopSidebarBlur;
  final bool desktopMinimizeOnExit;
  final bool desktopAudioFileAssociation;
  final bool playlistArtworkColorsEnabled;

  /// Whether the regular player backdrop animates its extracted colors.
  final bool flowingLightEnabled;
  final bool lyricViewBlurDisabled;
  final bool squareAlbumCoverEnabled;
  final bool immersivePlayerEnabled;
  final double lyricFontWeight;
  final double lyricFontSize;

  /// Uses the split album-and-lyrics player layout on car displays and pads.
  /// This is deliberately manual so ordinary large screens retain phone UI.
  final bool carPadModeEnabled;

  /// Device-local car adaptation, independent of the existing Pad preference.
  /// Deliberately excluded from appearance sync to other devices.
  final bool carDisplayEnabled;
  final double carDisplaySize;
  final bool autoPlayOnStartup;
  final bool skipStartupScreen;
  final bool checkForUpdatesOnStartup;
  final AppNavigationMode navigationMode;
  bool get useNativeNavigation => navigationMode == AppNavigationMode.native;
  final NetworkAdapterMode networkAdapterMode;
  final AppleMusicStorefront appleMusicStorefront;
  final AppleMusicService appleMusicService;
  final Set<MusicSource> enabledSearchSources;
  final MusicSource defaultSearchSource;

  MusicSource effectiveDefaultSearchSource(Set<MusicSource> availableSources) =>
      availableSources.contains(defaultSearchSource)
      ? defaultSearchSource
      : MusicSource.all;

  /// Applies to song search results in discovery, libraries and collections.
  final bool replaceQueueOnSearchPlay;
  final List<MusicSource> discoverySourceOrder;
  final bool platformButtonOnLeft;
  final OnlinePlaybackQuality onlinePlaybackQuality;
  final OnlinePlaybackQuality batchDownloadQuality;
  final bool showMiniLyrics;

  /// Whether playback should avoid taking exclusive audio focus so other apps
  /// can continue playing at the same time.
  final bool grooveShiftEnabled;
  final bool allowMixWithOthers;
  final bool bluetoothLyricEnabled;
  final bool bluetoothFullLyricEnabled;
  final bool bluetoothLyricNoticeSeen;
  final bool debugMode;

  ({bool flowingLight, bool immersive}) resolvePlayerEffects({
    bool? flowingLight,
    bool? immersive,
  }) {
    // An explicit choice replaces the current effect. If a legacy backup
    // enables both, keep immersive, which already took precedence on screen.
    final useImmersive =
        immersive ?? (immersivePlayerEnabled && flowingLight != true);
    return (
      flowingLight: !useImmersive && (flowingLight ?? flowingLightEnabled),
      immersive: useImmersive,
    );
  }

  AppSettings copyWith({
    String? downloadDir,
    DownloadFileNameFormat? downloadFileNameFormat,
    String? localMusicDir,
    List<String>? localMusicDirs,
    bool? useBuiltInSourceFilePicker,
    ThemeMode? themeMode,
    Color? themeSeed,
    List<int>? themePalette,
    AppColorStyle? colorStyle,
    bool? useDynamicColor,
    LiquidGlassMode? liquidGlassMode,
    bool? desktopSidebarBlur,
    bool? desktopMinimizeOnExit,
    bool? desktopAudioFileAssociation,
    bool? playlistArtworkColorsEnabled,
    bool? flowingLightEnabled,
    bool? lyricViewBlurDisabled,
    bool? squareAlbumCoverEnabled,
    bool? immersivePlayerEnabled,
    double? lyricFontWeight,
    double? lyricFontSize,
    bool? carPadModeEnabled,
    bool? carDisplayEnabled,
    double? carDisplaySize,
    bool? autoPlayOnStartup,
    bool? skipStartupScreen,
    bool? checkForUpdatesOnStartup,
    AppNavigationMode? navigationMode,
    bool? useNativeNavigation,
    NetworkAdapterMode? networkAdapterMode,
    AppleMusicStorefront? appleMusicStorefront,
    AppleMusicService? appleMusicService,
    Set<MusicSource>? enabledSearchSources,
    MusicSource? defaultSearchSource,
    bool? replaceQueueOnSearchPlay,
    List<MusicSource>? discoverySourceOrder,
    bool? platformButtonOnLeft,
    OnlinePlaybackQuality? onlinePlaybackQuality,
    OnlinePlaybackQuality? batchDownloadQuality,
    bool? showMiniLyrics,
    bool? grooveShiftEnabled,
    bool? allowMixWithOthers,
    bool? bluetoothLyricEnabled,
    bool? bluetoothFullLyricEnabled,
    bool? bluetoothLyricNoticeSeen,
    bool? debugMode,
  }) => AppSettings(
    downloadDir: downloadDir ?? this.downloadDir,
    downloadFileNameFormat:
        downloadFileNameFormat ?? this.downloadFileNameFormat,
    localMusicDirs:
        localMusicDirs ??
        (localMusicDir != null ? [localMusicDir] : this.localMusicDirs),
    useBuiltInSourceFilePicker:
        useBuiltInSourceFilePicker ?? this.useBuiltInSourceFilePicker,
    themeMode: themeMode ?? this.themeMode,
    themeSeed: themeSeed ?? this.themeSeed,
    themePalette: themePalette ?? this.themePalette,
    colorStyle: colorStyle ?? this.colorStyle,
    useDynamicColor: useDynamicColor ?? this.useDynamicColor,
    liquidGlassMode: liquidGlassMode ?? this.liquidGlassMode,
    desktopSidebarBlur: desktopSidebarBlur ?? this.desktopSidebarBlur,
    desktopMinimizeOnExit:
        desktopMinimizeOnExit ?? this.desktopMinimizeOnExit,
    desktopAudioFileAssociation:
        desktopAudioFileAssociation ?? this.desktopAudioFileAssociation,
    playlistArtworkColorsEnabled:
        playlistArtworkColorsEnabled ?? this.playlistArtworkColorsEnabled,
    flowingLightEnabled: flowingLightEnabled ?? this.flowingLightEnabled,
    lyricViewBlurDisabled: lyricViewBlurDisabled ?? this.lyricViewBlurDisabled,
    squareAlbumCoverEnabled:
        squareAlbumCoverEnabled ?? this.squareAlbumCoverEnabled,
    immersivePlayerEnabled:
        immersivePlayerEnabled ?? this.immersivePlayerEnabled,
    lyricFontWeight: lyricFontWeight ?? this.lyricFontWeight,
    lyricFontSize: lyricFontSize ?? this.lyricFontSize,
    carPadModeEnabled: carPadModeEnabled ?? this.carPadModeEnabled,
    carDisplayEnabled: carDisplayEnabled ?? this.carDisplayEnabled,
    carDisplaySize: carDisplaySize ?? this.carDisplaySize,
    autoPlayOnStartup: autoPlayOnStartup ?? this.autoPlayOnStartup,
    skipStartupScreen: skipStartupScreen ?? this.skipStartupScreen,
    checkForUpdatesOnStartup:
        checkForUpdatesOnStartup ?? this.checkForUpdatesOnStartup,
    navigationMode:
        navigationMode ??
        (useNativeNavigation != null
            ? (useNativeNavigation
                  ? AppNavigationMode.native
                  : AppNavigationMode.floatingCapsule)
            : this.navigationMode),
    networkAdapterMode: networkAdapterMode ?? this.networkAdapterMode,
    appleMusicStorefront: appleMusicStorefront ?? this.appleMusicStorefront,
    appleMusicService: appleMusicService ?? this.appleMusicService,
    enabledSearchSources: enabledSearchSources ?? this.enabledSearchSources,
    defaultSearchSource: defaultSearchSource ?? this.defaultSearchSource,
    replaceQueueOnSearchPlay:
        replaceQueueOnSearchPlay ?? this.replaceQueueOnSearchPlay,
    discoverySourceOrder: discoverySourceOrder ?? this.discoverySourceOrder,
    platformButtonOnLeft: platformButtonOnLeft ?? this.platformButtonOnLeft,
    onlinePlaybackQuality: onlinePlaybackQuality ?? this.onlinePlaybackQuality,
    batchDownloadQuality: batchDownloadQuality ?? this.batchDownloadQuality,
    showMiniLyrics: showMiniLyrics ?? this.showMiniLyrics,
    grooveShiftEnabled: grooveShiftEnabled ?? this.grooveShiftEnabled,
    allowMixWithOthers: allowMixWithOthers ?? this.allowMixWithOthers,
    bluetoothLyricEnabled: bluetoothLyricEnabled ?? this.bluetoothLyricEnabled,
    bluetoothFullLyricEnabled:
        bluetoothFullLyricEnabled ?? this.bluetoothFullLyricEnabled,
    bluetoothLyricNoticeSeen:
        bluetoothLyricNoticeSeen ?? this.bluetoothLyricNoticeSeen,
    debugMode: debugMode ?? this.debugMode,
  );

  static const AppSettings fallback = AppSettings(
    downloadDir: kDefaultDownloadDir,
    localMusicDirs: [kDefaultDownloadDir],
    themeMode: ThemeMode.system,
    themeSeed: SeedPalette.defaultSeed,
    colorStyle: AppColorStyle.fallback,
    useDynamicColor: false,
    flowingLightEnabled: true,
    carPadModeEnabled: false,
    autoPlayOnStartup: false,
    skipStartupScreen: false,
    navigationMode: AppNavigationMode.floatingCapsule,
    networkAdapterMode: NetworkAdapterMode.system,
    enabledSearchSources: kDefaultEnabledSearchSources,
    replaceQueueOnSearchPlay: true,
    discoverySourceOrder: kDefaultDiscoverySourceOrder,
    onlinePlaybackQuality: OnlinePlaybackQuality.highest,
    batchDownloadQuality: OnlinePlaybackQuality.highest,
    showMiniLyrics: true,
    allowMixWithOthers: false,
    bluetoothLyricEnabled: false,
    bluetoothFullLyricEnabled: false,
    bluetoothLyricNoticeSeen: false,
    debugMode: false,
  );
}
