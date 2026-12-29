import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/enums.dart';
import '../models/music_url.dart';
import 'audio_file_cache.dart';
import 'media_url_cache.dart';

final playbackCacheProvider = Provider<PlaybackCache>((ref) {
  return PlaybackCache(
    AudioFileCache(() async {
      final root = await getApplicationCacheDirectory();
      return Directory(p.join(root.path, 'playback-v1'));
    }),
  );
});

/// Playback takes a lease on either a complete file or a live stream.
/// Downloads use their own writer and never receive these playback URLs.
class PlaybackCache {
  PlaybackCache(this.files);
  final AudioFileCache files;
  final links = MediaUrlCache();

  Future<MusicUrl> open(
    String key,
    Quality quality,
    Future<MusicUrl> Function() resolve, {
    bool cacheLink = false,
    bool firstSegmentReady = false,
    void Function()? forgetLink,
    String Function(Quality)? keyForQuality,
  }) async {
    final hit = await files.find(key);
    final link = hit ?? (cacheLink ? links.read<MusicUrl>(key) : null);
    final source = link ?? await resolve();
    final uri = Uri.parse(source.url);
    final type = source.type ?? quality;
    // A service may return AAC for an ALAC request. Preserve the actual tier
    // without making that downgrade permanent on future high-quality plays.
    final fileKey = type == quality ? key : keyForQuality?.call(type) ?? key;
    final http = uri.isScheme('http') || uri.isScheme('https');
    final extension = _extension(uri, source.fileName, type);
    _PlaybackRelay? relay;
    if (http && extension != 'm3u8') {
      if (cacheLink &&
          link == null &&
          source.release == null &&
          source.playbackFailure == null &&
          !_local(uri)) {
        links.put(fileKey, source);
      }
      final writer = await files.begin(fileKey, type, extension);
      if (writer != null) {
        try {
          relay = await _PlaybackRelay.start(uri, extension, writer);
        } on IOException {
          await writer.close();
        }
      }
    }

    var closed = false;
    return MusicUrl(
      url: relay?.url ?? source.url,
      type: type,
      fileName: source.fileName,
      playbackFailure: source.playbackFailure,
      // The AM worker already has the first fragment; another speculative
      // loopback GET would start draining the rest of that track as well.
      warmUp: firstSegmentReady ? null : relay?.warmUp,
      invalidate: () async {
        links.remove(key);
        if (fileKey != key) links.remove(fileKey);
        forgetLink?.call();
        await relay?.writer.close();
        await files.remove(fileKey);
      },
      release: () async {
        if (closed) return;
        closed = true;
        try {
          await relay?.close();
        } finally {
          await source.release?.call();
        }
      },
    );
  }

  static String _extension(Uri uri, String? name, Quality quality) {
    for (final value in [uri.path, ?name]) {
      final ext = p.url.extension(value).toLowerCase();
      if (RegExp(r'^\.[a-z0-9]{1,8}$').hasMatch(ext)) return ext.substring(1);
    }
    return quality.extension;
  }
}

bool _local(Uri uri) =>
    uri.host == '127.0.0.1' || uri.host == 'localhost' || uri.host == '::1';

/// The player drives demand. Tee the same response into the cache, including
/// seeks, instead of starting a second download. No media URLs go to disk.
class _PlaybackRelay {
  _PlaybackRelay(this._server, this._upstream, this.writer, this._uri);

  final HttpServer _server;
  final Uri _upstream;
  final AudioCacheWriter writer;
  final Uri _uri;
  String get url => _uri.toString();
  final _client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 12);
  Future<HttpClientResponse?>? _warm;
  bool _closed = false;

  static Future<_PlaybackRelay> start(
    Uri upstream,
    String extension,
    AudioCacheWriter writer,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final rng = Random.secure();
    final token = List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: server.port,
      path: '/$token.$extension',
      query: _local(upstream) && upstream.queryParameters['codec'] == 'alac'
          ? 'codec=alac'
          : null,
    );
    final relay = _PlaybackRelay(server, upstream, writer, uri);
    server.listen(relay._serve);
    return relay;
  }

  Future<HttpClientResponse> _open(String method, String? range) async {
    final request = await _client.openUrl(method, _upstream);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    return request.close().timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        request.abort();
        throw TimeoutException('Audio source did not respond');
      },
    );
  }

  // Leave the response paused until its first consumer. TCP backpressure
  // bounds the read-ahead even if the user pauses before the transition.
  Future<void> warmUp() async {
    if (_closed || _warm != null) return;
    _warm = _open('GET', null).then<HttpClientResponse?>((response) async {
      if (response.statusCode == HttpStatus.ok) return response;
      await response.listen(null).cancel();
      return null;
    }, onError: (Object _) => null);
    await _warm;
  }

  Future<void> _serve(HttpRequest request) async {
    final out = request.response;
    try {
      if (_closed ||
          request.uri.path != _uri.path ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        out.statusCode = HttpStatus.notFound;
        await out.close();
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      HttpClientResponse? upstream;
      if (request.method == 'GET' && _warm != null) {
        final pending = _warm;
        _warm = null;
        if (range == null || range == 'bytes=0-') {
          upstream = await pending;
        } else {
          // A seek or a decoder probe opened a different range first.
          pending!.then((r) => r?.listen(null).cancel()).ignore();
        }
      }
      upstream ??= await _open(request.method, range);
      out.statusCode = upstream.statusCode;
      for (final name in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentEncodingHeader,
      ]) {
        final value = upstream.headers.value(name);
        if (value != null) out.headers.set(name, value);
      }
      final span = _audioSpan(upstream);
      if (range == 'bytes=0-' &&
          upstream.statusCode == HttpStatus.ok &&
          span != null &&
          upstream.headers.value('accept-ranges') == 'bytes') {
        // Reuse a full warm response for a zero-based Range request.
        out.statusCode = HttpStatus.partialContent;
        out.headers.set('content-range', 'bytes 0-${span.end}/${span.total}');
      }
      var offset = span?.start ?? 0;
      await for (final bytes in upstream) {
        if (_closed) break;
        if (span != null && request.method == 'GET') {
          if (offset + bytes.length > span.end + 1) {
            throw const HttpException('Invalid audio range');
          }
          await writer.write(offset, bytes, span.total);
          offset += bytes.length;
          // An HTTP client can close immediately after receiving the declared
          // byte count. Commit before exposing the last bytes to that client.
          if (offset == span.end + 1) await writer.finishRange();
        }
        out.add(bytes);
        await out.flush();
      }
      await out.close();
    } catch (_) {
      try {
        if (!_closed) {
          out.statusCode = HttpStatus.badGateway;
          out.contentLength = 0;
          await out.close();
        }
      } catch (_) {
        out.deadline = Duration.zero;
      }
    }
  }

  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  static ({int start, int end, int total})? _audioSpan(HttpClientResponse res) {
    final mime = res.headers.contentType?.mimeType;
    if (mime?.startsWith('text/') == true ||
        mime == 'application/json' ||
        res.headers.value(HttpHeaders.contentEncodingHeader) != null) {
      return null;
    }
    final length = res.contentLength;
    if (res.statusCode == HttpStatus.ok && length > 0) {
      return (start: 0, end: length - 1, total: length);
    }
    if (res.statusCode != HttpStatus.partialContent) return null;
    final match = _contentRange.firstMatch(
      res.headers.value(HttpHeaders.contentRangeHeader) ?? '',
    );
    if (match == null) return null;
    final start = int.parse(match[1]!);
    final end = int.parse(match[2]!);
    final total = int.parse(match[3]!);
    if (end < start ||
        end >= total ||
        (length >= 0 && end - start + 1 != length)) {
      return null;
    }
    return (start: start, end: end, total: total);
  }

  Future<void> close() async {
    _closed = true;
    _warm?.then((r) => r?.listen(null).cancel()).ignore();
    _warm = null;
    _client.close(force: true);
    await _server.close(force: true);
    await writer.close();
  }
}
