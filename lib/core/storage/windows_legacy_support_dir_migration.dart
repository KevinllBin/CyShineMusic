import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// TEMPORARY one-time Windows migration: moves application support data from
/// `%APPDATA%\com.cyshine\CyShineMusic` to `%APPDATA%\CyShineMusic`.
///
/// Remove this file, its call in `lib/main.dart`, and
/// `test/windows_legacy_support_dir_migration_test.dart` once legacy Windows
/// installs no longer need migrating.
const String _kLegacyCompanyDirName = 'com.cyshine';
const String _kAppDirName = 'CyShineMusic';
const String _kSharedPreferencesFileName = 'shared_preferences.json';
const String _kCustomFontPathPrefKey = 'flutter.app_custom_font_path';

Future<void> migrateWindowsLegacySupportDirIfNeeded() async {
  if (!Platform.isWindows) return;
  try {
    final targetDir = await getApplicationSupportDirectory();
    final normalizedTarget = p.windows.normalize(targetDir.path);
    final baseName = p.windows.basename(normalizedTarget).toLowerCase();
    final parentDir = p.windows.dirname(normalizedTarget);
    final parentName = p.windows.basename(parentDir).toLowerCase();

    // Guard against running on an un-rebuilt binary that still emits CompanyName.
    if (baseName != _kAppDirName.toLowerCase() ||
        parentName == _kLegacyCompanyDirName.toLowerCase()) {
      return;
    }

    final legacyDir = Directory(
      p.windows.join(parentDir, _kLegacyCompanyDirName, _kAppDirName),
    );
    await migrateWindowsLegacySupportDirectory(
      targetDir: Directory(normalizedTarget),
      legacyDir: legacyDir,
    );
  } catch (_) {
    // Migration is best-effort and must never block app startup.
  }
}

/// Moves data from [legacyDir] into [targetDir] if [legacyDir] has data and
/// [targetDir] is missing or empty. Returns `true` if migration ran.
Future<bool> migrateWindowsLegacySupportDirectory({
  required Directory targetDir,
  required Directory legacyDir,
}) async {
  final normalizedTarget = p.windows.normalize(targetDir.path);
  final normalizedLegacy = p.windows.normalize(legacyDir.path);
  if (p.windows.equals(normalizedTarget, normalizedLegacy)) return false;
  if (!await legacyDir.exists()) return false;

  // path_provider_windows pre-creates an empty target directory, so check
  // contents rather than existence to avoid clobbering existing new data.
  if (await targetDir.exists() &&
      !await targetDir.list(followLinks: false).isEmpty) {
    return false;
  }

  if (await legacyDir.list(followLinks: false).isEmpty) {
    await _deleteIfEmpty(legacyDir);
    await _cleanupLegacyCompanyDir(legacyDir.parent);
    return false;
  }

  var movedAtomically = false;
  try {
    if (await targetDir.exists()) {
      await targetDir.delete();
    }
    await legacyDir.rename(normalizedTarget);
    movedAtomically = true;
  } on FileSystemException {
    // Fall back to moving top-level entries individually.
  }

  if (!movedAtomically) {
    await targetDir.create(recursive: true);
    await for (final entity in legacyDir.list(followLinks: false)) {
      final destPath = p.windows.join(
        normalizedTarget,
        p.windows.basename(entity.path),
      );
      await _moveEntity(entity, destPath);
    }
    await _deleteIfEmpty(legacyDir);
  }

  await _rewriteCustomFontPath(
    targetDir: Directory(normalizedTarget),
    normalizedLegacyDir: normalizedLegacy,
    normalizedTargetDir: normalizedTarget,
  );
  await _cleanupLegacyCompanyDir(legacyDir.parent);
  return true;
}

Future<void> _moveEntity(FileSystemEntity entity, String destPath) async {
  try {
    await entity.rename(destPath);
    return;
  } on FileSystemException {
    // Fall back to copy + best-effort delete when rename fails across volumes or locks.
  }

  if (entity is File) {
    await entity.copy(destPath);
    await _tryDelete(entity);
  } else if (entity is Directory) {
    final destDir = Directory(destPath);
    await destDir.create(recursive: true);
    await for (final child in entity.list(followLinks: false)) {
      final childDest = p.windows.join(
        destPath,
        p.windows.basename(child.path),
      );
      await _moveEntity(child, childDest);
    }
    await _deleteIfEmpty(entity);
  }
}

Future<void> _rewriteCustomFontPath({
  required Directory targetDir,
  required String normalizedLegacyDir,
  required String normalizedTargetDir,
}) async {
  try {
    final prefsFile = File(
      p.windows.join(targetDir.path, _kSharedPreferencesFileName),
    );
    if (!await prefsFile.exists()) return;

    final decoded = jsonDecode(await prefsFile.readAsString());
    if (decoded is! Map<String, dynamic>) return;

    final rawFontPath = decoded[_kCustomFontPathPrefKey];
    if (rawFontPath is! String || rawFontPath.isEmpty) return;

    final normalizedFontPath = p.windows.normalize(rawFontPath);
    final legacyPrefix = normalizedLegacyDir.endsWith(r'\')
        ? normalizedLegacyDir
        : '$normalizedLegacyDir\\';
    if (!normalizedFontPath.toLowerCase().startsWith(
      legacyPrefix.toLowerCase(),
    )) {
      return;
    }

    final relativeTail = normalizedFontPath.substring(legacyPrefix.length);
    final targetPrefix = normalizedTargetDir.endsWith(r'\')
        ? normalizedTargetDir
        : '$normalizedTargetDir\\';
    decoded[_kCustomFontPathPrefKey] = '$targetPrefix$relativeTail';

    final tempFile = File('${prefsFile.path}.tmp');
    await tempFile.writeAsString(jsonEncode(decoded), flush: true);
    await tempFile.rename(prefsFile.path);
  } catch (_) {
    // Keep migrated preferences intact even if rewriting the font path fails.
  }
}

Future<void> _cleanupLegacyCompanyDir(Directory legacyCompanyDir) async {
  if (p.windows.basename(legacyCompanyDir.path).toLowerCase() !=
      _kLegacyCompanyDirName.toLowerCase()) {
    return;
  }
  await _deleteIfEmpty(legacyCompanyDir);
}

Future<void> _deleteIfEmpty(Directory dir) async {
  try {
    if (await dir.exists() && await dir.list(followLinks: false).isEmpty) {
      await dir.delete();
    }
  } catch (_) {
    // Best-effort cleanup only.
  }
}

Future<void> _tryDelete(FileSystemEntity entity) async {
  try {
    if (await entity.exists()) {
      await entity.delete();
    }
  } catch (_) {
    // Best-effort cleanup only.
  }
}
