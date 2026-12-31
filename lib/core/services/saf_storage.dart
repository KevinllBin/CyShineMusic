import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_window_service.dart';
import 'ios_files.dart';
import 'ios_paths.dart';
import 'storage_location.dart';
import 'local_audio_library_events.dart';

/// The stored location is either a legacy filesystem path or an opaque SAF URI.
class SafStorage {
  static const _channel = MethodChannel('cy_shine_music/saf_storage');
  static final Map<String, String> _labels = {};
  static const _labelPrefix = 'saf_directory_label:';

  static void loadLabels(SharedPreferences prefs) {
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_labelPrefix),
    )) {
      _labels[key.substring(_labelPrefix.length)] = prefs.getString(key)!;
    }
  }

  static String label(String location) => Platform.isIOS
      ? IosPaths.label(location)
      : _labels[location] ?? storageLocationLabel(location);

  static Future<String?> pickDirectory({
    required bool writable,
    String? initialLocation,
  }) async {
    if (Platform.isIOS) return IosFiles.pickDirectory(initialLocation);
    if (!Platform.isAndroid) {
      return FilePicker.platform.getDirectoryPath(lockParentWindow: true);
    }
    final selected = await _channel.invokeMapMethod<String, dynamic>(
      'pickDirectory',
      {'writable': writable, 'initialUri': initialLocation},
    );
    if (selected == null) return null;
    final uri = selected['uri'] as String;
    final name = selected['name'] as String;
    _labels[uri] = name;
    await (await SharedPreferences.getInstance()).setString(
      '$_labelPrefix$uri',
      name,
    );
    return uri;
  }

  static Future<void> validateDirectory(
    String location, {
    required bool writable,
  }) async {
    if (isContentLocation(location)) {
      await _channel.invokeMethod<void>('validateDirectory', {
        'uri': location,
        'writable': writable,
      });
      return;
    }
    final directory = Directory(location);
    if (!await directory.exists()) throw const FileSystemException('目录不存在');
    if (!writable) {
      await directory.list(followLinks: false).take(1).drain<void>();
      return;
    }
    final probe = await directory.createTemp('.cyshine-probe-');
    try {
      await File('${probe.path}/write-test').writeAsString('ok');
    } finally {
      await probe.delete(recursive: true);
    }
  }

  static Future<List<Map<String, dynamic>>> scan(String uri) async {
    final rows = await _channel.invokeListMethod<dynamic>('scan', {'uri': uri});
    return [
      for (final row in rows ?? []) Map<String, dynamic>.from(row as Map),
    ];
  }

  /// Only the system external-storage provider has a known local mapping.
  /// Other providers remain opaque and cannot filter the local media library.
  static Future<String?> resolveLocalPath(
    String location, {
    bool requireReadable = true,
  }) async {
    if (!isContentLocation(location)) return normalizeStorageLocation(location);
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('resolveLocalPath', {
        'uri': location,
        'requireReadable': requireReadable,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> metadata(String location) async {
    if (isContentLocation(location)) {
      return _channel.invokeMapMethod<String, dynamic>('metadata', {
        'uri': location,
      });
    }
    final stat = await File(location).stat();
    if (stat.type != FileSystemEntityType.file) return null;
    return {
      'fileName': File(location).uri.pathSegments.last,
      'sizeBytes': stat.size,
      'modifiedMs': stat.modified.millisecondsSinceEpoch,
      'createdMs': stat.changed.millisecondsSinceEpoch,
    };
  }

  static Future<String> saveFile(
    String tree,
    String source,
    String name,
  ) async => (await _channel.invokeMethod<String>('saveFile', {
    'uri': tree,
    'source': source,
    'name': name,
  }))!;

  static Future<bool> exists(String location) async {
    if (!isContentLocation(location)) return File(location).exists();
    return await _channel.invokeMethod<bool>('exists', {'uri': location}) ??
        false;
  }

  static Future<int> size(String location) async {
    if (!isContentLocation(location)) return File(location).length();
    return await _channel.invokeMethod<int>('size', {'uri': location}) ?? 0;
  }

  /// Files are removed after confirmation (native on Android, or direct /
  /// Recycle Bin deletion on desktop). Cancellation and partial success are
  /// returned separately so callers retain undeleted records.
  static Future<FileDeletionResult> deleteFiles(
    Iterable<String> locations, {
    bool moveToTrash = true,
  }) async {
    final uniquePaths = locations.where((p) => p.isNotEmpty).toSet().toList();
    if (uniquePaths.isEmpty) {
      return const FileDeletionResult(
        deletedPaths: {},
        failed: {},
        cancelled: false,
      );
    }
    if (!Platform.isAndroid) {
      return _deleteDesktopFiles(uniquePaths, moveToTrash: moveToTrash);
    }
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'deleteFiles',
      {'paths': uniquePaths},
    );
    if (result == null) throw StateError('未收到删除结果');
    final deletion = FileDeletionResult(
      deletedPaths: Set<String>.from(
        result['deletedPaths'] as List? ?? const [],
      ),
      failed: Map<String, String>.from(result['failed'] as Map? ?? const {}),
      cancelled: result['cancelled'] == true,
    );
    await LocalAudioLibraryEvents.deleted(deletion.deletedPaths);
    return deletion;
  }

  static Future<FileDeletionResult> _deleteDesktopFiles(
    List<String> paths, {
    required bool moveToTrash,
  }) async {
    final deletedPaths = <String>{};
    final failed = <String, String>{};
    for (final path in paths) {
      if (isContentLocation(path)) {
        failed[path] = '当前平台不支持删除此路径';
        continue;
      }
      final error = await _deleteDesktopFile(path, moveToTrash: moveToTrash);
      if (error == null) {
        deletedPaths.add(path);
      } else {
        failed[path] = error;
      }
    }
    final deletion = FileDeletionResult(
      deletedPaths: deletedPaths,
      failed: failed,
      cancelled: false,
    );
    if (deletion.deletedPaths.isNotEmpty) {
      await LocalAudioLibraryEvents.deleted(deletion.deletedPaths);
    }
    return deletion;
  }

  static Future<String?> _deleteDesktopFile(
    String path, {
    required bool moveToTrash,
  }) async {
    const retryDelays = [
      Duration.zero,
      Duration(milliseconds: 80),
      Duration(milliseconds: 180),
    ];
    for (var attempt = 0; attempt < retryDelays.length; attempt++) {
      final delay = retryDelays[attempt];
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      final entityType = await FileSystemEntity.type(path, followLinks: false);
      if (entityType == FileSystemEntityType.notFound) {
        return null;
      }
      final lastAttempt = attempt == retryDelays.length - 1;
      try {
        if (DesktopWindowService.isSupported && moveToTrash) {
          final trashed = await DesktopWindowService.moveToTrash(path);
          if (trashed == true) {
            return null;
          }
          // When the native runner is absent (e.g. unit/widget tests), fall
          // through to direct filesystem deletion so tests stay self-contained.
        }
        await File(path).delete();
        return null;
      } on PlatformException catch (error) {
        final code = error.details is int ? error.details as int : null;
        if (!lastAttempt &&
            (error.code == 'SHARING_VIOLATION' || code == 32 || code == 33)) {
          continue;
        }
        return switch (error.code) {
          'INVALID_PATH' => '无效的文件路径',
          'TRASH_ABORTED' => '删除操作已取消',
          'SHARING_VIOLATION' => '文件正被其他程序占用，无法删除',
          'ACCESS_DENIED' => '没有权限删除该文件',
          'TRASH_INCOMPLETE' => '文件未能移至回收站',
          _ => code != null ? '无法移至回收站（错误码 $code）' : (error.message ?? '无法移至回收站'),
        };
      } on FileSystemException catch (error) {
        final code = error.osError?.errorCode;
        if (!lastAttempt && (code == 32 || code == 33)) {
          continue;
        }
        if (code == 32 || code == 33) {
          return '文件正被其他程序占用，无法删除';
        }
        if (code == 5) {
          return '没有权限删除该文件';
        }
        final osMessage = error.osError?.message.trim();
        return (osMessage != null && osMessage.isNotEmpty)
            ? osMessage
            : error.message;
      } catch (error) {
        return '$error';
      }
    }
    return '删除失败，请重试';
  }
}

class FileDeletionResult {
  const FileDeletionResult({
    required this.deletedPaths,
    required this.failed,
    required this.cancelled,
  });

  final Set<String> deletedPaths;
  final Map<String, String> failed;
  final bool cancelled;
}
