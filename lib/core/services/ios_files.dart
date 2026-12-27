import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ios_paths.dart';

abstract final class IosFiles {
  static const _channel = MethodChannel('cy_shine_music/ios_files');
  static const _homesKey = 'ios_data_containers';

  static Future<void> initialize(SharedPreferences prefs) async {
    final docs = await getApplicationDocumentsDirectory();
    final homes = prefs.getStringList(_homesKey) ?? [];
    final folders = await _channel.invokeMapMethod<String, String>('restore');
    IosPaths.configure(docs.path, homes, folders ?? const {});
    if (!homes.contains(docs.parent.path)) {
      await prefs.setStringList(_homesKey, [...homes, docs.parent.path]);
    }
    await Directory(IosPaths.music!).create(recursive: true);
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
