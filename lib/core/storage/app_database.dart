import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/common.dart';

import 'app_json_store.dart';
import 'app_storage_keys.dart';

part 'app_database.g.dart';

/// One durable row in the app's local record store.
///
/// Records keep their domain payload as JSON so existing model serialization
/// remains the compatibility boundary. SQLite owns ordering, indexing,
/// transactions, and incremental replacement of changed records.
class StorageRows extends Table {
  TextColumn get collection => text()();

  TextColumn get recordId => text()();

  IntColumn get position => integer()();

  IntColumn get updatedAt => integer()();

  TextColumn get payload => text()();

  @override
  Set<Column<Object>> get primaryKey => {collection, recordId};
}

class StorageMetadata extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

@DriftDatabase(tables: [StorageRows, StorageMetadata])
class AppDatabase extends _$AppDatabase implements AppRecordStore {
  AppDatabase(super.e);

  factory AppDatabase.defaults() {
    return AppDatabase(
      driftDatabase(
        name: 'cyshine_music',
        native: DriftNativeOptions(
          shareAcrossIsolates: true,
          databaseDirectory: getApplicationSupportDirectory,
          setup: _configureSqlite,
        ),
      ),
    );
  }

  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  static void _configureSqlite(CommonDatabase database) {
    database.execute('PRAGMA journal_mode = WAL');
    database.execute('PRAGMA synchronous = NORMAL');
    database.execute('PRAGMA busy_timeout = 5000');
    database.execute('PRAGMA foreign_keys = ON');
  }

  final Map<String, List<Map<String, dynamic>>> _cache = {};
  final Map<String, List<Map<String, dynamic>>> _persisted = {};
  final Map<String, Future<void>> _writeChains = {};
  final Map<String, int> _writeRevisions = {};

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX IF NOT EXISTS storage_rows_order_idx '
        'ON storage_rows (collection, position)',
      );
    },
    onUpgrade: (m, from, to) async {
      if (from < 1) {
        await m.createAll();
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Opens SQLite, loads the in-memory read snapshot, and imports the four
  /// legacy list stores exactly once. Legacy files remain available for a
  /// startup fallback while the migration is being adopted.
  static Future<AppDatabase> open(SharedPreferences prefs) async {
    final database = AppDatabase.defaults();
    try {
      await database._loadCache();
      final migrated = await database._metadataValue(
        'legacy_lists_imported_v1',
      );
      if (migrated == 'true') return database;

      final legacy = await AppJsonStore.open(prefs, keys: appStorageKeys);
      await database._importLegacyOnce(legacy);
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  /// Loads the database snapshot and imports legacy rows when the migration
  /// marker is absent. Exposed for file-backed and in-memory storage tests.
  Future<void> initializeFromLegacy(AppRecordStore legacy) async {
    await _loadCache();
    final migrated = await _metadataValue('legacy_lists_imported_v1');
    if (migrated == 'true') return;
    await _importLegacyOnce(legacy);
  }

  Future<void> _loadCache() async {
    final rows =
        await (select(storageRows)..orderBy([
              (row) => OrderingTerm.asc(row.collection),
              (row) => OrderingTerm.asc(row.position),
            ]))
            .get();
    final encoded = [
      for (final row in rows)
        <String, String>{'collection': row.collection, 'payload': row.payload},
    ];
    final decodedRows = encoded.length > 32
        ? await compute(_decodeStorageRows, encoded)
        : _decodeStorageRows(encoded);
    _cache.clear();
    _persisted.clear();
    for (final row in decodedRows) {
      final collection = row['collection'];
      final map = row['value'];
      if (collection is! String || map is! Map<String, dynamic>) continue;
      _cache.putIfAbsent(collection, () => []).add(map);
      _persisted
          .putIfAbsent(collection, () => [])
          .add(Map<String, dynamic>.from(map));
    }
    for (final collection in appStorageCollections.values) {
      _cache.putIfAbsent(collection, () => const []);
      _persisted.putIfAbsent(collection, () => const []);
    }
  }

  Future<void> _importLegacyOnce(AppRecordStore legacy) async {
    for (final key in appStorageKeys) {
      final collection = appStorageCollections[key]!;
      if ((_persisted[collection] ?? const []).isNotEmpty) continue;
      final rows = legacy.readJsonList(key);
      if (rows.isEmpty) continue;
      await _replaceCollection(collection, rows);
      _persisted[collection] = List<Map<String, dynamic>>.unmodifiable([
        for (final row in rows) Map<String, dynamic>.from(row),
      ]);
    }

    await transaction(() async {
      await into(storageMetadata).insertOnConflictUpdate(
        const StorageMetadataCompanion(
          key: Value('legacy_lists_imported_v1'),
          value: Value('true'),
        ),
      );
    });
    await _loadCache();
  }

  Future<String?> _metadataValue(String key) async {
    final row = await (select(
      storageMetadata,
    )..where((item) => item.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  @override
  List<Map<String, dynamic>> readJsonList(String key) {
    final collection = appStorageCollections[key];
    if (collection == null) return const <Map<String, dynamic>>[];
    final rows = _cache[collection] ?? const <Map<String, dynamic>>[];
    return List<Map<String, dynamic>>.unmodifiable(rows);
  }

  @override
  Future<void> writeJsonList(String key, List<Map<String, dynamic>> items) {
    final collection = appStorageCollections[key];
    if (collection == null) {
      throw ArgumentError.value(key, 'key', 'Unknown app storage key');
    }

    final snapshot = List<Map<String, dynamic>>.unmodifiable([
      for (final item in items) Map<String, dynamic>.from(item),
    ]);
    _cache[collection] = snapshot;
    final revision = (_writeRevisions[key] ?? 0) + 1;
    _writeRevisions[key] = revision;

    Future<void> run() async {
      if (revision != _writeRevisions[key]) return;
      await _replaceCollection(collection, snapshot);
      _persisted[collection] = snapshot;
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
    final collection = appStorageCollections[key];
    if (collection == null) {
      throw ArgumentError.value(key, 'key', 'Unknown app storage key');
    }
    final deletedIds = deletes.toSet();
    final cached = _cache[collection] ?? const <Map<String, dynamic>>[];
    _cache[collection] = _applyDiffToRows(cached, upserts, deletedIds);

    Future<void> run() async {
      final previous = _persisted[collection] ?? const [];
      final next = _applyDiffToRows(previous, upserts, deletedIds);
      await _writeDiffToDatabase(collection, previous, upserts, deletedIds);
      _persisted[collection] = next;
    }

    final previous = _writeChains[key] ?? Future<void>.value();
    final next = previous.then((_) => run(), onError: (_) => run());
    _writeChains[key] = next;
    return next;
  }

  List<Map<String, dynamic>> _applyDiffToRows(
    List<Map<String, dynamic>> current,
    List<AppRecordMutation> upserts,
    Set<String> deletes,
  ) {
    final byId = <String, ({int position, Map<String, dynamic> value})>{};
    for (var index = 0; index < current.length; index++) {
      byId[_recordId(current[index], index)] = (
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
    return List<Map<String, dynamic>>.unmodifiable([
      for (final row in ordered) row.value,
    ]);
  }

  Future<void> _writeDiffToDatabase(
    String collection,
    List<Map<String, dynamic>> previous,
    List<AppRecordMutation> upserts,
    Set<String> deletes,
  ) async {
    final oldById = <String, int>{};
    for (var index = 0; index < previous.length; index++) {
      oldById[_recordId(previous[index], index)] = index;
    }

    final changed = <StorageRowsCompanion>[];
    for (final mutation in upserts) {
      final payload = jsonEncode(mutation.value);
      final oldIndex = oldById[mutation.id];
      final oldPayload = oldIndex == null
          ? null
          : jsonEncode(previous[oldIndex]);
      if (oldIndex == null ||
          oldIndex != mutation.position ||
          oldPayload != payload) {
        changed.add(
          StorageRowsCompanion.insert(
            collection: collection,
            recordId: mutation.id,
            position: mutation.position,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
            payload: payload,
          ),
        );
      }
    }

    final removed = <String>[...deletes.where(oldById.containsKey)];
    if (changed.isEmpty && removed.isEmpty) return;

    await transaction(() async {
      for (final id in removed) {
        await (delete(storageRows)..where(
              (row) =>
                  row.collection.equals(collection) & row.recordId.equals(id),
            ))
            .go();
      }
      if (changed.isNotEmpty) {
        await batch((batch) {
          batch.insertAllOnConflictUpdate(storageRows, changed);
        });
      }
    });
  }

  Future<void> _replaceCollection(
    String collection,
    List<Map<String, dynamic>> rows,
  ) async {
    final oldRows = _persisted[collection] ?? const [];
    final oldById = <String, ({int position, String payload})>{};
    for (var index = 0; index < oldRows.length; index++) {
      final row = oldRows[index];
      final id = _recordId(row, index);
      oldById[id] = (position: index, payload: jsonEncode(row));
    }

    final desiredById = <String, ({int position, String payload})>{};
    final companions = <StorageRowsCompanion>[];
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      final id = _recordId(row, index);
      final payload = jsonEncode(row);
      desiredById[id] = (position: index, payload: payload);
      final old = oldById[id];
      if (old == null || old.position != index || old.payload != payload) {
        companions.add(
          StorageRowsCompanion.insert(
            collection: collection,
            recordId: id,
            position: index,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
            payload: payload,
          ),
        );
      }
    }

    final removed = oldById.keys
        .where((id) => !desiredById.containsKey(id))
        .toList(growable: false);
    if (companions.isEmpty && removed.isEmpty) return;

    await transaction(() async {
      for (final id in removed) {
        await (delete(storageRows)..where(
              (row) =>
                  row.collection.equals(collection) & row.recordId.equals(id),
            ))
            .go();
      }
      if (companions.isNotEmpty) {
        await batch((batch) {
          batch.insertAllOnConflictUpdate(storageRows, companions);
        });
      }
    });
  }

  String _recordId(Map<String, dynamic> row, int index) {
    final value = row['id'];
    if (value is String && value.trim().isNotEmpty) return value;
    return '__row_$index';
  }
}

List<Map<String, dynamic>> _decodeStorageRows(
  List<Map<String, String>> encoded,
) {
  final decodedRows = <Map<String, dynamic>>[];
  for (final row in encoded) {
    try {
      final decoded = jsonDecode(row['payload']!);
      if (decoded is! Map) continue;
      decodedRows.add({
        'collection': row['collection']!,
        'value': Map<String, dynamic>.from(decoded),
      });
    } catch (_) {
      // A single damaged record must not hide other records.
    }
  }
  return decodedRows;
}
