import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/enums.dart';
import '../models/music_url.dart';

/// Only complete files have a stable name. A crash can leave a .part file
/// but never a readable index entry pointing at incomplete audio.
class AudioFileCache {
  AudioFileCache(this._directory, {this.maxBytes = 1024 * 1024 * 1024});

  final Future<Directory> Function() _directory;
  final int maxBytes;
  final _files = <String, _Entry>{};
  final _pins = <String, int>{};
  int _bytes = 0;
  Future<Directory?>? _initializing;
  static final _name = RegExp(
    r'^([a-f0-9]{64})\.([a-z0-9_]+)\.(\d+)\.([a-z0-9]{1,8})$',
  );

  Future<Directory?> _init() async {
    try {
      final dir = await _directory();
      await dir.create(recursive: true);
      final entries = <_Entry>[];
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File) continue;
        final name = p.basename(file.path);
        final match = _name.firstMatch(name);
        if (match == null) {
          if (name.endsWith('.part')) await _delete(file);
          continue;
        }
        final stat = await file.stat();
        final quality = Quality.tryFromCode(match[2]!);
        if (quality == null ||
            stat.size == 0 ||
            stat.size != int.tryParse(match[3]!)) {
          await _delete(file);
          continue;
        }
        entries.add(_Entry(match[1]!, file, stat.size, quality, stat.modified));
      }
      entries.sort((a, b) => a.used.compareTo(b.used));
      for (final entry in entries) {
        _remember(entry);
      }
      await _trim();
      return dir;
    } catch (_) {
      // Playback must still work on a read-only or full disk.
      return null;
    }
  }

  Future<MusicUrl?> find(String key) async {
    await (_initializing ??= _init());
    final entry = _files[key];
    if (entry == null) return null;
    try {
      if (await entry.file.length() != entry.bytes) {
        await remove(key);
        return null;
      }
      await entry.file.setLastModified(DateTime.now());
    } on FileSystemException {
      await remove(key);
      return null;
    }
    if (_files[key] != entry) return null;
    _files.remove(key);
    _files[key] = entry;
    _pins[key] = (_pins[key] ?? 0) + 1;
    var released = false;
    return MusicUrl(
      url: entry.file.uri.toString(),
      fileName: p.basename(entry.file.path),
      type: entry.quality,
      release: () async {
        if (released) return;
        released = true;
        final left = _pins[key]! - 1;
        if (left == 0) {
          _pins.remove(key);
        } else {
          _pins[key] = left;
        }
        await _trim();
      },
    );
  }

  Future<AudioCacheWriter?> begin(
    String key,
    Quality quality,
    String extension,
  ) async {
    final dir = await (_initializing ??= _init());
    if (dir == null || maxBytes <= 0) return null;
    if (!_name.hasMatch('$key.${quality.code}.1.$extension')) return null;
    return AudioCacheWriter._(this, dir, key, quality, extension);
  }

  Future<void> remove(String key) async {
    final entry = _files.remove(key);
    if (entry == null) return;
    _bytes -= entry.bytes;
    await _delete(entry.file);
  }

  void _remember(_Entry entry) {
    final previous = _files.remove(entry.key);
    _bytes += entry.bytes - (previous?.bytes ?? 0);
    _files[entry.key] = entry;
  }

  Future<void> _trim() async {
    if (_bytes <= maxBytes) return;
    for (final key in _files.keys.toList()) {
      if (_bytes <= maxBytes) return;
      if (!_pins.containsKey(key)) await remove(key);
    }
  }
}

class _Entry {
  const _Entry(this.key, this.file, this.bytes, this.quality, this.used);
  final String key;
  final File file;
  final int bytes;
  final Quality quality;
  final DateTime used;
}

/// Range responses can overlap or arrive out of order. Sparse file size
/// alone says nothing about holes. Publish only after covering [0, size).
class AudioCacheWriter {
  AudioCacheWriter._(
    this._owner,
    this._dir,
    this._key,
    this._quality,
    this._ext,
  );
  final AudioFileCache _owner;
  final Directory _dir;
  final String _key;
  final Quality _quality;
  final String _ext;
  final _ranges = <({int start, int end})>[];
  Future<void> _pending = Future.value();
  RandomAccessFile? _handle;
  File? _part;
  int? _size;
  int _position = 0;
  bool _closed = false;

  Future<void> write(int offset, List<int> bytes, int size) {
    if (_closed || bytes.isEmpty) return _pending;
    return _pending = _pending
        .then((_) async {
          if (_closed) return;
          _size ??= size;
          final end = offset + bytes.length;
          if (size != _size ||
              size > _owner.maxBytes ||
              offset < 0 ||
              end > size) {
            return _discard();
          }
          if (_handle == null) {
            _part = File(
              p.join(_dir.path, '$_key.$pid.${identityHashCode(this)}.part'),
            );
            _handle = await _part!.open(mode: FileMode.write);
          }
          if (offset != _position) await _handle!.setPosition(offset);
          await _handle!.writeFrom(bytes);
          _position = end;
          _cover(offset, end);
        })
        .catchError((Object _) => _discard());
  }

  void _cover(int start, int end) {
    for (var i = _ranges.length - 1; i >= 0; i--) {
      final range = _ranges[i];
      if (range.start > end || range.end < start) continue;
      if (range.start < start) start = range.start;
      if (range.end > end) end = range.end;
      _ranges.removeAt(i);
    }
    _ranges.add((start: start, end: end));
  }

  Future<void> finishRange() => _pending = _pending
      .then((_) async {
        final size = _size;
        if (_closed ||
            size == null ||
            _ranges.length != 1 ||
            _ranges.single.start != 0 ||
            _ranges.single.end != size) {
          return;
        }
        _closed = true;
        await _handle!.close();
        _handle = null;
        if (_owner._files.containsKey(_key)) return _discard();
        final target = p.join(_dir.path, '$_key.${_quality.code}.$size.$_ext');
        final file = await _part!.rename(target);
        _part = null;
        _owner._remember(_Entry(_key, file, size, _quality, DateTime.now()));
        await _owner._trim();
      })
      .catchError((Object _) => _discard());

  Future<void> close() => _pending = _pending.then((_) => _discard());

  Future<void> _discard() async {
    _closed = true;
    try {
      await _handle?.close();
    } on FileSystemException {
      // Best effort on shutdown.
    }
    _handle = null;
    if (_part != null) await _delete(_part!);
    _part = null;
  }
}

Future<void> _delete(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // The OS may already have removed this cache entry.
  }
}
