import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'qmc2_decoder.dart';

/// Loopback HTTP server for QMC2 media. The player continues to consume a
/// normal URL and can issue HEAD/Range requests while encrypted bytes are
/// decrypted at the requested offset.
class Qmc2StreamServer {
  Qmc2StreamServer({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;
  final _random = Random.secure();
  final _sessions = <String, _Qmc2Session>{};
  HttpServer? _server;
  Future<void>? _startFuture;

  Future<String> register({
    required String upstreamUrl,
    required String ekey,
    required String extension,
  }) async {
    final rawKey = decryptQmcEkey(ekey);
    if (rawKey == null) throw const Qmc2Exception('无法解密音频 ekey');
    final server = await _ensureServer();
    final token = _newToken();
    final normalizedExtension = _normalizeExtension(extension);
    _sessions[token] = _Qmc2Session(
      upstreamUrl: upstreamUrl,
      decoder: Qmc2Decoder(rawKey),
      extension: normalizedExtension,
    );
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.host,
      port: server.port,
      path: '/$token.$normalizedExtension',
    ).toString();
  }

  Future<void> release(String token) async {
    _sessions.remove(token);
    if (_sessions.isEmpty) {
      // Keep the listener alive for a short period so a rapid quality switch
      // does not repeatedly bind new ports. It is closed by dispose or when a
      // later call observes an empty idle server.
      unawaited(_closeWhenIdle());
    }
  }

  Future<void> dispose() async {
    _sessions.clear();
    final server = _server;
    _server = null;
    _startFuture = null;
    await server?.close(force: true);
    _client.close(force: true);
  }

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    final pending = _startFuture;
    if (pending != null) {
      await pending;
      return _server!;
    }
    final start = _start();
    _startFuture = start;
    try {
      return await start;
    } finally {
      _startFuture = null;
    }
  }

  Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handleRequest, onError: (_, _) {});
    _server = server;
    return server;
  }

  Future<void> _closeWhenIdle() async {
    await Future<void>.delayed(const Duration(seconds: 30));
    if (_sessions.isNotEmpty) return;
    final server = _server;
    _server = null;
    _startFuture = null;
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final token = _tokenFromPath(request.uri.path);
    final session = token == null ? null : _sessions[token];
    if (session == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    try {
      final range = await _parseRange(request.headers.value('range'), session);
      final upstream = await _openUpstream(session.upstreamUrl, range);
      final totalLength = _totalLength(upstream.response, range, session);
      if (request.method.toUpperCase() == 'HEAD') {
        _writeHeaders(
          request.response,
          upstream.response.statusCode,
          range,
          totalLength,
          session.extension,
        );
        await upstream.response.drain();
        await request.response.close();
        return;
      }

      final effectiveRange = range;
      var status = upstream.response.statusCode;
      var skip = 0;
      if (effectiveRange != null && status == HttpStatus.ok) {
        // Some CDNs ignore Range. Avoid returning bytes from the wrong offset
        // while retaining a bounded fallback for servers without 206 support.
        skip = effectiveRange.start;
        status = HttpStatus.partialContent;
      }
      _writeHeaders(
        request.response,
        status,
        effectiveRange,
        totalLength,
        session.extension,
      );
      var offset = effectiveRange?.start ?? 0;
      var remainingSkip = skip;
      await for (final chunk in upstream.response) {
        if (chunk.isEmpty) continue;
        var source = chunk;
        if (remainingSkip > 0) {
          if (remainingSkip >= source.length) {
            remainingSkip -= source.length;
            continue;
          }
          source = source.sublist(remainingSkip);
          remainingSkip = 0;
        }
        final bytes = Uint8List.fromList(source);
        session.decoder.decrypt(bytes, offset);
        offset += bytes.length;
        request.response.add(bytes);
      }
      if (remainingSkip > 0) {
        throw const Qmc2Exception('上游响应短于请求的 Range');
      }
      await request.response.close();
    } catch (error) {
      try {
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.contentType = ContentType.text;
        request.response.write('QMC2 stream failed: $error');
        await request.response.close();
      } catch (_) {
        // The response may already have been committed while the upstream
        // stream failed. There is no safe second status line to send.
      }
    }
  }

  Future<_UpstreamResponse> _openUpstream(
    String rawUrl,
    _ByteRange? range,
  ) async {
    final uri = Uri.parse(rawUrl);
    final request = await _client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'CyShineMusic/1.1');
    if (range != null) {
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=${range.start}-${range.end ?? ''}',
      );
    }
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 400) {
      await response.drain();
      throw HttpException('上游音频响应 ${response.statusCode}', uri: uri);
    }
    return _UpstreamResponse(response);
  }

  Future<_ByteRange?> _parseRange(String? raw, _Qmc2Session session) async {
    if (raw == null || raw.trim().isEmpty) return null;
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(raw.trim());
    if (match == null) return null;
    final startText = match.group(1)!;
    final endText = match.group(2)!;
    final length = await _contentLength(session);
    if (startText.isEmpty) {
      if (length == null) return null;
      final suffix = int.tryParse(endText);
      if (suffix == null || suffix <= 0) return null;
      return _ByteRange(
        start: max(0, length - suffix),
        end: length - 1,
        totalLength: length,
      );
    }
    final start = int.tryParse(startText);
    if (start == null || start < 0) return null;
    final requestedEnd = endText.isEmpty ? null : int.tryParse(endText);
    if (requestedEnd != null && requestedEnd < start) return null;
    final end = length == null
        ? requestedEnd
        : min(requestedEnd ?? length - 1, length - 1);
    return _ByteRange(start: start, end: end, totalLength: length);
  }

  Future<int?> _contentLength(_Qmc2Session session) async {
    final cached = session.contentLength;
    if (cached != null) return cached;
    try {
      final request = await _client.headUrl(Uri.parse(session.upstreamUrl));
      request.headers.set(HttpHeaders.userAgentHeader, 'CyShineMusic/1.1');
      final response = await request.close();
      final length = response.contentLength >= 0
          ? response.contentLength
          : null;
      await response.drain();
      session.contentLength = length;
      return length;
    } catch (_) {
      return null;
    }
  }

  int? _totalLength(
    HttpClientResponse response,
    _ByteRange? range,
    _Qmc2Session session,
  ) {
    if (range?.totalLength case final value?) return value;
    final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = RegExp(r'bytes \d+-\d+/(\d+)').firstMatch(contentRange ?? '');
    final parsed = int.tryParse(match?.group(1) ?? '');
    if (parsed != null) session.contentLength = parsed;
    return parsed ??
        (response.contentLength >= 0
            ? response.contentLength
            : session.contentLength);
  }

  void _writeHeaders(
    HttpResponse response,
    int status,
    _ByteRange? range,
    int? totalLength,
    String extension,
  ) {
    response.statusCode = range == null ? status : HttpStatus.partialContent;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.contentType = _contentType(extension);
    if (range != null) {
      final end = range.end ?? (totalLength == null ? null : totalLength - 1);
      if (end != null && totalLength != null) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${range.start}-$end/$totalLength',
        );
        response.contentLength = max(0, end - range.start + 1);
      }
    } else if (totalLength != null) {
      response.contentLength = totalLength;
    }
  }

  String? _tokenFromPath(String path) {
    final segment = path
        .split('/')
        .where((item) => item.isNotEmpty)
        .firstOrNull;
    if (segment == null) return null;
    final dot = segment.indexOf('.');
    return dot < 0 ? segment : segment.substring(0, dot);
  }

  String _newToken() {
    String token;
    do {
      token = List.generate(
        24,
        (_) => _random.nextInt(16).toRadixString(16),
      ).join();
    } while (_sessions.containsKey(token));
    return token;
  }

  static String _normalizeExtension(String value) {
    final normalized = value.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    return normalized == 'ogg' || normalized == 'mgg' ? 'ogg' : 'flac';
  }

  static ContentType _contentType(String extension) => extension == 'ogg'
      ? ContentType('audio', 'ogg')
      : ContentType('audio', 'flac');
}

class _Qmc2Session {
  _Qmc2Session({
    required this.upstreamUrl,
    required this.decoder,
    required this.extension,
  });

  final String upstreamUrl;
  final Qmc2Decoder decoder;
  final String extension;
  int? contentLength;
}

class _UpstreamResponse {
  const _UpstreamResponse(this.response);

  final HttpClientResponse response;
}

class _ByteRange {
  const _ByteRange({required this.start, this.end, this.totalLength});

  final int start;
  final int? end;
  final int? totalLength;
}
