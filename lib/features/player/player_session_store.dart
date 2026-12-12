import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import 'player_session_snapshot.dart';

const String playerSessionSnapshotStorageKey = 'player_session_snapshot_v1';
const String playerSessionCheckpointStorageKey = 'player_session_checkpoint_v1';

final playerSessionStoreProvider = Provider<PlayerSessionStore>(
  (ref) => PlayerSessionStore(ref.read(sharedPreferencesProvider)),
);

class PlayerSessionStore {
  PlayerSessionStore(this._prefs);

  final SharedPreferences _prefs;
  Directory? _directory;
  final _records = <String, String?>{};

  /// The Windows preferences plugin rewrites every preference synchronously,
  /// even for a position checkpoint. Load just these two records before use.
  static Future<PlayerSessionStore> openWindows(
    SharedPreferences prefs, {
    Directory? directory,
  }) async {
    final store = PlayerSessionStore(prefs);
    try {
      final support = directory ?? await getApplicationSupportDirectory();
      for (final key in const [
        playerSessionSnapshotStorageKey,
        playerSessionCheckpointStorageKey,
      ]) {
        final file = File('${support.path}/$key.json');
        final raw = await file.exists()
            ? await file.readAsString()
            : prefs.get(key);
        store._records[key] = raw is String && raw != 'null' ? raw : null;
      }
      store._directory = support;
    } on Exception {
      // Keep the existing session store available if the directory is unavailable.
    }
    return store;
  }

  String? _get(String key) =>
      _directory == null ? _prefs.getString(key) : _records[key];

  Future<void> _put(String key, String? value) async {
    final directory = _directory;
    if (directory == null) {
      if (value != null) {
        await _prefs.setString(key, value);
      } else if (_prefs.containsKey(key)) {
        await _prefs.remove(key);
      }
      return;
    }
    if (_records[key] == value) return;
    final file = File('${directory.path}/$key.json');
    final temp = File('${file.path}.tmp');
    // A persisted null also masks an older record left in shared preferences.
    await temp.writeAsString(value ?? 'null', flush: true);
    await temp.rename(file.path);
    _records[key] = value;
  }

  PlayerSessionSnapshot? read() {
    final snapshot = _readSnapshot();
    if (snapshot == null) return null;

    final checkpoint = _readCheckpoint();
    return checkpoint == null ? snapshot : snapshot.applyCheckpoint(checkpoint);
  }

  Future<void> writeSnapshot(PlayerSessionSnapshot snapshot) async {
    // A checkpoint for the same track may be older than this structural save.
    // Remove it first so it cannot override the newly written position.
    final raw = _directory == null
        ? _encodeSnapshot(snapshot)
        : await compute(_encodeSnapshot, snapshot);
    await _put(playerSessionCheckpointStorageKey, null);
    await _put(playerSessionSnapshotStorageKey, raw);
  }

  Future<void> writeCheckpoint(PlayerSessionCheckpoint checkpoint) async {
    await _put(
      playerSessionCheckpointStorageKey,
      jsonEncode(checkpoint.toJson()),
    );
  }

  Future<void> clear() async {
    await _put(playerSessionCheckpointStorageKey, null);
    await _put(playerSessionSnapshotStorageKey, null);
  }

  PlayerSessionSnapshot? _readSnapshot() {
    try {
      final raw = _get(playerSessionSnapshotStorageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      return PlayerSessionSnapshot.tryFromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  PlayerSessionCheckpoint? _readCheckpoint() {
    try {
      final raw = _get(playerSessionCheckpointStorageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      return PlayerSessionCheckpoint.tryFromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }
}

String _encodeSnapshot(PlayerSessionSnapshot snapshot) =>
    jsonEncode(snapshot.toJson());
