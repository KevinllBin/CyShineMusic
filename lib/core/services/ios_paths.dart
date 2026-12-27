import 'package:path/path.dart' as p;

/// Resolve stored file references against the current iOS data container.
/// Pure Dart so downloaded songs and playback snapshots can use it directly.
abstract final class IosPaths {
  static String? _documents;
  static final _moved = <String, String>{};
  static final _folders = <String>{};

  static String? get music =>
      _documents == null ? null : p.posix.join(_documents!, 'Music');

  static void configure(
    String documents,
    Iterable<String> previousHomes,
    Map<String, String> folders,
  ) {
    _documents = documents;
    final home = p.posix.dirname(documents);
    _folders
      ..clear()
      ..add(documents)
      ..add(p.posix.join(documents, 'Music'))
      ..addAll(folders.values);
    _moved
      ..clear()
      ..addAll({
        for (final old in previousHomes)
          if (old != home) old: home,
        for (final entry in folders.entries)
          if (entry.key != entry.value) entry.key: entry.value,
      });
  }

  static String? restore(String? path) {
    if (path == null || _moved.isEmpty) return path;
    for (final entry in _moved.entries) {
      if (path == entry.key || path.startsWith('${entry.key}/')) {
        return entry.value + path.substring(entry.key.length);
      }
    }
    return path;
  }

  static void remember(String path) => _folders.add(path);

  static bool canRestoreFolder(String path) =>
      _folders.any((root) => root == path || p.posix.isWithin(root, path));

  static String label(String path) {
    final root = _documents;
    if (root == null) return path;
    if (path == root) return '栖弦';
    if (path.startsWith('$root/')) return '栖弦${path.substring(root.length)}';
    return p.posix.basename(path);
  }
}
