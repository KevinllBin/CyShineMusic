export 'src/transport.dart' show IkunTransport;

/// Only these operations may cross the playback isolate boundary.
enum IkunOperation { track, template, search, artist, album, lyrics }

typedef IkunPost = Future<Map<String, dynamic>> Function({
  required IkunOperation operation,
  required Map<String, dynamic> arguments,
});

class IkunDirectException implements Exception {
  const IkunDirectException(this.message);

  final String message;

  @override
  String toString() => message;
}
