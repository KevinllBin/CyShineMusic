import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/enums.dart';
import '../models/music_info.dart';
import 'music_source_models.dart';

/// Only this digest is used for filenames. Rotating credentials, updating a
/// script or switching quality must never return a different source's audio.
String playbackKey(
  MusicSourceRecord source,
  MusicInfo music,
  Quality quality, {
  String? card,
}) => mediaDigest([
  source.runtimeKey,
  source.version,
  music.source.code,
  music.id,
  music.meta.songId.toString(),
  music.meta.hash,
  quality.code,
  card,
]);

String mediaDigest(List<Object?> fields) =>
    sha256.convert(utf8.encode(jsonEncode(fields))).toString();

/// In-memory only. Values can contain signed URLs or source-specific metadata.
/// The lookup is always before creating the short-lived loopback resource.
class MediaUrlCache {
  MediaUrlCache({this.limit = 200, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final int limit;
  final DateTime Function() _now;
  final _entries = <String, ({Object value, int until})>{};

  T? read<T extends Object>(String key) {
    final entry = _entries.remove(key);
    if (entry == null ||
        entry.until <= _now().millisecondsSinceEpoch ||
        entry.value is! T) {
      return null;
    }
    _entries[key] = entry;
    return entry.value as T;
  }

  void put(String key, Object value, {Object? expire}) {
    _entries.remove(key);
    if (limit <= 0) return;
    final now = _now().millisecondsSinceEpoch;
    // Unspecified lifetimes get a short lease. Known expiries are absolute
    // seconds or milliseconds. Leave time for the player to actually open it.
    var until = now + 120000;
    if (expire != null) {
      final timestamp = int.tryParse(expire.toString());
      if (timestamp == null || timestamp <= 0) return;
      until = (timestamp < 100000000000 ? timestamp * 1000 : timestamp) - 60000;
      if (until <= now) return;
    }
    _entries[key] = (value: value, until: until);
    if (_entries.length > limit) _entries.remove(_entries.keys.first);
  }

  void remove(String key) => _entries.remove(key);
  void clear() => _entries.clear();
}
