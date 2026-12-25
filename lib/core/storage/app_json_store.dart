import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_store.dart';

/// Storage contract used by the list stores.
///
/// [AppJsonStore] remains the compatibility implementation for tests and as a
/// last-resort fallback when SQLite cannot be opened. Production startup
/// injects the Drift-backed implementation from [app_database.dart].
abstract interface class AppRecordStore {
  List<Map<String, dynamic>> readJsonList(String key);

  Future<void> writeJsonList(String key, List<Map<String, dynamic>> items);

  Future<void> applyJsonDiff(
    String key, {
    required List<AppRecordMutation> upserts,
    required Iterable<String> deletes,
  });
}

class AppRecordMutation {
  const AppRecordMutation({
    required this.id,
    required this.position,
    required this.value,
  });

  final String id;
  final int position;
  final Map<String, dynamic> value;
}

class AppRecordDiff {
  const AppRecordDiff({required this.upserts, required this.deletes});

  final List<AppRecordMutation> upserts;
  final List<String> deletes;

  bool get isEmpty => upserts.isEmpty && deletes.isEmpty;
}

AppRecordDiff diffAppRecords<T>({
  required List<T> previous,
  required List<T> current,
  required String Function(T value) idOf,
  required Map<String, dynamic> Function(T value) toJson,
}) {
  final previousIds = <String, T>{};
  final previousPositions = <String, int>{};
  for (var index = 0; index < previous.length; index++) {
    final value = previous[index];
    previousIds[idOf(value)] = value;
    previousPositions[idOf(value)] = index;
  }

  final currentIds = <String>{};
  final upserts = <AppRecordMutation>[];
  for (var index = 0; index < current.length; index++) {
    final value = current[index];
    final id = idOf(value);
    currentIds.add(id);
    final old = previousIds[id];
    if (old == null ||
        !identical(old, value) ||
        previousPositions[id] != index) {
      upserts.add(
        AppRecordMutation(id: id, position: index, value: toJson(value)),
      );
    }
  }

  return AppRecordDiff(
    upserts: List<AppRecordMutation>.unmodifiable(upserts),
    deletes: List<String>.unmodifiable([
      for (final old in previous)
        if (!currentIds.contains(idOf(old))) idOf(old),
    ]),
  );
}

final appStorageProvider = Provider<AppRecordStore>(
  (ref) => AppJsonStore(ref.read(sharedPreferencesProvider)),
);

/// Kept as an alias so existing test overrides and integrations remain valid.
final appJsonStoreProvider = appStorageProvider;

/// File-backed JSON list store under [getApplicationSupportDirectory] with a
/// transparent [SharedPreferences] fallback when opened without a directory
/// (such as in widget/unit tests).
class AppJsonStore implements AppRecordStore {
  AppJsonStore(
    this._prefs, {
    Directory? directory,
    Map<String, List<Map<String, dynamic>>>? preloaded,
  }) : _directory = directory,
       _cache = preloaded == null
           ? <String, List<Map<String, dynamic>>>{}
           : Map<String, List<Map<String, dynamic>>>.of(preloaded);

  final SharedPreferences _prefs;
  final Directory? _directory;
  final Map<String, List<Map<String, dynamic>>> _cache;
  final Map<String, Future<void>> _writeChains = <String, Future<void>>{};
  final Map<String, int> _writeRevisions = <String, int>{};
  Future<void> _legacyRemoveChain = Future<void>.value();

  static Future<AppJsonStore> open(
    SharedPreferences prefs, {
    Directory? directory,
    Iterable<String> keys = const [],
  }) async {
    final Directory dir;
    try {
      dir = directory ?? await getApplicationSupportDirectory();
    } catch (_) {
      return AppJsonStore(prefs);
    }

    final preloaded = <String, List<Map<String, dynamic>>>{};
    final legacyKeysToRemove = <String>[];

    await Future.wait([
      for (final key in keys)
        _openKey(
          prefs: prefs,
          directory: dir,
          key: key,
          preloaded: preloaded,
          legacyKeysToRemove: legacyKeysToRemove,
        ),
    ]);

    for (final key in legacyKeysToRemove) {
      try {
        await prefs.remove(key);
      } catch (_) {
        // Legacy key cleanup is best-effort; the file copy is already canonical.
      }
    }

    return AppJsonStore(prefs, directory: dir, preloaded: preloaded);
  }

  static Future<void> _openKey({
    required SharedPreferences prefs,
    required Directory directory,
    required String key,
    required Map<String, List<Map<String, dynamic>>> preloaded,
    required List<String> legacyKeysToRemove,
  }) async {
    final file = _fileFor(directory, key);
    try {
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = await compute(_decodeJsonFileText, raw);
        if (decoded != null) {
          preloaded[key] = decoded;
          if (prefs.containsKey(key)) {
            legacyKeysToRemove.add(key);
          }
          return;
        }
      }
    } catch (_) {
      // Fall through to legacy migration or empty state on corrupt/unreadable files.
    }

    final legacy = prefs.get(key);
    if (legacy != null) {
      final decoded = await compute(_decodeLegacyPrefValue, legacy);
      preloaded[key] = decoded;
      try {
        final encoded = await compute(_encodeJsonList, decoded);
        await _writeAtomic(directory, file, encoded);
        legacyKeysToRemove.add(key);
      } catch (_) {
        // Keep the legacy key intact if writing the file copy failed.
      }
      return;
    }

    preloaded[key] = const <Map<String, dynamic>>[];
  }

  @override
  List<Map<String, dynamic>> readJsonList(String key) {
    final directory = _directory;
    if (directory == null) {
      return _decodeLegacyPrefValue(_prefs.get(key));
    }
    if (_cache.containsKey(key)) {
      return _cache[key]!;
    }
    if (_prefs.containsKey(key)) {
      final decoded = _decodeLegacyPrefValue(_prefs.get(key));
      _cache[key] = decoded;
      return decoded;
    }
    return const <Map<String, dynamic>>[];
  }

  @override
  Future<void> writeJsonList(String key, List<Map<String, dynamic>> items) {
    final snapshot = List<Map<String, dynamic>>.unmodifiable([
      for (final item in items) Map<String, dynamic>.from(item),
    ]);
    final directory = _directory;
    if (directory != null) {
      _cache[key] = snapshot;
    }
    final revision = (_writeRevisions[key] ?? 0) + 1;
    _writeRevisions[key] = revision;

    Future<void> run() async {
      if (revision != _writeRevisions[key]) return;
      if (directory == null) {
        final rows = [for (final item in snapshot) jsonEncode(item)];
        await _prefs.setStringList(key, rows);
        return;
      }

      final raw = await compute(_encodeJsonList, snapshot);
      if (revision != _writeRevisions[key]) return;

      final file = _fileFor(directory, key);
      await _writeAtomic(directory, file, raw);
      if (_prefs.containsKey(key)) {
        _scheduleLegacyKeyRemoval(key);
      }
    }

    final previous = _writeChains[key] ?? Future<void>.value();
    final next = previous.then((_) => run(), onError: (_) => run());
    _writeChains[key] = next;
    return next;
  }

  @override
  Future<void> applyJsonDiff(
    String key, {
    required List<AppRecordMutation> upserts,
    required Iterable<String> deletes,
  }) {
    final byId = <String, ({int position, Map<String, dynamic> value})>{};
    final current = readJsonList(key);
    for (var index = 0; index < current.length; index++) {
      byId[_appRecordId(current[index], index)] = (
        position: index,
        value: Map<String, dynamic>.from(current[index]),
      );
    }
    for (final id in deletes) {
      byId.remove(id);
    }
    for (final mutation in upserts) {
      byId[mutation.id] = (
        position: mutation.position,
        value: Map<String, dynamic>.from(mutation.value),
      );
    }
    final ordered = byId.values.toList()
      ..sort((a, b) => a.position.compareTo(b.position));
    return writeJsonList(key, [for (final row in ordered) row.value]);
  }

  void _scheduleLegacyKeyRemoval(String key) {
    _legacyRemoveChain = _legacyRemoveChain.then(
      (_) => _removeLegacyKey(key),
      onError: (_) => _removeLegacyKey(key),
    );
  }

  Future<void> _removeLegacyKey(String key) async {
    try {
      if (_prefs.containsKey(key)) {
        await _prefs.remove(key);
      }
    } catch (_) {
      // Best-effort cleanup after file persistence succeeds.
    }
  }

  static File _fileFor(Directory directory, String key) =>
      File('${directory.path}${Platform.pathSeparator}$key.json');

  static Future<void> _writeAtomic(
    Directory directory,
    File target,
    String contents,
  ) async {
    await directory.create(recursive: true);
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(contents, flush: true);
    await temp.rename(target.path);
  }
}

String _encodeJsonList(List<Map<String, dynamic>> items) => jsonEncode(items);

List<Map<String, dynamic>>? _decodeJsonFileText(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    final out = <Map<String, dynamic>>[];
    for (final item in decoded) {
      final map = _coerceMap(item);
      if (map != null) out.add(map);
    }
    return List<Map<String, dynamic>>.unmodifiable(out);
  } catch (_) {
    return null;
  }
}

List<Map<String, dynamic>> _decodeLegacyPrefValue(Object? stored) {
  final values = <Object?>[];
  if (stored is List) {
    values.addAll(stored);
  } else if (stored is String) {
    try {
      final decoded = jsonDecode(stored);
      if (decoded is List) {
        values.addAll(decoded);
      } else {
        values.add(decoded);
      }
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  } else {
    return const <Map<String, dynamic>>[];
  }

  final out = <Map<String, dynamic>>[];
  for (final value in values) {
    Object? decoded = value;
    if (value is String) {
      try {
        decoded = jsonDecode(value);
      } catch (_) {
        continue;
      }
    }
    final map = _coerceMap(decoded);
    if (map != null) out.add(map);
  }
  return List<Map<String, dynamic>>.unmodifiable(out);
}

Map<String, dynamic>? _coerceMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    try {
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }
  return null;
}

String _appRecordId(Map<String, dynamic> value, int index) {
  final id = value['id'];
  if (id is String && id.trim().isNotEmpty) return id;
  return '__row_$index';
}
