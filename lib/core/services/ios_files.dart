import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';
import 'ios_paths.dart';

abstract final class IosFiles {
  static const _channel = MethodChannel('cy_shine_music/ios_files');
  static const _homesKey = 'ios_data_containers';

  static Future<void> initialize(SharedPreferences prefs) async {
    final docs = await getApplicationDocumentsDirectory();
    final homes = prefs.getStringList(_homesKey) ?? [];
    IosPaths.configure(docs.path, homes, const {});
    try {
      final folders = await _channel
          .invokeMapMethod<String, String>('restore')
          .timeout(const Duration(seconds: 3));
      if (folders != null) IosPaths.configure(docs.path, homes, folders);
    } catch (error) {
      // Offline file providers must not block the app's own music library.
      unawaited(AppLogger.write('ios-files', 'restore folders failed: $error'));
    }
    if (!homes.contains(docs.parent.path)) {
      await prefs.setStringList(_homesKey, [...homes, docs.parent.path]);
    }
    try {
      await Directory(IosPaths.music!).create(recursive: true);
    } on FileSystemException catch (error) {
      unawaited(AppLogger.write('ios-files', 'create Music failed: $error'));
    }
  }

  static Future<String?> pickDirectory(String? initial) async {
    final path = await _channel.invokeMethod<String>('pickDirectory', initial);
    if (path != null) IosPaths.remember(path);
    return path;
  }

  static Future<({int imported, int failed})?> importAudio() async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'importAudio',
    );
    if (result == null) return null;
    return (
      imported: (result['paths'] as List).length,
      failed: result['failed'] as int,
    );
  }
}
