import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/desktop_window_service.dart';
import '../services/ios_paths.dart';
import '../services/storage_location.dart';
import '../services/saf_storage.dart';
import '../api/dio_factory.dart';
import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../../theme/color_style.dart';
import '../../theme/liquid_glass_mode.dart';
import '../../theme/seed_palette.dart';
import 'base_url.dart';
import 'settings_models.dart';
import 'settings_backup_codec.dart';

export 'base_url.dart';
export 'settings_models.dart';

bool get _usesWindowsDefaultDirectories =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Synchronous platform default download directory:
/// Windows uses the user's Music library (`FOLDERID_Music` when resolved, or
/// `%USERPROFILE%\Music`). iOS resolves its sandbox before providers start.
String defaultDownloadDir() {
  if (Platform.isIOS && IosPaths.music != null) return IosPaths.music!;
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
  if (Platform.isIOS) return defaultDownloadDir();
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
const String _kDesktopAudioFileAssociationKey =
    'desktop_audio_file_association';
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
const String _kAppleMusicStorefrontKey = 'apple_music_storefront';
const String _kAppleMusicServiceKey = 'apple_music_service';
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
    final storedDownloadDir = IosPaths.restore(_prefs.getString(_kDownloadDirKey));
    final isStaleAndroidDefault =
        (_usesWindowsDefaultDirectories || Platform.isIOS) &&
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
    final playerEffects = AppSettings.fallback.resolvePlayerEffects(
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
        (_usesWindowsDefaultDirectories || Platform.isIOS) &&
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
      desktopAudioFileAssociation:
          _prefs.getBool(_kDesktopAudioFileAssociationKey) ?? true,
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
      appleMusicStorefront: AppleMusicStorefront.fromCode(
        _prefs.getString(_kAppleMusicStorefrontKey),
      ),
      appleMusicService: AppleMusicService.fromCode(
        _prefs.getString(_kAppleMusicServiceKey),
      ),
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
      onlinePlaybackQuality: normalizeOnlinePlaybackQuality(
        OnlinePlaybackQuality.fromCode(
          _prefs.getString(_kOnlinePlaybackQualityKey),
        ),
      ),
      batchDownloadQuality: normalizeOnlinePlaybackQuality(
        OnlinePlaybackQuality.fromCode(
          _prefs.getString(_kBatchDownloadQualityKey),
        ),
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
      final directory = normalizeStorageLocation(IosPaths.restore(trimmed)!);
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

  Future<void> setDesktopAudioFileAssociation(bool value) async {
    await _prefs.setBool(_kDesktopAudioFileAssociationKey, value);
    state = state.copyWith(desktopAudioFileAssociation: value);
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
    final effects = state.resolvePlayerEffects(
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
  Map<String, dynamic> exportForBackup() =>
      SettingsBackupCodec.exportForBackup(state);

  /// Parses a versioned settings backup without modifying persisted state.
  AppSettings parseBackup(Object? value) {
    final next = SettingsBackupCodec.parseBackup(value, current: state);
    if (!Platform.isIOS) return next;
    // A backup cannot grant permission to an Android or another device's path.
    final download = IosPaths.restore(next.downloadDir)!;
    final local = _normalizeLocalMusicDirs(
      next.localMusicDirs, fallback: download,
    ).where(IosPaths.canRestoreFolder).toList();
    return next.copyWith(
      downloadDir: IosPaths.canRestoreFolder(download) ? download : state.downloadDir,
      localMusicDirs: local.isEmpty ? state.localMusicDirs : local,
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
        _kDesktopAudioFileAssociationKey,
        next.desktopAudioFileAssociation,
      ),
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
      _prefs.setString(
        _kAppleMusicStorefrontKey,
        next.appleMusicStorefront.code,
      ),
      _prefs.setString(
        _kAppleMusicServiceKey,
        next.appleMusicService.code,
      ),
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
    final rawImmersive = json['immersivePlayerEnabled'];
    if (json.containsKey('immersivePlayerEnabled') &&
        rawImmersive is! bool) {
      throw const FormatException('配置字段 immersivePlayerEnabled 无效');
    }
    final playerEffects = state.resolvePlayerEffects(
      flowingLight: syncedFlowingLight,
      immersive: json.containsKey('immersivePlayerEnabled')
          ? rawImmersive as bool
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

  Future<void> setAppleMusicStorefront(AppleMusicStorefront storefront) async {
    await _prefs.setString(_kAppleMusicStorefrontKey, storefront.code);
    state = state.copyWith(appleMusicStorefront: storefront);
  }

  Future<void> setAppleMusicService(AppleMusicService service) async {
    await _prefs.setString(_kAppleMusicServiceKey, service.code);
    state = state.copyWith(appleMusicService: service);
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
    final normalized = normalizeOnlinePlaybackQuality(quality);
    await _prefs.setString(_kOnlinePlaybackQualityKey, normalized.code);
    state = state.copyWith(onlinePlaybackQuality: normalized);
  }

  Future<void> setBatchDownloadQuality(OnlinePlaybackQuality quality) async {
    final normalized = normalizeOnlinePlaybackQuality(quality);
    await _prefs.setString(_kBatchDownloadQualityKey, normalized.code);
    state = state.copyWith(batchDownloadQuality: normalized);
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

final effectiveSearchSourcesProvider = Provider<Set<MusicSource>>(
  (ref) => ref.watch(settingsProvider.select((s) => s.enabledSearchSources)),
);
