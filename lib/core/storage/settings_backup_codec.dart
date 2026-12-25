import 'package:flutter/material.dart';

import '../api/dio_factory.dart';
import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../services/storage_location.dart';
import '../../theme/color_style.dart';
import '../../theme/liquid_glass_mode.dart';
import 'settings_models.dart';

class SettingsBackupCodec {
  static bool _canStoreDefaultSearchSource(
    MusicSource source,
    Set<MusicSource> enabledSources,
  ) => source == MusicSource.all || enabledSources.contains(source);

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

  static List<String> _normalizeLocalMusicDirs(
    List<String> values, {
    required String fallback,
  }) {
    final directories = <String>[];
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) continue;
      final directory = normalizeStorageLocation(trimmed);
      if (directories.any((existing) => existing == directory)) continue;
      directories.add(directory);
    }
    if (directories.isEmpty) {
      directories.add(normalizeStorageLocation(fallback));
    }
    return List.unmodifiable(directories);
  }

  static List<MusicSource> _normalizeDiscoverySourceOrder(
    Iterable<MusicSource> sources,
  ) {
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

  static ThemeMode _decodeThemeMode(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  static String _encodeThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  /// Exports user-facing application settings as a versioned, portable map.
  ///
  /// SettingsBackupService combines this section with music source scripts.
  /// Runtime state, logs, playlists and WebDAV secrets stay outside it.
  /// Paths are kept as part of the download and scan configuration.
  static Map<String, dynamic> exportForBackup(AppSettings current) => {
    'format': 'cyshine_music_settings',
    'version': 1,
    'settings': {
      'downloadDir': current.downloadDir,
      'downloadFileNameFormat': current.downloadFileNameFormat.code,
      'localMusicDirs': current.localMusicDirs,
      'useBuiltInSourceFilePicker': current.useBuiltInSourceFilePicker,
      'themeMode': _encodeThemeMode(current.themeMode),
      'themeSeedArgb': current.themeSeed.toARGB32(),
      'themePalette': current.themePalette,
      'colorStyle': current.colorStyle.code,
      'useDynamicColor': current.useDynamicColor,
      'liquidGlassMode': current.liquidGlassMode.code,
      'desktopSidebarBlur': current.desktopSidebarBlur,
      'desktopMinimizeOnExit': current.desktopMinimizeOnExit,
      'desktopAudioFileAssociation': current.desktopAudioFileAssociation,
      'playlistArtworkColorsEnabled': current.playlistArtworkColorsEnabled,
      'flowingLightEnabled': current.flowingLightEnabled,
      'lyricViewBlurDisabled': current.lyricViewBlurDisabled,
      'squareAlbumCoverEnabled': current.squareAlbumCoverEnabled,
      'immersivePlayerEnabled': current.immersivePlayerEnabled,
      'lyricFontWeight': current.lyricFontWeight,
      'lyricFontSize': current.lyricFontSize,
      'carPadModeEnabled': current.carPadModeEnabled,
      'carDisplayEnabled': current.carDisplayEnabled,
      'carDisplaySize': current.carDisplaySize,
      'autoPlayOnStartup': current.autoPlayOnStartup,
      'skipStartupScreen': current.skipStartupScreen,
      'checkForUpdatesOnStartup': current.checkForUpdatesOnStartup,
      'navigationMode': current.navigationMode.code,
      'networkAdapterMode': current.networkAdapterMode.code,
      'appleMusicStorefront': current.appleMusicStorefront.code,
      'appleMusicService': current.appleMusicService.code,
      'enabledSearchSources': [
        for (final source in current.enabledSearchSources) source.code,
      ],
      'defaultSearchSource': current.defaultSearchSource.code,
      'replaceQueueOnSearchPlay': current.replaceQueueOnSearchPlay,
      'discoverySourceOrder': [
        for (final source in current.discoverySourceOrder) source.code,
      ],
      'platformButtonOnLeft': current.platformButtonOnLeft,
      'onlinePlaybackQuality': current.onlinePlaybackQuality.code,
      'batchDownloadQuality': current.batchDownloadQuality.code,
      'showMiniLyrics': current.showMiniLyrics,
      'grooveShiftEnabled': current.grooveShiftEnabled,
      'allowMixWithOthers': current.allowMixWithOthers,
      'bluetoothLyricEnabled': current.bluetoothLyricEnabled,
      'bluetoothFullLyricEnabled': current.bluetoothFullLyricEnabled,
      'bluetoothLyricNoticeSeen': current.bluetoothLyricNoticeSeen,
      'debugMode': current.debugMode,
    },
  };

  /// Parses a versioned settings backup without modifying persisted current.
  /// Missing fields are retained from the current version, which keeps older
  /// backups usable when new settings are added.
  static AppSettings parseBackup(Object? value, {required AppSettings current}) {
    if (value is! Map) throw const FormatException('配置文件格式无效');
    final root = Map<String, dynamic>.from(value);
    if (root['format'] != 'cyshine_music_settings' ||
        (root['version'] != 1 && root['version'] != 2)) {
      throw const FormatException('不支持的配置文件版本');
    }
    final rawSettings = root['settings'];
    if (rawSettings is! Map) throw const FormatException('配置内容缺失');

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
    final playerEffects = current.resolvePlayerEffects(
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
      desktopAudioFileAssociation: _backupBool(
        json,
        'desktopAudioFileAssociation',
        current.desktopAudioFileAssociation,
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
      appleMusicService: _backupAppleMusicService(json, current.appleMusicService),
      appleMusicStorefront: _backupAppleMusicStorefront(
        json,
        current.appleMusicStorefront,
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
    return _normalizeDiscoverySourceOrder(sources);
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

  static AppleMusicStorefront _backupAppleMusicStorefront(
    Map<String, dynamic> json,
    AppleMusicStorefront current,
  ) {
    if (!json.containsKey('appleMusicStorefront')) return current;
    final value = json['appleMusicStorefront'];
    if (value is! String ||
        !AppleMusicStorefront.values.any((sf) => sf.code == value)) {
      throw const FormatException('配置字段 appleMusicStorefront 无效');
    }
    return AppleMusicStorefront.fromCode(value);
  }

  static AppleMusicService _backupAppleMusicService(
    Map<String, dynamic> json,
    AppleMusicService current,
  ) {
    if (!json.containsKey('appleMusicService')) return current;
    final value = json['appleMusicService'];
    if (value is! String ||
        !AppleMusicService.values.any((service) => service.code == value)) {
      throw const FormatException('配置字段 appleMusicService 无效');
    }
    return AppleMusicService.fromCode(value);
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
    return normalizeOnlinePlaybackQuality(
      OnlinePlaybackQuality.fromCode(value),
    );
  }
}
