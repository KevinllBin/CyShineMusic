import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'cenc_mp4_decoder.dart';
import 'mp4_box.dart';

/// Loopback HTTP server for ISO BMFF `cenc-aes-ctr` media (e.g. Qishui Music).
///
/// Rewrites `enca` -> `mp4a` (or unwraps `fLaC` + `dfLa` into native FLAC) and
/// decrypts requested byte ranges on the fly without touching disk.
class CencStreamServer {
  CencStreamServer({HttpClient? client})
    : _client =
          client ??
          (HttpClient()
            ..autoUncompress = false
            ..connectionTimeout = const Duration(seconds: 12)
            ..maxConnectionsPerHost = 8);

  final HttpClient _client;
  final _random = Random.secure();
  final _sessions = <String, _CencSession>{};
  HttpServer? _server;
  Future<void>? _startFuture;

  Future<({String url, String extension})> register({
    required String upstreamUrl,
    required String cekHex,
    Map<String, String> headers = const {},
  }) async {
    final key = parseHexKey16(cekHex);
    final probed = await _fetchHeader(upstreamUrl, headers);
    final plan = parseCencMp4Header(probed.headBytes, probed.totalSize, key);
    final server = await _ensureServer();
    final token = _newToken();
    _sessions[token] = _CencSession(
      upstreamUrl: upstreamUrl,
      headers: Map.unmodifiable(headers),
      key: key,
      plan: plan,
    );
    final url = Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.host,
      port: server.port,
      path: '/$token.${plan.extension}',
    ).toString();
    return (url: url, extension: plan.extension);
  }

  Future<void> release(String token) async {
    _sessions.remove(token);
    if (_sessions.isEmpty) {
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

  Future<({Uint8List headBytes, int totalSize})> _fetchHeader(
    String upstreamUrl,
    Map<String, String> headers,
  ) async {
    const initialEnd = 131071; // 128 KiB covers typical moov headers.
    final first = await _fetchRange(upstreamUrl, headers, 0, initialEnd);
    final totalSize = first.totalSize;
    if (totalSize == null || totalSize <= 0) {
      throw const CencException('上游音频未返回文件长度');
    }
    var buf = first.bytes;
    var pos = 0;
    while (pos + 8 <= buf.length) {
      final box = readMp4BoxHeader(buf, pos);
      if (box.type == 'mdat') {
        return (headBytes: buf, totalSize: totalSize);
      }
      if (box.end > buf.length) {
        final targetEnd = min(totalSize - 1, box.end + 15);
        final rest = await _fetchRange(
          upstreamUrl,
          headers,
          buf.length,
          targetEnd,
        );
        buf = concatBytes([buf, rest.bytes]);
        continue;
      }
      pos = box.end;
    }
    if (buf.length < totalSize) {
      final targetEnd = min(totalSize - 1, buf.length + 15);
      final rest = await _fetchRange(
        upstreamUrl,
        headers,
        buf.length,
        targetEnd,
      );
      buf = concatBytes([buf, rest.bytes]);
    }
    return (headBytes: buf, totalSize: totalSize);
  }

  Future<({Uint8List bytes, int? totalSize})> _fetchRange(
    String upstreamUrl,
    Map<String, String> headers,
    int start,
    int end,
  ) async {
    final response = await _openUpstream(upstreamUrl, headers, start, end);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain();
      throw HttpException(
        '上游音频响应 ${response.statusCode}',
        uri: Uri.parse(upstreamUrl),
      );
    }
    final totalSize = _parseTotalSize(response);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return (bytes: builder.takeBytes(), totalSize: totalSize);
  }

  Future<HttpClientResponse> _openUpstream(
    String rawUrl,
    Map<String, String> headers,
    int start,
    int end,
  ) async {
    final uri = Uri.parse(rawUrl);
    final request = await _client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
    headers.forEach(request.headers.set);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
    return request.close();
  }

  int? _parseTotalSize(HttpClientResponse response) {
    final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = RegExp(r'bytes \d+-\d+/(\d+)').firstMatch(contentRange ?? '');
    if (match != null) return int.tryParse(match.group(1)!);
    return response.contentLength >= 0 ? response.contentLength : null;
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
      final totalSize = session.plan.totalSize;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final range = _parseHttpRange(rangeHeader, totalSize);
      if (rangeHeader != null &&
          rangeHeader.trim().isNotEmpty &&
          range == null) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalSize',
        );
        await request.response.close();
        return;
      }

      final reqStart = range?.start ?? 0;
      final reqEnd = range?.end ?? (totalSize - 1);
      final contentLength = reqEnd - reqStart + 1;
      request.response.statusCode = range == null
          ? HttpStatus.ok
          : HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.contentType = ContentType.parse(
        session.plan.contentType,
      );
      request.response.contentLength = contentLength;
      if (range != null) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $reqStart-$reqEnd/$totalSize',
        );
      }

      if (request.method.toUpperCase() == 'HEAD') {
        await request.response.close();
        return;
      }

      final headerBytes = session.plan.headerBytes;
      if (reqStart < headerBytes.length) {
        final headerEnd = min(reqEnd + 1, headerBytes.length);
        request.response.add(Uint8List.sublistView(headerBytes, reqStart, headerEnd));
      }

      final payloadStart = max(reqStart, headerBytes.length);
      if (payloadStart <= reqEnd) {
        final decryptor = CencDecryptor(key: session.key, plan: session.plan);
        if (session.plan.areSamplesContiguousInPayload) {
          final offsetDelta = session.plan.payloadOffsetDelta;
          await _streamContiguousRange(
            response: request.response,
            session: session,
            decryptor: decryptor,
            virtualStart: payloadStart,
            virtualEnd: reqEnd,
            upstreamStart: payloadStart - offsetDelta,
            upstreamEnd: reqEnd - offsetDelta,
          );
        } else {
          await _streamDiscontiguousSamples(
            response: request.response,
            session: session,
            decryptor: decryptor,
            virtualStart: payloadStart,
            virtualEnd: reqEnd,
          );
        }
      }
      await request.response.close();
    } catch (error) {
      try {
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.contentType = ContentType.text;
        request.response.write('CENC stream failed: $error');
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _streamContiguousRange({
    required HttpResponse response,
    required _CencSession session,
    required CencDecryptor decryptor,
    required int virtualStart,
    required int virtualEnd,
    required int upstreamStart,
    required int upstreamEnd,
  }) async {
    final upstream = await _openUpstream(
      session.upstreamUrl,
      session.headers,
      upstreamStart,
      upstreamEnd,
    );
    if (upstream.statusCode < 200 || upstream.statusCode >= 300) {
      await upstream.drain();
      throw HttpException(
        '上游音频响应 ${upstream.statusCode}',
        uri: Uri.parse(session.upstreamUrl),
      );
    }
    var skip = upstream.statusCode == HttpStatus.ok ? upstreamStart : 0;
    var remaining = virtualEnd - virtualStart + 1;
    var virtualCursor = virtualStart;
    await for (final chunk in upstream) {
      if (chunk.isEmpty || remaining <= 0) continue;
      var start = 0;
      if (skip > 0) {
        if (skip >= chunk.length) {
          skip -= chunk.length;
          continue;
        }
        start = skip;
        skip = 0;
      }
      final available = chunk.length - start;
      final take = available < remaining ? available : remaining;
      final bytes = Uint8List.fromList(
        start == 0 && take == chunk.length
            ? chunk
            : chunk.sublist(start, start + take),
      );
      decryptor.decryptVirtualRange(bytes, virtualCursor);
      response.add(bytes);
      virtualCursor += take;
      remaining -= take;
    }
    if (remaining > 0) {
      throw const CencException('上游响应提前结束');
    }
  }

  Future<void> _streamDiscontiguousSamples({
    required HttpResponse response,
    required _CencSession session,
    required CencDecryptor decryptor,
    required int virtualStart,
    required int virtualEnd,
  }) async {
    final plan = session.plan;
    var runVirtualStart = -1;
    var runUpstreamStart = -1;
    var runLength = 0;

    Future<void> flush() async {
      if (runLength <= 0) return;
      await _streamContiguousRange(
        response: response,
        session: session,
        decryptor: decryptor,
        virtualStart: runVirtualStart,
        virtualEnd: runVirtualStart + runLength - 1,
        upstreamStart: runUpstreamStart,
        upstreamEnd: runUpstreamStart + runLength - 1,
      );
      runLength = 0;
    }

    for (var i = 0; i < plan.virtualSampleStarts.length; i++) {
      final sStart = plan.virtualSampleStarts[i];
      final sSize = plan.sampleSizes[i];
      final sEnd = sStart + sSize - 1;
      if (sEnd < virtualStart) continue;
      if (sStart > virtualEnd) break;
      final overlapStart = max(sStart, virtualStart);
      final overlapEnd = min(sEnd, virtualEnd);
      final len = overlapEnd - overlapStart + 1;
      final uStart = plan.sampleUpstreamOffsets[i] + (overlapStart - sStart);
      if (runLength > 0 &&
          overlapStart == runVirtualStart + runLength &&
          uStart == runUpstreamStart + runLength) {
        runLength += len;
      } else {
        await flush();
        runVirtualStart = overlapStart;
        runUpstreamStart = uStart;
        runLength = len;
      }
    }
    await flush();
  }

  ({int start, int end})? _parseHttpRange(String? raw, int totalSize) {
    if (raw == null || raw.trim().isEmpty) return null;
    final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(raw.trim());
    if (match == null) return null;
    final startText = match.group(1)!;
    final endText = match.group(2)!;
    if (startText.isEmpty && endText.isEmpty) return null;
    if (startText.isEmpty) {
      final suffix = int.tryParse(endText);
      if (suffix == null || suffix <= 0) return null;
      return (start: max(0, totalSize - suffix), end: totalSize - 1);
    }
    final start = int.tryParse(startText);
    if (start == null || start < 0 || start >= totalSize) return null;
    if (endText.isEmpty) {
      return (start: start, end: totalSize - 1);
    }
    final end = int.tryParse(endText);
    if (end == null || end < start) return null;
    return (start: start, end: min(end, totalSize - 1));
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
}

class _CencSession {
  const _CencSession({
    required this.upstreamUrl,
    required this.headers,
    required this.key,
    required this.plan,
  });

  final String upstreamUrl;
  final Map<String, String> headers;
  final Uint8List key;
  final CencTrackPlan plan;
}
