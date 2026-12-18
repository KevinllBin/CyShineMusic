import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/desktop_window_service.dart';
import '../services/storage_location.dart';
import '../services/saf_storage.dart';
import '../api/dio_factory.dart';
import '../models/enums.dart';
import '../../theme/color_style.dart';
import '../../theme/liquid_glass_mode.dart';
import '../../theme/seed_palette.dart';
import 'base_url.dart';

export 'base_url.dart';

bool get _usesWindowsDefaultDirectories =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Synchronous platform default download directory:
/// Windows uses the user's Music library (`FOLDERID_Music` when resolved, or
/// `%USERPROFILE%\Music`), while mobile platforms keep [kDefaultDownloadDir].
String defaultDownloadDir() {
  if (!_usesWindowsDefaultDirectories) return kDefaultDownloadDir;
  final cached = DesktopWindowService.cachedMusicDirectory?.trim();
  if (cached != null && cached.isNotEmpty) {
    return normalizeStorageLocation(cached);
  }
  return _windowsFallbackMusicDir() ?? kDefaultDownloadDir;
}

/// Resolves the platform default download directory, querying Windows's
/// `FOLDERID_Music` known folder when available so user-relocated Music
/// folders are respected.
Future<String> resolveDefaultDownloadDir() async {
  if (!_usesWindowsDefaultDirectories) return kDefaultDownloadDir;
  final resolved = await DesktopWindowService.getMusicDirectory();
  if (resolved != null && resolved.trim().isNotEmpty) {
    return normalizeStorageLocation(resolved);
  }
  return defaultDownloadDir();
}

String? _windowsFallbackMusicDir() {
  final userProfile = Platform.environment['USERPROFILE']?.trim();
  if (userProfile != null && userProfile.isNotEmpty) {
    return normalizeStorageLocation(p.windows.join(userProfile, 'Music'));
  }
  final homeDrive = Platform.environment['HOMEDRIVE']?.trim();
  final homePath = Platform.environment['HOMEPATH']?.trim();
  if (homeDrive != null &&
      homeDrive.isNotEmpty &&
      homePath != null &&
      homePath.isNotEmpty) {
    return normalizeStorageLocation(
      p.windows.join('$homeDrive$homePath', 'Music'),
    );
  }
  final home = Platform.environment['HOME']?.trim();
  if (home != null && home.isNotEmpty) {
    return normalizeStorageLocation(p.windows.join(home, 'Music'));
  }
  return null;
}

const String _kDownloadDirKey = 'download_dir';
const String _kDownloadFileNameFormatKey = 'download_file_name_format';
const String _kLocalMusicDirKey = 'local_music_dir';
const String _kLocalMusicDirsKey = 'local_music_dirs';
const String _kUseBuiltInSourceFilePickerKey =
    'use_built_in_source_file_picker';
const String _kThemeModeKey = 'theme_mode';
const String _kThemeSeedKey = 'theme_seed_argb';
const String _kThemePaletteKey = 'theme_palette';
const String _kColorStyleKey = 'theme_color_style';
const String _kUseDynamicColorKey = 'use_dynamic_color';
const String _kLiquidGlassModeKey = 'liquid_glass_mode';
const String _kDesktopSidebarBlurKey = 'desktop_sidebar_blur';
const String _kDesktopMinimizeOnExitKey = 'desktop_minimize_on_exit';
const String _kPlaylistArtworkColorsEnabledKey =
    'playlist_artwork_colors_enabled';
const String _kFlowingLightEnabledKey = 'flowing_light_enabled';
const String _kLyricViewBlurDisabledKey = 'lyric_view_blur_disabled';
const String _kSquareAlbumCoverEnabledKey = 'square_album_cover_enabled';
const String _kImmersivePlayerEnabledKey = 'immersive_player_enabled';
const String _kLyricFontWeightKey = 'lyric_font_weight';
const String _kLyricFontSizeKey = 'lyric_font_size';
const String _kCarPadModeEnabledKey = 'car_pad_mode_enabled';
const String _kCarDisplayEnabledKey = 'car_display_enabled';
const String _kCarDisplaySizeKey = 'car_display_size';
const String _kAutoPlayOnStartupKey = 'auto_play_on_startup';
const String _kSkipStartupScreenKey = 'skip_startup_screen';
const String _kCheckForUpdatesOnStartupKey = 'check_for_updates_on_startup';
const String _kUseNativeNavigationKey = 'use_native_navigation';
const String _kNavigationModeKey = 'navigation_mode';
const String _kNetworkAdapterModeKey = 'network_adapter_mode';
const String _kEnabledSearchSourcesKey = 'enabled_search_source_codes';
const String _kQishuiSearchAddedKey = 'qishui_search_added_v1';
const String _kAppleMusicSearchAddedKey = 'apple_music_search_added_v1';
const String _kDefaultSearchSourceKey = 'default_search_source';
const String _kReplaceQueueOnSearchPlayKey = 'replace_queue_on_search_play';
const String _kDiscoverySourceOrderKey = 'discovery_source_order';
const String _kPlatformButtonOnLeftKey = 'platform_button_on_left';
const String _kOnlinePlaybackQualityKey = 'online_playback_quality';
const String _kBatchDownloadQualityKey = 'batch_download_quality';
const String _kShowMiniLyricsKey = 'show_mini_lyrics';
const String _kGrooveShiftEnabledKey = 'groove_shift_enabled';
const String _kAllowMixWithOthersKey = 'allow_mix_with_others';
const String _kBluetoothLyricEnabledKey = 'bluetooth_lyric_enabled';
const String _kBluetoothFullLyricEnabledKey = 'bluetooth_full_lyric_enabled';
const String _kBluetoothLyricNoticeSeenKey = 'bluetooth_lyric_notice_seen';
const String _kDebugModeKey = 'debug_mode';
const String _kLegacyBaseUrlKey = 'base_url';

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

  ({bool flowingLight, bool immersive}) _resolvePlayerEffects({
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

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('Override sharedPreferencesProvider before runApp');
});

class SettingsNotifier extends Notifier<AppSettings> {
  late SharedPreferences _prefs;

  @override
  AppSettings build() {
    _prefs = ref.read(sharedPreferencesProvider);
    hydrateNetworkAdapterPreference(_prefs);
    SafStorage.loadLabels(_prefs);
    if (_prefs.containsKey(_kLegacyBaseUrlKey)) {
      unawaited(_prefs.remove(_kLegacyBaseUrlKey));
    }
    final fallbackDownloadDir = defaultDownloadDir();
    final storedDownloadDir = _prefs.getString(_kDownloadDirKey);
    final isStaleAndroidDefault =
        _usesWindowsDefaultDirectories &&
        fallbackDownloadDir != kDefaultDownloadDir &&
        storedDownloadDir != null &&
        normalizeStorageLocation(storedDownloadDir) == kDefaultDownloadDir;
    final downloadDir =
        (storedDownloadDir == null ||
            storedDownloadDir.trim().isEmpty ||
            isStaleAndroidDefault)
        ? fallbackDownloadDir
        : storedDownloadDir;
    if (isStaleAndroidDefault) {
      unawaited(_prefs.setString(_kDownloadDirKey, downloadDir));
    }
    var enabledSearchSources = decodeEnabledSearchSources(
      _prefs.getStringList(_kEnabledSearchSourcesKey),
    );
    // Add newly supported search platforms once so users can disable them later.
    final addQishui = _prefs.getBool(_kQishuiSearchAddedKey) != true;
    final addAppleMusic = _prefs.getBool(_kAppleMusicSearchAddedKey) != true;
    if (addQishui || addAppleMusic) {
      enabledSearchSources = Set.unmodifiable({
        ...enabledSearchSources,
        if (addQishui) MusicSource.qs,
        if (addAppleMusic) MusicSource.am,
      });
      unawaited(
        _prefs.setStringList(_kEnabledSearchSourcesKey, [
          for (final source in enabledSearchSources) source.code,
        ]),
      );
      if (addQishui) unawaited(_prefs.setBool(_kQishuiSearchAddedKey, true));
      if (addAppleMusic) {
        unawaited(_prefs.setBool(_kAppleMusicSearchAddedKey, true));
      }
    }
    final defaultSearchSource = MusicSource.fromCode(
      _prefs.getString(_kDefaultSearchSourceKey) ?? 'all',
    );
    final storedFlowingLight = _prefs.getBool(_kFlowingLightEnabledKey);
    final playerEffects = AppSettings.fallback._resolvePlayerEffects(
      flowingLight: storedFlowingLight,
      immersive: _prefs.getBool(_kImmersivePlayerEnabledKey),
    );
    if (playerEffects.immersive && storedFlowingLight != false) {
      unawaited(_prefs.setBool(_kFlowingLightEnabledKey, false));
    }
    final storedLocalDirs =
        _prefs.getStringList(_kLocalMusicDirsKey) ??
        [_prefs.getString(_kLocalMusicDirKey) ?? downloadDir];
    final shouldMigrateLocalDirs =
        _usesWindowsDefaultDirectories &&
        fallbackDownloadDir != kDefaultDownloadDir &&
        storedLocalDirs.length == 1 &&
        normalizeStorageLocation(storedLocalDirs.first) == kDefaultDownloadDir;
    final localMusicDirs = _normalizeLocalMusicDirs(
      shouldMigrateLocalDirs ? [downloadDir] : storedLocalDirs,
      fallback: downloadDir,
    );
    if (shouldMigrateLocalDirs) {
      unawaited(_persistLocalMusicDirs(localMusicDirs));
    }
    return AppSettings(
      downloadDir: downloadDir,
      downloadFileNameFormat: DownloadFileNameFormat.fromCode(
        _prefs.getString(_kDownloadFileNameFormatKey),
      ),
      localMusicDirs: localMusicDirs,
      useBuiltInSourceFilePicker:
          _prefs.getBool(_kUseBuiltInSourceFilePickerKey) ?? false,
      themeMode: _decodeThemeMode(_prefs.getString(_kThemeModeKey)),
      themeSeed: Color(
        _prefs.getInt(_kThemeSeedKey) ?? SeedPalette.defaultSeed.toARGB32(),
      ),
      themePalette: List<int>.unmodifiable({
        ...(_prefs
                    .getStringList(_kThemePaletteKey)
                    ?.map(int.tryParse)
                    .whereType<int>() ??
                SeedPalette.defaultColors)
            .where((color) => color >= 0 && color <= 0xFFFFFFFF),
        if (!_prefs.containsKey(_kThemePaletteKey) &&
            _prefs.containsKey(_kThemeSeedKey))
          _prefs.getInt(_kThemeSeedKey)!,
      }),
      colorStyle: AppColorStyle.fromCode(_prefs.getString(_kColorStyleKey)),
      useDynamicColor: _prefs.getBool(_kUseDynamicColorKey) ?? false,
      liquidGlassMode: LiquidGlassMode.fromCode(
        _prefs.getString(_kLiquidGlassModeKey),
      ),
      desktopSidebarBlur: _prefs.getBool(_kDesktopSidebarBlurKey) ?? false,
      desktopMinimizeOnExit:
          _prefs.getBool(_kDesktopMinimizeOnExitKey) ?? true,
      playlistArtworkColorsEnabled:
          _prefs.getBool(_kPlaylistArtworkColorsEnabledKey) ?? true,
      flowingLightEnabled: playerEffects.flowingLight,
      lyricViewBlurDisabled:
          _prefs.getBool(_kLyricViewBlurDisabledKey) ?? false,
      squareAlbumCoverEnabled:
          _prefs.getBool(_kSquareAlbumCoverEnabledKey) ?? false,
      immersivePlayerEnabled: playerEffects.immersive,
      lyricFontWeight: _validLyricFontWeight(_prefs.get(_kLyricFontWeightKey))
          ? normalizeLyricFontWeight(
              (_prefs.get(_kLyricFontWeightKey) as num).toDouble(),
            )
          : kLyricFontWeightDefault,
      lyricFontSize: _validLyricFontSize(_prefs.get(_kLyricFontSizeKey))
          ? normalizeLyricFontSize(
              (_prefs.get(_kLyricFontSizeKey) as num).toDouble(),
            )
          : kLyricFontSizeDefault,
      carPadModeEnabled: _prefs.getBool(_kCarPadModeEnabledKey) ?? false,
      carDisplayEnabled: _prefs.getBool(_kCarDisplayEnabledKey) ?? false,
      carDisplaySize: _decodeCarDisplaySize(
        _prefs.getDouble(_kCarDisplaySizeKey),
      ),
      autoPlayOnStartup: _prefs.getBool(_kAutoPlayOnStartupKey) ?? false,
      skipStartupScreen: _prefs.getBool(_kSkipStartupScreenKey) ?? false,
      checkForUpdatesOnStartup:
          _prefs.getBool(_kCheckForUpdatesOnStartupKey) ?? true,
      navigationMode: _decodeNavigationMode(_prefs),
      networkAdapterMode: NetworkAdapterPreference.current,
      enabledSearchSources: enabledSearchSources,
      defaultSearchSource:
          _canStoreDefaultSearchSource(
            defaultSearchSource,
            enabledSearchSources,
          )
          ? defaultSearchSource
          : MusicSource.all,
      replaceQueueOnSearchPlay:
          _prefs.getBool(_kReplaceQueueOnSearchPlayKey) ?? true,
      discoverySourceOrder: decodeDiscoverySourceOrder(
        _prefs.getStringList(_kDiscoverySourceOrderKey),
      ),
      platformButtonOnLeft: _prefs.getBool(_kPlatformButtonOnLeftKey) ?? false,
      onlinePlaybackQuality: OnlinePlaybackQuality.fromCode(
        _prefs.getString(_kOnlinePlaybackQualityKey),
      ),
      batchDownloadQuality: OnlinePlaybackQuality.fromCode(
        _prefs.getString(_kBatchDownloadQualityKey),
      ),
      showMiniLyrics: _prefs.getBool(_kShowMiniLyricsKey) ?? true,
      grooveShiftEnabled: _prefs.getBool(_kGrooveShiftEnabledKey) ?? false,
      allowMixWithOthers: readAllowMixWithOthersPreference(_prefs),
      bluetoothLyricEnabled:
          _prefs.getBool(_kBluetoothLyricEnabledKey) ?? false,
      bluetoothFullLyricEnabled:
          _prefs.getBool(_kBluetoothFullLyricEnabledKey) ?? false,
      bluetoothLyricNoticeSeen:
          _prefs.getBool(_kBluetoothLyricNoticeSeenKey) ?? false,
      debugMode: _prefs.getBool(_kDebugModeKey) ?? false,
    );
  }

  static AppNavigationMode _decodeNavigationMode(SharedPreferences prefs) {
    final code = prefs.getString(_kNavigationModeKey);
    if (code != null) return AppNavigationMode.fromCode(code);
    return (prefs.getBool(_kUseNativeNavigationKey) ?? false)
        ? AppNavigationMode.native
        : AppNavigationMode.floatingCapsule;
  }

  Future<void> setDownloadDir(String value) async {
    final previousLocalPath = await SafStorage.resolveLocalPath(
      state.downloadDir,
      requireReadable: false,
    );
    final nextLocalPath = await SafStorage.resolveLocalPath(
      value,
      requireReadable: false,
    );
    final localMusicFollowsDownload =
        state.localMusicDirs.length == 1 &&
        (normalizeStorageLocation(state.localMusicDir) ==
                normalizeStorageLocation(state.downloadDir) ||
            (previousLocalPath != null &&
                normalizeStorageLocation(state.localMusicDir) ==
                    normalizeStorageLocation(previousLocalPath)));
    await _prefs.setString(_kDownloadDirKey, value);
    if (localMusicFollowsDownload && nextLocalPath != null) {
      final directories = _normalizeLocalMusicDirs([
        nextLocalPath,
      ], fallback: nextLocalPath);
      await _persistLocalMusicDirs(directories);
      state = state.copyWith(downloadDir: value, localMusicDirs: directories);
    } else {
      state = state.copyWith(downloadDir: value);
    }
  }

  Future<void> setDownloadFileNameFormat(DownloadFileNameFormat format) async {
    await _prefs.setString(_kDownloadFileNameFormatKey, format.code);
    state = state.copyWith(downloadFileNameFormat: format);
  }

  Future<void> setLocalMusicDir(String value) => setLocalMusicDirs([value]);

  Future<void> setLocalMusicDirs(List<String> values) async {
    final directories = _normalizeLocalMusicDirs(
      values,
      fallback: state.downloadDir,
    );
    await _persistLocalMusicDirs(directories);
    state = state.copyWith(localMusicDirs: directories);
  }

  Future<void> _persistLocalMusicDirs(List<String> directories) async {
    await _prefs.setStringList(_kLocalMusicDirsKey, directories);
    await _prefs.setString(_kLocalMusicDirKey, directories.first);
  }

  static List<String> _normalizeLocalMusicDirs(
    List<String> values, {
    required String fallback,
  }) {
    final directories = <String>[];
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) continue;
      final directory = normalizeStorageLocation(trimmed);
      if (directories.any((existing) => existing == directory)) {
        continue;
      }
      directories.add(directory);
    }
    if (directories.isEmpty) {
      final path = fallback.trim().isEmpty
          ? defaultDownloadDir()
          : fallback.trim();
      directories.add(normalizeStorageLocation(path));
    }
    return List.unmodifiable(directories);
  }

  Future<void> setUseBuiltInSourceFilePicker(bool value) async {
    await _prefs.setBool(_kUseBuiltInSourceFilePickerKey, value);
    state = state.copyWith(useBuiltInSourceFilePicker: value);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await _prefs.setString(_kThemeModeKey, _encodeThemeMode(mode));
  }

  Future<void> setThemeSeed(Color color) async {
    await _prefs.setInt(_kThemeSeedKey, color.toARGB32());
    state = state.copyWith(themeSeed: color);
  }

  Future<void> selectThemeColor(Color? color) async {
    if (color != null) await _prefs.setInt(_kThemeSeedKey, color.toARGB32());
    await _prefs.setBool(_kUseDynamicColorKey, color == null);
    state = state.copyWith(themeSeed: color, useDynamicColor: color == null);
  }

  Future<void> saveThemeColor(Color color, {int? replacing}) async {
    final argb = color.toARGB32();
    final palette = [...state.themePalette];
    final index = replacing == null ? -1 : palette.indexOf(replacing);
    if (index >= 0) palette.removeAt(index);
    if (!palette.contains(argb)) {
      palette.insert(index < 0 ? palette.length : index, argb);
    }
    await _prefs.setStringList(
      _kThemePaletteKey,
      palette.map((value) => value.toString()).toList(),
    );
    state = state.copyWith(themePalette: List<int>.unmodifiable(palette));
    if (replacing == null || replacing == state.themeSeed.toARGB32()) {
      await selectThemeColor(color);
    }
  }

  Future<void> deleteThemeColor(int color) async {
    final palette = state.themePalette
        .where((value) => value != color)
        .toList();
    await _prefs.setStringList(
      _kThemePaletteKey,
      palette.map((value) => value.toString()).toList(),
    );
    state = state.copyWith(themePalette: List<int>.unmodifiable(palette));
    if (state.themeSeed.toARGB32() == color) await selectThemeColor(null);
  }

  Future<void> resetThemeColors() async {
    await _prefs.remove(_kThemePaletteKey);
    state = state.copyWith(themePalette: SeedPalette.defaultColors);
    await selectThemeColor(SeedPalette.defaultSeed);
    await setColorStyle(AppColorStyle.vivid);
  }

  Future<void> setColorStyle(AppColorStyle style) async {
    await _prefs.setString(_kColorStyleKey, style.code);
    state = state.copyWith(colorStyle: style);
  }

  Future<void> setUseDynamicColor(bool value) async {
    await _prefs.setBool(_kUseDynamicColorKey, value);
    state = state.copyWith(useDynamicColor: value);
  }

  Future<void> setLiquidGlassMode(LiquidGlassMode mode) async {
    if (state.liquidGlassMode == mode) return;
    state = state.copyWith(liquidGlassMode: mode);
    await _prefs.setString(_kLiquidGlassModeKey, mode.code);
  }

  Future<void> setDesktopSidebarBlur(bool value) async {
    await _prefs.setBool(_kDesktopSidebarBlurKey, value);
    state = state.copyWith(desktopSidebarBlur: value);
  }

  Future<void> setDesktopMinimizeOnExit(bool value) async {
    await _prefs.setBool(_kDesktopMinimizeOnExitKey, value);
    state = state.copyWith(desktopMinimizeOnExit: value);
  }

  Future<void> setPlaylistArtworkColorsEnabled(bool value) async {
    await _prefs.setBool(_kPlaylistArtworkColorsEnabledKey, value);
    state = state.copyWith(playlistArtworkColorsEnabled: value);
  }

  Future<void> setFlowingLightEnabled(bool value) =>
      _setPlayerEffects(flowingLight: value);

  Future<void> setLyricViewBlurDisabled(bool value) async {
    await _prefs.setBool(_kLyricViewBlurDisabledKey, value);
    state = state.copyWith(lyricViewBlurDisabled: value);
  }

  Future<void> setSquareAlbumCoverEnabled(bool value) async {
    await _prefs.setBool(_kSquareAlbumCoverEnabledKey, value);
    state = state.copyWith(squareAlbumCoverEnabled: value);
  }

  Future<void> setImmersivePlayerEnabled(bool value) =>
      _setPlayerEffects(immersive: value);

  Future<void> _setPlayerEffects({bool? flowingLight, bool? immersive}) async {
    final effects = state._resolvePlayerEffects(
      flowingLight: flowingLight,
      immersive: immersive,
    );
    final writes = [
      if (effects.flowingLight != state.flowingLightEnabled)
        _prefs.setBool(_kFlowingLightEnabledKey, effects.flowingLight),
      if (effects.immersive != state.immersivePlayerEnabled)
        _prefs.setBool(_kImmersivePlayerEnabledKey, effects.immersive),
    ];
    if (writes.isEmpty) return;
    state = state.copyWith(
      flowingLightEnabled: effects.flowingLight,
      immersivePlayerEnabled: effects.immersive,
    );
    await Future.wait(writes);
  }

  static bool _validLyricFontWeight(Object? value) =>
      value is num &&
      value.isFinite &&
      value >= kLyricFontWeightMin &&
      value <= kLyricFontWeightMax;

  static bool _validLyricFontSize(Object? value) =>
      value is num &&
      value.isFinite &&
      value >= kLyricFontSizeMin &&
      value <= kLyricFontSizeMax;

  Future<void> setLyricFontStyle({
    required double weight,
    required double size,
  }) async {
    if (!_validLyricFontWeight(weight) || !_validLyricFontSize(size)) {
      throw ArgumentError('歌词字体粗细或大小超出范围');
    }
    final nextWeight = normalizeLyricFontWeight(weight);
    final nextSize = normalizeLyricFontSize(size);
    if (state.lyricFontWeight == nextWeight &&
        state.lyricFontSize == nextSize) {
      return;
    }
    state = state.copyWith(
      lyricFontWeight: nextWeight,
      lyricFontSize: nextSize,
    );
    await _prefs.setDouble(_kLyricFontWeightKey, nextWeight);
    await _prefs.setDouble(_kLyricFontSizeKey, nextSize);
  }

  Future<void> setCarPadModeEnabled(bool value) async {
    await _prefs.setBool(_kCarPadModeEnabledKey, value);
    state = state.copyWith(carPadModeEnabled: value);
  }

  static double _decodeCarDisplaySize(double? value) =>
      value != null && value.isFinite ? value.clamp(0.85, 1.25) : 1.0;

  Future<void> setCarDisplayEnabled(bool value) async {
    await _prefs.setBool(_kCarDisplayEnabledKey, value);
    state = state.copyWith(carDisplayEnabled: value);
  }

  Future<void> setCarDisplaySize(double value) async {
    final size = _decodeCarDisplaySize(value);
    await _prefs.setDouble(_kCarDisplaySizeKey, size);
    state = state.copyWith(carDisplaySize: size);
  }

  Future<void> setAutoPlayOnStartup(bool value) async {
    await _prefs.setBool(_kAutoPlayOnStartupKey, value);
    state = state.copyWith(autoPlayOnStartup: value);
  }

  Future<void> setSkipStartupScreen(bool value) async {
    await _prefs.setBool(_kSkipStartupScreenKey, value);
    state = state.copyWith(skipStartupScreen: value);
  }

  Future<void> setCheckForUpdatesOnStartup(bool value) async {
    await _prefs.setBool(_kCheckForUpdatesOnStartupKey, value);
    state = state.copyWith(checkForUpdatesOnStartup: value);
  }

  Future<void> setNavigationMode(AppNavigationMode mode) async {
    await _prefs.setString(_kNavigationModeKey, mode.code);
    await _prefs.setBool(
      _kUseNativeNavigationKey,
      mode == AppNavigationMode.native,
    );
    state = state.copyWith(navigationMode: mode);
  }

  Future<void> setUseNativeNavigation(bool value) async {
    await setNavigationMode(
      value ? AppNavigationMode.native : AppNavigationMode.floatingCapsule,
    );
  }

  /// Exports user-facing application settings as a versioned, portable map.
  ///
  /// SettingsBackupService combines this section with music source scripts.
  /// Runtime state, logs, playlists and WebDAV secrets stay outside it.
  /// Paths are kept as part of the download and scan configuration.
  Map<String, dynamic> exportForBackup() => {
    'format': 'cyshine_music_settings',
    'version': 1,
    'settings': {
      'downloadDir': state.downloadDir,
      'downloadFileNameFormat': state.downloadFileNameFormat.code,
      'localMusicDirs': state.localMusicDirs,
      'useBuiltInSourceFilePicker': state.useBuiltInSourceFilePicker,
      'themeMode': _encodeThemeMode(state.themeMode),
      'themeSeedArgb': state.themeSeed.toARGB32(),
      'themePalette': state.themePalette,
      'colorStyle': state.colorStyle.code,
      'useDynamicColor': state.useDynamicColor,
      'liquidGlassMode': state.liquidGlassMode.code,
      'desktopSidebarBlur': state.desktopSidebarBlur,
      'desktopMinimizeOnExit': state.desktopMinimizeOnExit,
      'playlistArtworkColorsEnabled': state.playlistArtworkColorsEnabled,
      'flowingLightEnabled': state.flowingLightEnabled,
      'lyricViewBlurDisabled': state.lyricViewBlurDisabled,
      'squareAlbumCoverEnabled': state.squareAlbumCoverEnabled,
      'immersivePlayerEnabled': state.immersivePlayerEnabled,
      'lyricFontWeight': state.lyricFontWeight,
      'lyricFontSize': state.lyricFontSize,
      'carPadModeEnabled': state.carPadModeEnabled,
      'carDisplayEnabled': state.carDisplayEnabled,
      'carDisplaySize': state.carDisplaySize,
      'autoPlayOnStartup': state.autoPlayOnStartup,
      'skipStartupScreen': state.skipStartupScreen,
      'checkForUpdatesOnStartup': state.checkForUpdatesOnStartup,
      'navigationMode': state.navigationMode.code,
      'networkAdapterMode': state.networkAdapterMode.code,
      'enabledSearchSources': [
        for (final source in state.enabledSearchSources) source.code,
      ],
      'defaultSearchSource': state.defaultSearchSource.code,
      'replaceQueueOnSearchPlay': state.replaceQueueOnSearchPlay,
      'discoverySourceOrder': [
        for (final source in state.discoverySourceOrder) source.code,
      ],
      'platformButtonOnLeft': state.platformButtonOnLeft,
      'onlinePlaybackQuality': state.onlinePlaybackQuality.code,
      'batchDownloadQuality': state.batchDownloadQuality.code,
      'showMiniLyrics': state.showMiniLyrics,
      'grooveShiftEnabled': state.grooveShiftEnabled,
      'allowMixWithOthers': state.allowMixWithOthers,
      'bluetoothLyricEnabled': state.bluetoothLyricEnabled,
      'bluetoothFullLyricEnabled': state.bluetoothFullLyricEnabled,
      'bluetoothLyricNoticeSeen': state.bluetoothLyricNoticeSeen,
      'debugMode': state.debugMode,
    },
  };

  /// Parses a versioned settings backup without modifying persisted state.
  /// Missing fields are retained from the current version, which keeps older
  /// backups usable when new settings are added.
  AppSettings parseBackup(Object? value) {
    if (value is! Map) throw const FormatException('配置文件格式无效');
    final root = Map<String, dynamic>.from(value);
    if (root['format'] != 'cyshine_music_settings' ||
        (root['version'] != 1 && root['version'] != 2)) {
      throw const FormatException('不支持的配置文件版本');
    }
    final rawSettings = root['settings'];
    if (rawSettings is! Map) throw const FormatException('配置内容缺失');

    final current = state;
    final json = Map<String, dynamic>.from(rawSettings);
    final downloadDir = _backupString(json, 'downloadDir', current.downloadDir);
    final localMusicDirs = json.containsKey('localMusicDirs')
        ? _backupDirectories(json['localMusicDirs'], fallback: downloadDir)
        : current.localMusicDirs;
    var enabledSearchSources = json.containsKey('enabledSearchSources')
        ? _backupSearchSources(json['enabledSearchSources'])
        : current.enabledSearchSources;
    final defaultSearchSource = json.containsKey('defaultSearchSource')
        ? _backupMusicSource(json['defaultSearchSource'], 'defaultSearchSource')
        : current.defaultSearchSource;
    // Older backups stored an Apple Music default outside the enabled list.
    if (defaultSearchSource == MusicSource.am &&
        !enabledSearchSources.contains(MusicSource.am)) {
      enabledSearchSources = Set.unmodifiable({
        ...enabledSearchSources,
        MusicSource.am,
      });
    }
    if (!_canStoreDefaultSearchSource(
      defaultSearchSource,
      enabledSearchSources,
    )) {
      throw const FormatException('默认搜索平台未启用');
    }
    final discoverySourceOrder = json.containsKey('discoverySourceOrder')
        ? _backupDiscoverySourceOrder(json['discoverySourceOrder'])
        : current.discoverySourceOrder;
    final playerEffects = current._resolvePlayerEffects(
      flowingLight: json.containsKey('flowingLightEnabled')
          ? _backupBool(
              json,
              'flowingLightEnabled',
              current.flowingLightEnabled,
            )
          : null,
      immersive: json.containsKey('immersivePlayerEnabled')
          ? _backupBool(
              json,
              'immersivePlayerEnabled',
              current.immersivePlayerEnabled,
            )
          : null,
    );

    return current.copyWith(
      downloadDir: downloadDir,
      downloadFileNameFormat: json.containsKey('downloadFileNameFormat')
          ? _backupDownloadFileNameFormat(json['downloadFileNameFormat'])
          : current.downloadFileNameFormat,
      localMusicDirs: localMusicDirs,
      useBuiltInSourceFilePicker: _backupBool(
        json,
        'useBuiltInSourceFilePicker',
        current.useBuiltInSourceFilePicker,
      ),
      themeMode: _backupThemeMode(json, current.themeMode),
      themeSeed: Color(
        _backupColor(json, 'themeSeedArgb', current.themeSeed.toARGB32()),
      ),
      themePalette: _backupPalette(json, current.themePalette),
      colorStyle: _backupColorStyle(json, current.colorStyle),
      useDynamicColor: _backupBool(
        json,
        'useDynamicColor',
        current.useDynamicColor,
      ),
      liquidGlassMode: _backupLiquidGlassMode(json, current.liquidGlassMode),
      desktopSidebarBlur: _backupBool(
        json,
        'desktopSidebarBlur',
        current.desktopSidebarBlur,
      ),
      desktopMinimizeOnExit: _backupBool(
        json,
        'desktopMinimizeOnExit',
        current.desktopMinimizeOnExit,
      ),
      playlistArtworkColorsEnabled: _backupBool(
        json,
        'playlistArtworkColorsEnabled',
        current.playlistArtworkColorsEnabled,
      ),
      flowingLightEnabled: playerEffects.flowingLight,
      lyricViewBlurDisabled: _backupBool(
        json,
        'lyricViewBlurDisabled',
        current.lyricViewBlurDisabled,
      ),
      squareAlbumCoverEnabled: _backupBool(
        json,
        'squareAlbumCoverEnabled',
        current.squareAlbumCoverEnabled,
      ),
      immersivePlayerEnabled: playerEffects.immersive,
      lyricFontWeight: _backupLyricFontWeight(json, current.lyricFontWeight),
      lyricFontSize: _backupLyricFontSize(json, current.lyricFontSize),
      carPadModeEnabled: _backupBool(
        json,
        'carPadModeEnabled',
        current.carPadModeEnabled,
      ),
      carDisplayEnabled: _backupBool(
        json,
        'carDisplayEnabled',
        current.carDisplayEnabled,
      ),
      carDisplaySize: _backupCarDisplaySize(json, current.carDisplaySize),
      autoPlayOnStartup: _backupBool(
        json,
        'autoPlayOnStartup',
        current.autoPlayOnStartup,
      ),
      skipStartupScreen: _backupBool(
        json,
        'skipStartupScreen',
        current.skipStartupScreen,
      ),
      checkForUpdatesOnStartup: _backupBool(
        json,
        'checkForUpdatesOnStartup',
        current.checkForUpdatesOnStartup,
      ),
      navigationMode: _backupNavigationMode(json, current.navigationMode),
      networkAdapterMode: _backupNetworkAdapterMode(
        json,
        current.networkAdapterMode,
      ),
      enabledSearchSources: enabledSearchSources,
      defaultSearchSource: defaultSearchSource,
      replaceQueueOnSearchPlay: _backupBool(
        json,
        'replaceQueueOnSearchPlay',
        current.replaceQueueOnSearchPlay,
      ),
      discoverySourceOrder: discoverySourceOrder,
      platformButtonOnLeft: _backupBool(
        json,
        'platformButtonOnLeft',
        current.platformButtonOnLeft,
      ),
      onlinePlaybackQuality: _backupOnlineQuality(
        json,
        'onlinePlaybackQuality',
        current.onlinePlaybackQuality,
      ),
      batchDownloadQuality: _backupOnlineQuality(
        json,
        'batchDownloadQuality',
        current.batchDownloadQuality,
      ),
      showMiniLyrics: _backupBool(
        json,
        'showMiniLyrics',
        current.showMiniLyrics,
      ),
      grooveShiftEnabled: _backupBool(
        json,
        'grooveShiftEnabled',
        current.grooveShiftEnabled,
      ),
      allowMixWithOthers: _backupBool(
        json,
        'allowMixWithOthers',
        current.allowMixWithOthers,
      ),
      bluetoothLyricEnabled: _backupBool(
        json,
        'bluetoothLyricEnabled',
        current.bluetoothLyricEnabled,
      ),
      bluetoothFullLyricEnabled: _backupBool(
        json,
        'bluetoothFullLyricEnabled',
        current.bluetoothFullLyricEnabled,
      ),
      bluetoothLyricNoticeSeen: _backupBool(
        json,
        'bluetoothLyricNoticeSeen',
        current.bluetoothLyricNoticeSeen,
      ),
      debugMode: _backupBool(json, 'debugMode', current.debugMode),
    );
  }

  Future<void> applyFromBackup(Object? value) async {
    final next = parseBackup(value);
    await Future.wait([
      _prefs.setString(_kDownloadDirKey, next.downloadDir),
      _prefs.setString(
        _kDownloadFileNameFormatKey,
        next.downloadFileNameFormat.code,
      ),
      _prefs.setStringList(_kLocalMusicDirsKey, next.localMusicDirs),
      _prefs.setString(_kLocalMusicDirKey, next.localMusicDir),
      _prefs.setBool(
        _kUseBuiltInSourceFilePickerKey,
        next.useBuiltInSourceFilePicker,
      ),
      _prefs.setString(_kThemeModeKey, _encodeThemeMode(next.themeMode)),
      _prefs.setInt(_kThemeSeedKey, next.themeSeed.toARGB32()),
      _prefs.setStringList(
        _kThemePaletteKey,
        next.themePalette.map((value) => value.toString()).toList(),
      ),
      _prefs.setString(_kColorStyleKey, next.colorStyle.code),
      _prefs.setBool(_kUseDynamicColorKey, next.useDynamicColor),
      _prefs.setString(_kLiquidGlassModeKey, next.liquidGlassMode.code),
      _prefs.setBool(_kDesktopSidebarBlurKey, next.desktopSidebarBlur),
      _prefs.setBool(_kDesktopMinimizeOnExitKey, next.desktopMinimizeOnExit),
      _prefs.setBool(
        _kPlaylistArtworkColorsEnabledKey,
        next.playlistArtworkColorsEnabled,
      ),
      _prefs.setBool(_kFlowingLightEnabledKey, next.flowingLightEnabled),
      _prefs.setBool(_kLyricViewBlurDisabledKey, next.lyricViewBlurDisabled),
      _prefs.setBool(_kImmersivePlayerEnabledKey, next.immersivePlayerEnabled),
      _prefs.setBool(
        _kSquareAlbumCoverEnabledKey,
        next.squareAlbumCoverEnabled,
      ),
      _prefs.setDouble(_kLyricFontWeightKey, next.lyricFontWeight),
      _prefs.setDouble(_kLyricFontSizeKey, next.lyricFontSize),
      _prefs.setBool(_kCarPadModeEnabledKey, next.carPadModeEnabled),
      _prefs.setBool(_kCarDisplayEnabledKey, next.carDisplayEnabled),
      _prefs.setDouble(_kCarDisplaySizeKey, next.carDisplaySize),
      _prefs.setBool(_kAutoPlayOnStartupKey, next.autoPlayOnStartup),
      _prefs.setBool(_kSkipStartupScreenKey, next.skipStartupScreen),
      _prefs.setBool(
        _kCheckForUpdatesOnStartupKey,
        next.checkForUpdatesOnStartup,
      ),
      _prefs.setString(_kNavigationModeKey, next.navigationMode.code),
      _prefs.setBool(_kUseNativeNavigationKey, next.useNativeNavigation),
      _prefs.setString(_kNetworkAdapterModeKey, next.networkAdapterMode.code),
      _prefs.setStringList(_kEnabledSearchSourcesKey, [
        for (final source in next.enabledSearchSources) source.code,
      ]),
      _prefs.setString(_kDefaultSearchSourceKey, next.defaultSearchSource.code),
      _prefs.setBool(
        _kReplaceQueueOnSearchPlayKey,
        next.replaceQueueOnSearchPlay,
      ),
      _prefs.setStringList(_kDiscoverySourceOrderKey, [
        for (final source in next.discoverySourceOrder) source.code,
      ]),
      _prefs.setBool(_kPlatformButtonOnLeftKey, next.platformButtonOnLeft),
      _prefs.setString(
        _kOnlinePlaybackQualityKey,
        next.onlinePlaybackQuality.code,
      ),
      _prefs.setString(
        _kBatchDownloadQualityKey,
        next.batchDownloadQuality.code,
      ),
      _prefs.setBool(_kShowMiniLyricsKey, next.showMiniLyrics),
      _prefs.setBool(_kGrooveShiftEnabledKey, next.grooveShiftEnabled),
      _prefs.setBool(_kAllowMixWithOthersKey, next.allowMixWithOthers),
      _prefs.setBool(_kBluetoothLyricEnabledKey, next.bluetoothLyricEnabled),
      _prefs.setBool(
        _kBluetoothFullLyricEnabledKey,
        next.bluetoothFullLyricEnabled,
      ),
      _prefs.setBool(
        _kBluetoothLyricNoticeSeenKey,
        next.bluetoothLyricNoticeSeen,
      ),
      _prefs.setBool(_kDebugModeKey, next.debugMode),
    ]);
    NetworkAdapterPreference.current = next.networkAdapterMode;
    state = next;
  }

  static String _backupString(
    Map<String, dynamic> json,
    String key,
    String current,
  ) {
    if (!json.containsKey(key)) return current;
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('配置字段 $key 无效');
    }
    return value.trim();
  }

  static bool _backupBool(Map<String, dynamic> json, String key, bool current) {
    if (!json.containsKey(key)) return current;
    final value = json[key];
    if (value is! bool) throw FormatException('配置字段 $key 无效');
    return value;
  }

  static int _backupColor(Map<String, dynamic> json, String key, int current) {
    if (!json.containsKey(key)) return current;
    final value = json[key];
    if (value is! int || value < 0 || value > 0xFFFFFFFF) {
      throw FormatException('配置字段 $key 无效');
    }
    return value;
  }

  static List<int> _backupPalette(
    Map<String, dynamic> json,
    List<int> current,
  ) {
    if (!json.containsKey('themePalette')) return current;
    final value = json['themePalette'];
    if (value is! List ||
        value.any(
          (color) => color is! int || color < 0 || color > 0xFFFFFFFF,
        )) {
      throw const FormatException('配置字段 themePalette 无效');
    }
    return List<int>.unmodifiable(value.cast<int>());
  }

  static List<String> _backupDirectories(
    Object? value, {
    required String fallback,
  }) {
    if (value is! List || value.any((path) => path is! String)) {
      throw const FormatException('配置字段 localMusicDirs 无效');
    }
    return _normalizeLocalMusicDirs(value.cast<String>(), fallback: fallback);
  }

  static Set<MusicSource> _backupSearchSources(Object? value) {
    if (value is! List || value.any((code) => code is! String)) {
      throw const FormatException('配置字段 enabledSearchSources 无效');
    }
    final sources = <MusicSource>{};
    for (final code in value.cast<String>()) {
      final source = MusicSource.tryFromCode(code);
      if (source == null || !kManageableSearchSources.contains(source)) {
        throw const FormatException('配置字段 enabledSearchSources 无效');
      }
      sources.add(source);
    }
    if (sources.isEmpty) {
      throw const FormatException('配置至少需要启用一个搜索源');
    }
    return Set<MusicSource>.unmodifiable({
      for (final source in kManageableSearchSources)
        if (sources.contains(source)) source,
    });
  }

  static MusicSource _backupMusicSource(Object? value, String key) {
    if (value is! String) throw FormatException('配置字段 $key 无效');
    final source = MusicSource.tryFromCode(value);
    if (source == null) throw FormatException('配置字段 $key 无效');
    return source;
  }

  static List<MusicSource> _backupDiscoverySourceOrder(Object? value) {
    if (value is! List || value.any((code) => code is! String)) {
      throw const FormatException('配置字段 discoverySourceOrder 无效');
    }
    final sources = <MusicSource>[];
    for (final code in value.cast<String>()) {
      final source = MusicSource.tryFromCode(code);
      if (source == null || !kDefaultDiscoverySourceOrder.contains(source)) {
        throw const FormatException('配置字段 discoverySourceOrder 无效');
      }
      sources.add(source);
    }
    return normalizeDiscoverySourceOrder(sources);
  }

  static DownloadFileNameFormat _backupDownloadFileNameFormat(Object? value) {
    if (value is! String) {
      throw const FormatException('配置字段 downloadFileNameFormat 无效');
    }
    for (final format in DownloadFileNameFormat.values) {
      if (format.code == value) return format;
    }
    throw const FormatException('配置字段 downloadFileNameFormat 无效');
  }

  static ThemeMode _backupThemeMode(
    Map<String, dynamic> json,
    ThemeMode current,
  ) {
    if (!json.containsKey('themeMode')) return current;
    final value = json['themeMode'];
    if (value is! String ||
        !const {'system', 'light', 'dark'}.contains(value)) {
      throw const FormatException('配置字段 themeMode 无效');
    }
    return _decodeThemeMode(value);
  }

  static AppColorStyle _backupColorStyle(
    Map<String, dynamic> json,
    AppColorStyle current,
  ) {
    if (!json.containsKey('colorStyle')) return current;
    final value = json['colorStyle'];
    if (value is! String || !AppColorStyle.isKnownCode(value)) {
      throw const FormatException('配置字段 colorStyle 无效');
    }
    return AppColorStyle.fromCode(value);
  }

  static LiquidGlassMode _backupLiquidGlassMode(
    Map<String, dynamic> json,
    LiquidGlassMode current,
  ) {
    if (!json.containsKey('liquidGlassMode')) return current;
    final value = json['liquidGlassMode'];
    if (value is! String ||
        !LiquidGlassMode.values.any((mode) => mode.code == value)) {
      throw const FormatException('配置字段 liquidGlassMode 无效');
    }
    return LiquidGlassMode.fromCode(value);
  }

  static double _backupNumber(
    Map<String, dynamic> json,
    String key,
    double current,
  ) {
    if (!json.containsKey(key)) return current;
    final value = json[key];
    if (value is! num || !value.isFinite) {
      throw FormatException('配置字段 $key 无效');
    }
    return value.toDouble();
  }

  static double _backupLyricFontWeight(
    Map<String, dynamic> json,
    double current,
  ) {
    final value = _backupNumber(json, 'lyricFontWeight', current);
    if (!_validLyricFontWeight(value)) {
      throw const FormatException('配置字段 lyricFontWeight 无效');
    }
    return normalizeLyricFontWeight(value);
  }

  static double _backupLyricFontSize(
    Map<String, dynamic> json,
    double current,
  ) {
    final value = _backupNumber(json, 'lyricFontSize', current);
    if (!_validLyricFontSize(value)) {
      throw const FormatException('配置字段 lyricFontSize 无效');
    }
    return normalizeLyricFontSize(value);
  }

  static double _backupCarDisplaySize(
    Map<String, dynamic> json,
    double current,
  ) {
    final value = _backupNumber(json, 'carDisplaySize', current);
    if (value < 0.85 || value > 1.25) {
      throw const FormatException('配置字段 carDisplaySize 无效');
    }
    return value;
  }

  static AppNavigationMode _backupNavigationMode(
    Map<String, dynamic> json,
    AppNavigationMode current,
  ) {
    if (!json.containsKey('navigationMode')) return current;
    final value = json['navigationMode'];
    if (value is! String ||
        !{
          ...AppNavigationMode.values.map((mode) => mode.code),
          'single_capsule',
          'dual_capsule',
        }.contains(value)) {
      throw const FormatException('配置字段 navigationMode 无效');
    }
    return AppNavigationMode.fromCode(value);
  }

  static NetworkAdapterMode _backupNetworkAdapterMode(
    Map<String, dynamic> json,
    NetworkAdapterMode current,
  ) {
    if (!json.containsKey('networkAdapterMode')) return current;
    final value = json['networkAdapterMode'];
    if (value is! String ||
        !NetworkAdapterMode.values.any((mode) => mode.code == value)) {
      throw const FormatException('配置字段 networkAdapterMode 无效');
    }
    return NetworkAdapterMode.fromCode(value);
  }

  static OnlinePlaybackQuality _backupOnlineQuality(
    Map<String, dynamic> json,
    String key,
    OnlinePlaybackQuality current,
  ) {
    if (!json.containsKey(key)) return current;
    final value = json[key];
    if (value is! String ||
        !OnlinePlaybackQuality.values.any((quality) => quality.code == value)) {
      throw FormatException('配置字段 $key 无效');
    }
    return OnlinePlaybackQuality.fromCode(value);
  }

  Map<String, dynamic> exportAppearanceForSync() => {
    'themeMode': _encodeThemeMode(state.themeMode),
    'themeSeedArgb': state.themeSeed.toARGB32(),
    'themePalette': state.themePalette,
    'colorStyle': state.colorStyle.code,
    'useDynamicColor': state.useDynamicColor,
    'liquidGlassMode': state.liquidGlassMode.code,
    'desktopSidebarBlur': state.desktopSidebarBlur,
    'playlistArtworkColorsEnabled': state.playlistArtworkColorsEnabled,
    'flowingLightEnabled': state.flowingLightEnabled,
    'lyricViewBlurDisabled': state.lyricViewBlurDisabled,
    'squareAlbumCoverEnabled': state.squareAlbumCoverEnabled,
    'immersivePlayerEnabled': state.immersivePlayerEnabled,
    'lyricFontWeight': state.lyricFontWeight,
    'lyricFontSize': state.lyricFontSize,
  };

  Future<void> applyAppearanceFromSync(Object value) async {
    if (value is! Map) throw const FormatException('云端外观设置格式无效');
    final json = Map<String, dynamic>.from(value);
    final rawMode = json['themeMode'];
    final rawSeed = json['themeSeedArgb'];
    final rawDynamic = json['useDynamicColor'];
    if (rawMode is! String ||
        rawSeed is! int ||
        rawSeed < 0 ||
        rawSeed > 0xFFFFFFFF ||
        rawDynamic is! bool) {
      throw const FormatException('云端外观设置不完整');
    }
    if (!const {'system', 'light', 'dark'}.contains(rawMode)) {
      throw const FormatException('云端主题模式无效');
    }

    // colorStyle 是后加的字段：旧版本写的备份没有它，此时保留本机当前风格，
    // 而不是把它当成损坏数据。
    final rawStyle = json['colorStyle'];
    final AppColorStyle? syncedStyle;
    if (rawStyle == null) {
      syncedStyle = null;
    } else if (rawStyle is String && AppColorStyle.isKnownCode(rawStyle)) {
      syncedStyle = AppColorStyle.fromCode(rawStyle);
    } else {
      throw const FormatException('云端配色风格无效');
    }

    // flowingLightEnabled 同样是后加字段，缺失时保留本机开关。
    final rawFlowingLight = json['flowingLightEnabled'];
    final bool? syncedFlowingLight;
    if (rawFlowingLight == null) {
      syncedFlowingLight = null;
    } else if (rawFlowingLight is bool) {
      syncedFlowingLight = rawFlowingLight;
    } else {
      throw const FormatException('云端流光设置无效');
    }

    final rawLyricBlurDisabled = json['lyricViewBlurDisabled'];
    if (json.containsKey('lyricViewBlurDisabled') &&
        rawLyricBlurDisabled is! bool) {
      throw const FormatException('云端歌词视图模糊设置无效');
    }
    final playerEffects = state._resolvePlayerEffects(
      flowingLight: syncedFlowingLight,
      immersive: json.containsKey('immersivePlayerEnabled')
          ? _backupBool(
              json,
              'immersivePlayerEnabled',
              state.immersivePlayerEnabled,
            )
          : null,
    );
    final rawSquareCover = json['squareAlbumCoverEnabled'];
    if (json.containsKey('squareAlbumCoverEnabled') &&
        rawSquareCover is! bool) {
      throw const FormatException('云端专辑封面设置无效');
    }

    final rawGlass = json['liquidGlassMode'];
    if (rawGlass != null &&
        (rawGlass is! String ||
            !LiquidGlassMode.values.any((mode) => mode.code == rawGlass))) {
      throw const FormatException('云端液态玻璃设置无效');
    }
    final syncedGlass = rawGlass == null
        ? state.liquidGlassMode
        : LiquidGlassMode.fromCode(rawGlass as String);
    final rawDesktopSidebarBlur = json['desktopSidebarBlur'];
    if (json.containsKey('desktopSidebarBlur') &&
        rawDesktopSidebarBlur is! bool) {
      throw const FormatException('云端侧边栏背景模糊设置无效');
    }
    final syncedDesktopSidebarBlur =
        rawDesktopSidebarBlur as bool? ?? state.desktopSidebarBlur;
    final rawPalette = json['themePalette'];
    if (rawPalette != null &&
        (rawPalette is! List ||
            rawPalette.any(
              (color) => color is! int || color < 0 || color > 0xFFFFFFFF,
            ))) {
      throw const FormatException('云端主题颜色列表无效');
    }
    final syncedPalette = List<int>.unmodifiable({
      ...(rawPalette == null
          ? state.themePalette
          : (rawPalette as List).cast<int>()),
      if (!rawDynamic) rawSeed,
    });
    // Old backups may contain customTheme. Ignore the retired editor settings.

    final rawLyricWeight = json['lyricFontWeight'];
    if (json.containsKey('lyricFontWeight') &&
        !_validLyricFontWeight(rawLyricWeight)) {
      throw const FormatException('云端歌词字体粗细无效');
    }
    final syncedLyricWeight = rawLyricWeight == null
        ? null
        : normalizeLyricFontWeight((rawLyricWeight as num).toDouble());
    final rawLyricSize = json['lyricFontSize'];
    if (json.containsKey('lyricFontSize') &&
        !_validLyricFontSize(rawLyricSize)) {
      throw const FormatException('云端歌词字体大小无效');
    }
    final syncedLyricSize = rawLyricSize == null
        ? null
        : normalizeLyricFontSize((rawLyricSize as num).toDouble());
    final rawPlaylistColors = json['playlistArtworkColorsEnabled'];
    if (json.containsKey('playlistArtworkColorsEnabled') &&
        rawPlaylistColors is! bool) {
      throw const FormatException('云端歌单动态配色设置无效');
    }
    final syncedPlaylistColors =
        rawPlaylistColors as bool? ?? state.playlistArtworkColorsEnabled;

    final next = state.copyWith(
      themeMode: _decodeThemeMode(rawMode),
      themeSeed: Color(rawSeed),
      themePalette: syncedPalette,
      colorStyle: syncedStyle,
      useDynamicColor: rawDynamic,
      liquidGlassMode: syncedGlass,
      desktopSidebarBlur: syncedDesktopSidebarBlur,
      playlistArtworkColorsEnabled: syncedPlaylistColors,
      flowingLightEnabled: playerEffects.flowingLight,
      lyricViewBlurDisabled: rawLyricBlurDisabled as bool?,
      squareAlbumCoverEnabled: rawSquareCover as bool?,
      immersivePlayerEnabled: playerEffects.immersive,
      lyricFontWeight: syncedLyricWeight,
      lyricFontSize: syncedLyricSize,
    );
    await _prefs.setString(_kThemeModeKey, rawMode);
    await _prefs.setInt(_kThemeSeedKey, rawSeed);
    await _prefs.setStringList(
      _kThemePaletteKey,
      syncedPalette.map((color) => color.toString()).toList(),
    );
    if (syncedStyle != null) {
      await _prefs.setString(_kColorStyleKey, syncedStyle.code);
    }
    await Future.wait([
      if (syncedFlowingLight != null ||
          next.flowingLightEnabled != state.flowingLightEnabled)
        _prefs.setBool(_kFlowingLightEnabledKey, next.flowingLightEnabled),
      if (json.containsKey('immersivePlayerEnabled') ||
          next.immersivePlayerEnabled != state.immersivePlayerEnabled)
        _prefs.setBool(
          _kImmersivePlayerEnabledKey,
          next.immersivePlayerEnabled,
        ),
    ]);
    if (rawLyricBlurDisabled != null) {
      await _prefs.setBool(_kLyricViewBlurDisabledKey, rawLyricBlurDisabled);
    }
    if (rawSquareCover != null) {
      await _prefs.setBool(_kSquareAlbumCoverEnabledKey, rawSquareCover);
    }
    if (syncedLyricWeight != null) {
      await _prefs.setDouble(_kLyricFontWeightKey, syncedLyricWeight);
    }
    if (syncedLyricSize != null) {
      await _prefs.setDouble(_kLyricFontSizeKey, syncedLyricSize);
    }
    await _prefs.setBool(_kUseDynamicColorKey, rawDynamic);
    await _prefs.setString(_kLiquidGlassModeKey, syncedGlass.code);
    if (rawDesktopSidebarBlur != null) {
      await _prefs.setBool(_kDesktopSidebarBlurKey, syncedDesktopSidebarBlur);
    }
    await _prefs.setBool(
      _kPlaylistArtworkColorsEnabledKey,
      syncedPlaylistColors,
    );
    state = next;
  }

  Future<void> setNetworkAdapterMode(NetworkAdapterMode mode) async {
    NetworkAdapterPreference.current = mode;
    await _prefs.setString(_kNetworkAdapterModeKey, mode.code);
    state = state.copyWith(networkAdapterMode: mode);
  }

  Future<bool> setSearchSourceEnabled(MusicSource source, bool enabled) async {
    if (!kManageableSearchSources.contains(source)) return false;
    final next = {...state.enabledSearchSources};
    enabled ? next.add(source) : next.remove(source);
    if (next.isEmpty) return false;

    final ordered = {
      for (final candidate in kManageableSearchSources)
        if (next.contains(candidate)) candidate,
    };
    await _prefs.setStringList(
      _kEnabledSearchSourcesKey,
      ordered.map((candidate) => candidate.code).toList(growable: false),
    );
    final defaultSource =
        _canStoreDefaultSearchSource(state.defaultSearchSource, ordered)
        ? state.defaultSearchSource
        : MusicSource.all;
    if (defaultSource != state.defaultSearchSource) {
      await _prefs.setString(_kDefaultSearchSourceKey, defaultSource.code);
    }
    state = state.copyWith(
      enabledSearchSources: Set<MusicSource>.unmodifiable(ordered),
      defaultSearchSource: defaultSource,
    );
    return true;
  }

  Future<void> setDefaultSearchSource(MusicSource source) async {
    if (!_canStoreDefaultSearchSource(source, state.enabledSearchSources)) {
      return;
    }
    await _prefs.setString(_kDefaultSearchSourceKey, source.code);
    state = state.copyWith(defaultSearchSource: source);
  }

  static bool _canStoreDefaultSearchSource(
    MusicSource source,
    Set<MusicSource> enabledSources,
  ) => source == MusicSource.all || enabledSources.contains(source);

  Future<void> setDiscoverySourceOrder(Iterable<MusicSource> sources) async {
    final order = normalizeDiscoverySourceOrder(sources);
    await _prefs.setStringList(
      _kDiscoverySourceOrderKey,
      order.map((source) => source.code).toList(growable: false),
    );
    state = state.copyWith(discoverySourceOrder: order);
  }

  Future<void> setReplaceQueueOnSearchPlay(bool value) async {
    await _prefs.setBool(_kReplaceQueueOnSearchPlayKey, value);
    state = state.copyWith(replaceQueueOnSearchPlay: value);
  }

  Future<void> setPlatformButtonOnLeft(bool value) async {
    state = state.copyWith(platformButtonOnLeft: value);
    await _prefs.setBool(_kPlatformButtonOnLeftKey, value);
  }

  Future<void> setOnlinePlaybackQuality(OnlinePlaybackQuality quality) async {
    await _prefs.setString(_kOnlinePlaybackQualityKey, quality.code);
    state = state.copyWith(onlinePlaybackQuality: quality);
  }

  Future<void> setBatchDownloadQuality(OnlinePlaybackQuality quality) async {
    await _prefs.setString(_kBatchDownloadQualityKey, quality.code);
    state = state.copyWith(batchDownloadQuality: quality);
  }

  Future<void> setShowMiniLyrics(bool value) async {
    await _prefs.setBool(_kShowMiniLyricsKey, value);
    state = state.copyWith(showMiniLyrics: value);
  }

  Future<void> setGrooveShiftEnabled(bool value) async {
    await _prefs.setBool(_kGrooveShiftEnabledKey, value);
    state = state.copyWith(grooveShiftEnabled: value);
  }

  Future<void> setAllowMixWithOthers(bool value) async {
    await _prefs.setBool(_kAllowMixWithOthersKey, value);
    state = state.copyWith(allowMixWithOthers: value);
  }

  Future<void> setBluetoothLyricEnabled(bool value) async {
    await _prefs.setBool(_kBluetoothLyricEnabledKey, value);
    state = state.copyWith(bluetoothLyricEnabled: value);
  }

  Future<void> setBluetoothFullLyricEnabled(bool value) async {
    await _prefs.setBool(_kBluetoothFullLyricEnabledKey, value);
    state = state.copyWith(bluetoothFullLyricEnabled: value);
  }

  Future<void> markBluetoothLyricNoticeSeen() async {
    if (state.bluetoothLyricNoticeSeen) return;
    await _prefs.setBool(_kBluetoothLyricNoticeSeenKey, true);
    state = state.copyWith(bluetoothLyricNoticeSeen: true);
  }

  Future<void> setDebugMode(bool value) async {
    await _prefs.setBool(_kDebugModeKey, value);
    state = state.copyWith(debugMode: value);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

bool readAllowMixWithOthersPreference(SharedPreferences preferences) =>
    preferences.getBool(_kAllowMixWithOthersKey) ?? false;

String _encodeThemeMode(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.system:
      return 'system';
    case ThemeMode.light:
      return 'light';
    case ThemeMode.dark:
      return 'dark';
  }
}

ThemeMode _decodeThemeMode(String? raw) {
  switch (raw) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}

void hydrateNetworkAdapterPreference(SharedPreferences prefs) {
  NetworkAdapterPreference.current = NetworkAdapterMode.fromCode(
    prefs.getString(_kNetworkAdapterModeKey),
  );
}

Set<MusicSource> decodeEnabledSearchSources(List<String>? codes) {
  if (codes == null) return kDefaultEnabledSearchSources;
  final decoded = <MusicSource>{};
  for (final code in codes) {
    final source = MusicSource.tryFromCode(code);
    if (source != null && kManageableSearchSources.contains(source)) {
      decoded.add(source);
    }
  }
  if (decoded.isEmpty) return kDefaultEnabledSearchSources;
  return Set<MusicSource>.unmodifiable({
    for (final source in kManageableSearchSources)
      if (decoded.contains(source)) source,
  });
}

const List<MusicSource> kDefaultDiscoverySourceOrder = <MusicSource>[
  MusicSource.wy,
  MusicSource.tx,
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.mg,
  MusicSource.qs,
];

List<MusicSource> decodeDiscoverySourceOrder(List<String>? codes) {
  if (codes == null) return kDefaultDiscoverySourceOrder;
  return normalizeDiscoverySourceOrder(
    codes.map(MusicSource.tryFromCode).nonNulls,
  );
}

List<MusicSource> normalizeDiscoverySourceOrder(Iterable<MusicSource> sources) {
  final order = <MusicSource>[];
  for (final source in sources) {
    if (kDefaultDiscoverySourceOrder.contains(source) &&
        !order.contains(source)) {
      order.add(source);
    }
  }
  for (final source in kDefaultDiscoverySourceOrder) {
    if (!order.contains(source)) order.add(source);
  }
  return List<MusicSource>.unmodifiable(order);
}

final effectiveSearchSourcesProvider = Provider<Set<MusicSource>>((ref) {
  final enabled = ref.watch(
    settingsProvider.select((s) => s.enabledSearchSources),
  );
  if (!_usesWindowsDefaultDirectories) return enabled;
  final filtered = Set<MusicSource>.unmodifiable(
    enabled.where((source) => source != MusicSource.am),
  );
  if (filtered.isNotEmpty) return filtered;
  return Set<MusicSource>.unmodifiable(
    kDefaultEnabledSearchSources.where((source) => source != MusicSource.am),
  );
});
