import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../storage/settings_store.dart';
import 'desktop_window_service.dart';
import 'ios_paths.dart';

const _presetKey = 'app_font_preset';
const _systemFontFamilyKey = 'app_system_font_family';
const _systemFontNameKey = 'app_system_font_name';
const _customFontPathKey = 'app_custom_font_path';
const _customFontFamilyKey = 'app_custom_font_family';
const _customFontNameKey = 'app_custom_font_name';

const _textScaleEnabledKey = 'app_text_scale_enabled';
const _textScaleValueKey = 'app_text_scale_value';

const double kMinTextScale = 0.8;
const double kMaxTextScale = 1.4;
const double kTextScaleStep = 0.05;

/// Depends on [context]'s text scaler so callers rebuild when the OS font
/// scale changes.
double systemTextScaleOf(BuildContext context) {
  MediaQuery.textScalerOf(context);
  return WidgetsBinding.instance.platformDispatcher.textScaleFactor;
}

double normalizeAppTextScale(double value) {
  final snapped = ((value / kTextScaleStep).round() * kTextScaleStep);
  return double.parse(
    snapped.clamp(kMinTextScale, kMaxTextScale).toStringAsFixed(2),
  );
}

enum AppFontPreset {
  system('system', '系统默认', null),
  systemInstalled('system_installed', '系统字体', null),
  custom('custom', '自定义字体', null);

  const AppFontPreset(this.code, this.label, this.family);

  final String code;
  final String label;
  final String? family;

  static AppFontPreset fromCode(String? code) {
    // Migrate the removed bundled font preset to the system default.
    if (code == 'anthropic_serif') return AppFontPreset.system;
    for (final preset in AppFontPreset.values) {
      if (preset.code == code) return preset;
    }
    return AppFontPreset.system;
  }
}

@immutable
class AppFontSettings {
  const AppFontSettings({
    this.preset = AppFontPreset.system,
    this.systemFontFamily,
    this.systemFontDisplayName,
    this.customFontPath,
    this.customFontFamily,
    this.customFontName,
  });

  final AppFontPreset preset;
  final String? systemFontFamily;
  final String? systemFontDisplayName;
  final String? customFontPath;
  final String? customFontFamily;
  final String? customFontName;

  String? get fontFamily => switch (preset) {
    AppFontPreset.system => null,
    AppFontPreset.systemInstalled => systemFontFamily,
    AppFontPreset.custom => customFontFamily,
  };

  String get activeLabel => switch (preset) {
    AppFontPreset.system => preset.label,
    AppFontPreset.systemInstalled =>
      systemFontDisplayName ?? systemFontFamily ?? preset.label,
    AppFontPreset.custom => customFontName ?? preset.label,
  };

  bool get hasSystemFont =>
      systemFontFamily != null && systemFontFamily!.isNotEmpty;

  bool get hasCustomFont => customFontPath != null && customFontFamily != null;

  AppFontSettings copyWith({
    AppFontPreset? preset,
    String? systemFontFamily,
    String? systemFontDisplayName,
    String? customFontPath,
    String? customFontFamily,
    String? customFontName,
    bool clearCustomFont = false,
  }) => AppFontSettings(
    preset: preset ?? this.preset,
    systemFontFamily: systemFontFamily ?? this.systemFontFamily,
    systemFontDisplayName: systemFontDisplayName ?? this.systemFontDisplayName,
    customFontPath: clearCustomFont
        ? null
        : (customFontPath ?? this.customFontPath),
    customFontFamily: clearCustomFont
        ? null
        : (customFontFamily ?? this.customFontFamily),
    customFontName: clearCustomFont
        ? null
        : (customFontName ?? this.customFontName),
  );
}

@immutable
class AppTextScaleSettings {
  const AppTextScaleSettings({this.enable = false, this.scale = 1.0});

  final bool enable;
  final double scale;

  AppTextScaleSettings copyWith({bool? enable, double? scale}) =>
      AppTextScaleSettings(
        enable: enable ?? this.enable,
        scale: scale != null ? normalizeAppTextScale(scale) : this.scale,
      );

  @override
  bool operator ==(Object other) =>
      other is AppTextScaleSettings &&
      other.enable == enable &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(enable, scale);
}

const List<String> kAndroidFontConfigPaths = [
  '/system/etc/fonts.xml',
  '/system/etc/font_fallback.xml',
  '/product/etc/fonts_customization.xml',
  '/system_ext/etc/fonts_customization.xml',
  '/vendor/etc/fonts_customization.xml',
];

@visibleForTesting
List<String> parseAndroidFontFamilyNames(String xmlContent) {
  final document = XmlDocument.parse(xmlContent);
  final families = <String>[];
  for (final element in document.findAllElements('family')) {
    final name = element.getAttribute('name')?.trim();
    if (name == null || name.isEmpty || name.startsWith('.')) continue;
    families.add(name);
  }
  return families;
}

@visibleForTesting
Future<List<SystemFontFamily>> loadAndroidSystemFonts({
  List<String> configPaths = kAndroidFontConfigPaths,
}) async {
  final seenLower = <String>{};
  final fonts = <SystemFontFamily>[];
  for (final path in configPaths) {
    try {
      final file = File(path);
      if (!await file.exists()) continue;
      final content = await file.readAsString();
      for (final name in parseAndroidFontFamilyNames(content)) {
        if (!seenLower.add(name.toLowerCase())) continue;
        fonts.add(SystemFontFamily(family: name, displayName: name));
      }
    } catch (_) {
      // Skip unreadable or malformed vendor font configs.
    }
  }
  fonts.sort(
    (a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
  return fonts;
}

Future<List<SystemFontFamily>> loadInstalledSystemFonts() async {
  if (Platform.isWindows) return DesktopWindowService.getSystemFonts();
  if (Platform.isAndroid) return loadAndroidSystemFonts();
  if (Platform.isIOS) {
    const channel = MethodChannel('cy_shine_music/ios_fonts');
    final names = await channel.invokeListMethod<String>('list');
    return [
      for (final name in names ?? const <String>[])
        SystemFontFamily(family: name, displayName: name),
    ];
  }
  return const [];
}

final installedSystemFontsProvider = FutureProvider<List<SystemFontFamily>>((
  ref,
) {
  return loadInstalledSystemFonts();
});

final appFontSettingsProvider =
    NotifierProvider<AppFontSettingsNotifier, AppFontSettings>(
      AppFontSettingsNotifier.new,
    );

final appTextScaleProvider =
    NotifierProvider<AppTextScaleNotifier, AppTextScaleSettings>(
      AppTextScaleNotifier.new,
    );

class AppTextScaleNotifier extends Notifier<AppTextScaleSettings> {
  late SharedPreferences _prefs;

  @override
  AppTextScaleSettings build() {
    _prefs = ref.read(sharedPreferencesProvider);
    final enable = _prefs.getBool(_textScaleEnabledKey) ?? false;
    final rawScale = _prefs.getDouble(_textScaleValueKey) ?? 1.0;
    return AppTextScaleSettings(
      enable: enable,
      scale: normalizeAppTextScale(rawScale),
    );
  }

  Future<void> setEnabled(bool enable) async {
    final next = state.copyWith(enable: enable);
    state = next;
    await _prefs.setBool(_textScaleEnabledKey, next.enable);
  }

  Future<void> setScale(double scale) async {
    final next = state.copyWith(scale: scale);
    state = next;
    await _prefs.setDouble(_textScaleValueKey, next.scale);
  }

  Future<void> resetScale() => setScale(1.0);
}

class AppFontSettingsNotifier extends Notifier<AppFontSettings> {
  static final Set<String> _loadedFamilies = {};

  late SharedPreferences _prefs;

  @override
  AppFontSettings build() {
    _prefs = ref.read(sharedPreferencesProvider);
    final preset = AppFontPreset.fromCode(_prefs.getString(_presetKey));
    final systemFamily = _prefs.getString(_systemFontFamilyKey);
    final systemName = _prefs.getString(_systemFontNameKey);
    final customPath = IosPaths.restore(_prefs.getString(_customFontPathKey));
    final customFamily = _prefs.getString(_customFontFamilyKey);
    final customName = _prefs.getString(_customFontNameKey);

    if (preset == AppFontPreset.custom &&
        (customPath == null || customFamily == null)) {
      return AppFontSettings(
        systemFontFamily: systemFamily,
        systemFontDisplayName: systemName,
      );
    }
    if (preset == AppFontPreset.systemInstalled &&
        (systemFamily == null || systemFamily.isEmpty)) {
      return AppFontSettings(
        customFontPath: customPath,
        customFontFamily: customFamily,
        customFontName: customName,
      );
    }
    return AppFontSettings(
      preset: preset,
      systemFontFamily: systemFamily,
      systemFontDisplayName: systemName,
      customFontPath: customPath,
      customFontFamily: customFamily,
      customFontName: customName,
    );
  }

  static Future<void> restoreBeforeRunApp(SharedPreferences prefs) async {
    final preset = AppFontPreset.fromCode(prefs.getString(_presetKey));
    if (preset == AppFontPreset.systemInstalled) {
      final systemFamily = prefs.getString(_systemFontFamilyKey);
      if (systemFamily == null || systemFamily.isEmpty) {
        await prefs.setString(_presetKey, AppFontPreset.system.code);
      }
      return;
    }
    final path = IosPaths.restore(prefs.getString(_customFontPathKey));
    final family = prefs.getString(_customFontFamilyKey);
    if (path == null || family == null || !await File(path).exists()) {
      if (preset == AppFontPreset.custom || path != null || family != null) {
        await _clearStoredCustomFont(
          prefs,
          resetPreset: preset == AppFontPreset.custom,
        );
      }
      return;
    }
    if (preset != AppFontPreset.custom) return;
    try {
      await _loadFontFamily(family, path);
    } catch (_) {
      await _clearStoredCustomFont(prefs, resetPreset: true);
    }
  }

  Future<void> selectPreset(AppFontPreset preset) async {
    if (preset == AppFontPreset.systemInstalled && !state.hasSystemFont) {
      throw StateError('尚未选择系统字体');
    }
    if (preset == AppFontPreset.custom) {
      final path = state.customFontPath;
      final family = state.customFontFamily;
      if (path == null || family == null || !await File(path).exists()) {
        throw StateError('自定义字体文件不存在');
      }
      await _loadFontFamily(family, path);
    }
    await _prefs.setString(_presetKey, preset.code);
    state = state.copyWith(preset: preset);
  }

  Future<void> selectSystemFont(SystemFontFamily font) async {
    final family = font.family.trim();
    if (family.isEmpty) {
      throw const FormatException('字体名称为空');
    }
    final displayName = font.displayName.trim().isEmpty
        ? family
        : font.displayName.trim();
    await Future.wait([
      _prefs.setString(_presetKey, AppFontPreset.systemInstalled.code),
      _prefs.setString(_systemFontFamilyKey, family),
      _prefs.setString(_systemFontNameKey, displayName),
    ]);
    state = state.copyWith(
      preset: AppFontPreset.systemInstalled,
      systemFontFamily: family,
      systemFontDisplayName: displayName,
    );
  }

  Future<void> importFont({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final extension = p.extension(fileName).toLowerCase();
    if (extension != '.ttf' && extension != '.otf') {
      throw const FormatException('仅支持 TTF 或 OTF 字体文件');
    }
    if (bytes.isEmpty) throw const FormatException('字体文件为空');

    final digest = sha256.convert(bytes).toString();
    final family = 'CyShineUserFont_$digest';
    final supportDirectory = await getApplicationSupportDirectory();
    final fontDirectory = Directory(p.join(supportDirectory.path, 'fonts'));
    await fontDirectory.create(recursive: true);
    final fontFile = File(p.join(fontDirectory.path, '$digest$extension'));
    final alreadyExists = await fontFile.exists();
    if (!alreadyExists) await fontFile.writeAsBytes(bytes, flush: true);

    try {
      await _loadFontFamily(family, fontFile.path);
    } catch (_) {
      if (!alreadyExists && await fontFile.exists()) {
        await fontFile.delete();
      }
      rethrow;
    }

    final displayName = p.basenameWithoutExtension(fileName).trim();
    final resolvedName = displayName.isEmpty ? '自定义字体' : displayName;
    final previousFontPath = state.customFontPath;
    await Future.wait([
      _prefs.setString(_presetKey, AppFontPreset.custom.code),
      _prefs.setString(_customFontPathKey, fontFile.path),
      _prefs.setString(_customFontFamilyKey, family),
      _prefs.setString(_customFontNameKey, resolvedName),
    ]);
    state = state.copyWith(
      preset: AppFontPreset.custom,
      customFontPath: fontFile.path,
      customFontFamily: family,
      customFontName: resolvedName,
    );
    if (previousFontPath != null && previousFontPath != fontFile.path) {
      try {
        await File(previousFontPath).delete();
      } on FileSystemException {
        // The newly imported font is active, so a stale previous file is safe.
      }
    }
  }

  Future<void> resetCustomFont() async {
    final path = state.customFontPath;
    final wasCustom = state.preset == AppFontPreset.custom;
    if (wasCustom) {
      await _prefs.setString(_presetKey, AppFontPreset.system.code);
    }
    await Future.wait([
      _prefs.remove(_customFontPathKey),
      _prefs.remove(_customFontFamilyKey),
      _prefs.remove(_customFontNameKey),
    ]);
    if (path != null) {
      try {
        await File(path).delete();
      } on FileSystemException {
        // The setting has already been reset, so a stale file can be removed
        // the next time the user imports a font.
      }
    }
    state = state.copyWith(
      preset: wasCustom ? AppFontPreset.system : state.preset,
      clearCustomFont: true,
    );
  }

  static Future<void> _loadFontFamily(String family, String path) async {
    if (_loadedFamilies.contains(family)) return;
    final bytes = await File(path).readAsBytes();
    final loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
    _loadedFamilies.add(family);
  }

  static Future<void> _clearStoredCustomFont(
    SharedPreferences prefs, {
    required bool resetPreset,
  }) async {
    if (resetPreset) {
      await prefs.setString(_presetKey, AppFontPreset.system.code);
    }
    await Future.wait([
      prefs.remove(_customFontPathKey),
      prefs.remove(_customFontFamilyKey),
      prefs.remove(_customFontNameKey),
    ]);
  }
}
