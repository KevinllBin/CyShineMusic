import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../services/m4a_frame_guard.dart';
import 'apple_cbcs_decoder.dart';
import 'mp4_box.dart';

/// Pure-Dart loopback HTTP Range server for Apple Music HLS `cbcs` streams.
///
/// Parallelizes template fetching and segment indexing, caches decrypted
/// fragments in a bounded LRU pool, and prefetches upcoming fragments for fast
/// streaming playback and downloads on both Android and Windows.
class AppleCbcsStreamServer {
  AppleCbcsStreamServer({
    HttpClient? client,
    this.validateOutput = false,
    this.onDiagnostic,
    this.indexConcurrency = 12,
    this.headWindowBytes = 8 * 1024,
    this.cacheLimitBytes = 24 * 1024 * 1024,
    this.networkRetryDelay = const Duration(milliseconds: 350),
  }) : _client =
           client ??
           (HttpClient()
             ..autoUncompress = false
             ..connectionTimeout = const Duration(seconds: 12)
             ..maxConnectionsPerHost = 16);

  final HttpClient _client;
  final bool validateOutput;
  final void Function(String message)? onDiagnostic;
  final int indexConcurrency;
  final int headWindowBytes;
  final int cacheLimitBytes;
  final Duration networkRetryDelay;
  final _random = Random.secure();
  final _sessions = <String, _AppleCbcsSession>{};
  HttpServer? _server;
  Future<void>? _startFuture;

  Future<String> register({
    required String playlistUrl,
    String? codec,
    required Future<AppleTemplateDecryptor> Function(String keyUri)
    fetchTemplate,
    bool Function()? isCancelled,
  }) async {
    void checkCancelled() {
      if (isCancelled?.call() ?? false) {
        throw const AppleCbcsException('Apple Music 请求已取消');
      }
    }

    final playlistText = await _fetchText(playlistUrl);
    checkCancelled();
    final variantUrl = selectAppleVariantUrl(playlistUrl, playlistText, codec);
    final mediaText = variantUrl == null
        ? playlistText
        : await _fetchText(variantUrl);
    checkCancelled();
    final playlist = parseApplePlaylist(variantUrl ?? playlistUrl, mediaText);
    if (playlist.segments.length > 2000) {
      throw const AppleCbcsException('Apple Music 分片数量过多');
    }
    final initLength = playlist.initEnd - playlist.initStart + 1;
    if (initLength <= 0 || initLength >= 16 * 1024 * 1024) {
      throw const AppleCbcsException('Apple Music 初始化段无效');
    }

    final uniqueKeyUris = <String>{
      for (final seg in playlist.segments) seg.keyUri,
    };
    for (final keyUri in uniqueKeyUris) {
      if (!keyUri.startsWith('skd://')) {
        throw const AppleCbcsException('Apple Music 分片缺少密钥标识');
      }
    }

    final templatesFuture = _fetchTemplates(uniqueKeyUris, fetchTemplate);
    final indexedFuture = _fetchInitAndIndex(playlist, checkCancelled);
    Map<String, AppleTemplateDecryptor>? templates;
    try {
      final results = await Future.wait<Object>([
        templatesFuture,
        indexedFuture,
      ]);
      templates = results[0] as Map<String, AppleTemplateDecryptor>;
      checkCancelled();
      final initAndHeader =
          results[1]
              as ({
                AppleInitSegment init,
                AppleTrackHeader header,
                List<AppleSegmentIndex> indexes,
              });
      final session = _AppleCbcsSession(
        fileUrl: playlist.fileUrl,
        init: initAndHeader.init,
        header: initAndHeader.header,
        audioIndex: validateOutput ? initAndHeader.indexes : null,
        templates: templates,
        fetchRange: _fetchRangeBytes,
        cacheLimitBytes: cacheLimitBytes,
      );
      if (validateOutput) {
        final count = initAndHeader.indexes.length;
        final metadata = initAndHeader.init.metadata;
        final codec = switch (metadata.codec) {
          'alac' => 'alac',
          'mp4a' => 'mp4a',
          _ => 'other',
        };
        final firstTicks = initAndHeader.indexes.first.sampleDurations
            .fold<int>(0, (sum, ticks) => sum + ticks);
        onDiagnostic?.call(
          'am_container codec=$codec sampleRate=${metadata.sampleRate} '
          'bitDepth=${metadata.bitDepth ?? 'unknown'} '
          'channels=${metadata.channels ?? 'unknown'} '
          'descriptions=${metadata.descriptions} fragments=$count '
          'firstMs=${firstTicks * 1000 ~/ metadata.timescale} '
          'timescale=${metadata.timescale} frameLength=${metadata.frameLength}',
        );
        // Catch an invalid continuation directly after a valid intro, as
        // well as damage later in the track. Both reads use the normal cache.
        final probes = <int>{
          if (metadata.isAlac && count > 1) 1,
          count * 3 ~/ 4,
        };
        try {
          await Future.wait(
            probes.map((index) => session.readAudio(index, prefetch: false)),
          );
        } on InvalidAudioFrames catch (error) {
          onDiagnostic?.call('invalid_m4a stage=preflight $error');
          rethrow;
        }
        checkCancelled();
      }
      final server = await _ensureServer();
      final token = _newToken();
      _sessions[token] = session;
      templates = null; // Ownership transferred to session.
      return Uri(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.host,
        port: server.port,
        path: '/$token.m4a',
        // The quality label is not a codec. Use the actual MP4 audio entry.
        query: Platform.isAndroid && session.init.metadata.isAlac
            ? 'codec=alac'
            : null,
      ).toString();
    } catch (_) {
      final toDispose = templates?.values.toSet();
      if (toDispose != null) {
        for (final template in toDispose) {
          template.dispose();
        }
      }
      rethrow;
    }
  }

  Future<InvalidAudioFrames>? playbackFailure(String token) =>
      _sessions[token]?.failure.future;

  String? audioCodec(String token) => _sessions[token]?.init.metadata.codec;

  Future<void> release(String token) async {
    final session = _sessions.remove(token);
    session?.close();
    if (_sessions.isEmpty) {
      unawaited(_closeWhenIdle());
    }
  }

  Future<void> dispose() async {
    for (final session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    final server = _server;
    _server = null;
    _startFuture = null;
    await server?.close(force: true);
    _client.close(force: true);
  }

  Future<Map<String, AppleTemplateDecryptor>> _fetchTemplates(
    Set<String> keyUris,
    Future<AppleTemplateDecryptor> Function(String keyUri) fetchTemplate,
  ) async {
    final entries = await Future.wait(
      keyUris.map((uri) async => MapEntry(uri, await fetchTemplate(uri))),
    );
    return Map<String, AppleTemplateDecryptor>.fromEntries(entries);
  }

  Future<
    ({
      AppleInitSegment init,
      AppleTrackHeader header,
      List<AppleSegmentIndex> indexes,
    })
  >
  _fetchInitAndIndex(
    ApplePlaylist playlist,
    void Function() checkCancelled,
  ) async {
    final initBytes = await _fetchRangeBytes(
      playlist.fileUrl,
      playlist.initStart,
      playlist.initEnd,
    );
    checkCancelled();
    final init = parseAppleInitSegment(initBytes);
    final indexes = await _indexSegments(
      playlist.fileUrl,
      playlist.segments,
      init.trex,
      init.ivSize,
      checkCancelled,
    );
    final header = buildAppleTrackHeader(init, playlist.segments, indexes);
    return (init: init, header: header, indexes: indexes);
  }

  Future<List<AppleSegmentIndex>> _indexSegments(
    String fileUrl,
    List<AppleSegment> segments,
    Map<int, TrexInfo> trex,
    int ivSize,
    void Function() checkCancelled,
  ) async {
    final results = List<AppleSegmentIndex?>.filled(segments.length, null);
    final workerCount = min(indexConcurrency, segments.length);
    var nextIndex = 0;
    Object? firstError;
    StackTrace? firstStack;

    Future<void> worker() async {
      while (firstError == null) {
        final i = nextIndex++;
        if (i >= segments.length) return;
        try {
          checkCancelled();
          results[i] = await _readSegmentIndex(
            fileUrl,
            segments[i],
            trex,
            ivSize,
          );
        } catch (error, stackTrace) {
          if (firstError == null) {
            firstError = error;
            firstStack = stackTrace;
          }
          return;
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack!);
    }
    return [for (final item in results) item!];
  }

  Future<AppleSegmentIndex> _readSegmentIndex(
    String fileUrl,
    AppleSegment segment,
    Map<int, TrexInfo> trex,
    int ivSize,
  ) async {
    final length = segment.end - segment.start + 1;
    var window = headWindowBytes;
    for (var attempt = 0; attempt <= 3; attempt++) {
      final end = min(segment.end, segment.start + window - 1);
      final data = await _fetchRangeBytes(fileUrl, segment.start, end);
      final info = _locateFragment(data, trex, ivSize, segment.start);
      if (info != null) {
        if (info.samples.isEmpty) {
          throw const AppleCbcsException('HLS 分片没有样本');
        }
        return AppleSegmentIndex(
          remoteStart: segment.start + info.moofStart,
          sampleSizes: [for (final s in info.samples) s.size],
          sampleDurations: [for (final s in info.samples) s.duration],
        );
      }
      if (data.length >= length || attempt >= 3) break;
      window = min(length, window * 4);
    }
    throw const AppleCbcsException('HLS 分片头解析失败');
  }

  AppleFragmentInfo? _locateFragment(
    Uint8List data,
    Map<int, TrexInfo> trex,
    int ivSize,
    int base,
  ) {
    var position = 0;
    while (position + 8 <= data.length) {
      final Mp4Box current;
      try {
        current = readMp4Box(data, position);
      } on FormatException {
        return null;
      }
      if (current.type == 'moof') {
        var at = current.end;
        while (true) {
          final Mp4Box next;
          try {
            next = readMp4BoxHeader(data, at);
          } on FormatException {
            return null;
          }
          if (next.type == 'mdat') {
            return parseAppleFragment(data, current, trex, ivSize, base);
          }
          if (next.type != 'emsg' && next.type != 'prft') {
            throw AppleCbcsException('HLS 分片里 moof 后面是 ${next.type}');
          }
          if (next.end > data.length) return null;
          at = next.end;
        }
      }
      position = current.end;
    }
    return null;
  }

  Future<String> _fetchText(String url) =>
      _fetchWithRetry(() => _fetchTextOnce(url));

  Future<String> _fetchTextOnce(String url) async {
    final uri = Uri.parse(url);
    final request = await _client.getUrl(uri);
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain();
      throw HttpException('Apple HLS 响应 ${response.statusCode}', uri: uri);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes());
  }

  Future<Uint8List> _fetchRangeBytes(String url, int start, int end) =>
      _fetchWithRetry(() => _fetchRangeBytesOnce(url, start, end));

  Future<Uint8List> _fetchRangeBytesOnce(String url, int start, int end) async {
    try {
      return await _fetchValidatedRange(url, start, end);
    } on FormatException catch (error) {
      throw SocketException(error.message);
    }
  }

  Future<Uint8List> _fetchValidatedRange(String url, int start, int end) async {
    final uri = Uri.parse(url);
    final request = await _client.getUrl(uri);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain();
      throw HttpException('Apple 分片响应 ${response.statusCode}', uri: uri);
    }
    final expected = end - start + 1;
    final fullBody = response.statusCode == HttpStatus.ok;
    if (validateOutput && !fullBody) {
      final range = response.headers.value(HttpHeaders.contentRangeHeader);
      final match = _contentRange.firstMatch(range?.trim() ?? '');
      if (response.statusCode != HttpStatus.partialContent ||
          match == null ||
          int.tryParse(match[1]!) != start ||
          int.tryParse(match[2]!) != end ||
          (match[3] != '*' && (int.tryParse(match[3]!) ?? 0) <= end) ||
          (response.contentLength >= 0 && response.contentLength != expected)) {
        await response.listen(null).cancel();
        throw const FormatException('音频分段响应范围不匹配');
      }
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (validateOutput &&
          !fullBody &&
          builder.length + chunk.length > expected) {
        throw const FormatException('音频分段响应超长');
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (validateOutput && fullBody) {
      // A server may ignore Range. Only accept a complete requested slice.
      if (bytes.length <= end) throw const FormatException('音频响应缺少请求区间');
      return bytes.sublist(start, end + 1);
    }
    if (validateOutput && bytes.length != expected) {
      throw const FormatException('音频分段响应不完整');
    }
    if (response.statusCode == HttpStatus.ok && start > 0) {
      final sliceEnd = min(bytes.length, end + 1);
      if (start >= sliceEnd) {
        throw const AppleCbcsException('Apple 分片响应短于请求 Range');
      }
      return bytes.sublist(start, sliceEnd);
    }
    return bytes;
  }

  static final _contentRange = RegExp(
    r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
    caseSensitive: false,
  );

  Future<T> _fetchWithRetry<T>(Future<T> Function() fetch) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await fetch();
      } on SocketException {
        // Retry an individual CDN GET with its original Range, not decryption.
        if (attempt >= 2) rethrow;
      } on HttpException catch (error) {
        final status = error.uri == null
            ? null
            : int.tryParse(
                RegExp(r'(\d{3})$').firstMatch(error.message)?.group(1) ?? '',
              );
        if (attempt >= 2 ||
            (status != null &&
                status != HttpStatus.requestTimeout &&
                status != HttpStatus.tooManyRequests &&
                status < 500)) {
          rethrow;
        }
      } on TimeoutException {
        if (attempt >= 2) rethrow;
      } on FormatException {
        if (attempt >= 2) rethrow;
      } on TlsException {
        // Includes certificate and TLS handshake failures.
        rethrow;
      }
      await Future<void>.delayed(networkRetryDelay * (attempt + 1));
    }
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
      final totalSize = session.totalSize;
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
      request.response.statusCode = range == null
          ? HttpStatus.ok
          : HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.contentType = ContentType('audio', 'mp4');
      request.response.contentLength = reqEnd - reqStart + 1;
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

      var position = reqStart;
      final headerBytes = session.header.bytes;
      if (position < headerBytes.length) {
        final headerEnd = min(reqEnd + 1, headerBytes.length);
        request.response.add(
          Uint8List.sublistView(headerBytes, position, headerEnd),
        );
        position = headerEnd;
      }

      // Mobile BASS already reads ahead. Let its HTTP consumer set the pace
      // instead of queuing two extra fragments while the cover starts moving.
      final paceReads =
          (Platform.isAndroid || Platform.isIOS) && validateOutput;
      while (position <= reqEnd && !session.closed) {
        final index = session.fragmentAt(position);
        final slot = session.header.fragments[index];
        final plain = await session.readAudio(index, prefetch: !paceReads);
        if (session.closed) break;
        final offset = position - slot.virtualStart;
        final available = plain.length - offset;
        if (available <= 0) {
          position = slot.virtualStart + slot.bytes;
          continue;
        }
        final remaining = reqEnd - position + 1;
        final count = min(available, remaining);
        request.response.add(
          Uint8List.sublistView(plain, offset, offset + count),
        );
        position += count;
        if (paceReads && position <= reqEnd) await request.response.flush();
      }
      await request.response.close();
    } catch (error) {
      // Once a response has started the native player only sees a closed socket.
      if (error is InvalidAudioFrames &&
          !session.closed &&
          !session.failure.isCompleted) {
        session.failure.complete(error);
        onDiagnostic?.call('invalid_m4a stage=stream $error');
      }
      try {
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.removeAll(HttpHeaders.contentRangeHeader);
        request.response.contentLength = 0;
        await request.response.close();
      } on StateError {
        request.response.deadline = Duration.zero;
      } on SocketException {
        // A seek or track switch already closed the response.
      }
    }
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
    if (endText.isEmpty) return (start: start, end: totalSize - 1);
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

class _AppleCbcsSession {
  _AppleCbcsSession({
    required this.fileUrl,
    required this.init,
    required this.header,
    required this.audioIndex,
    required this.templates,
    required this.fetchRange,
    required this.cacheLimitBytes,
  });

  final String fileUrl;
  final AppleInitSegment init;
  final AppleTrackHeader header;
  final List<AppleSegmentIndex>? audioIndex;
  final Map<String, AppleTemplateDecryptor> templates;
  final Future<Uint8List> Function(String url, int start, int end) fetchRange;
  final int cacheLimitBytes;

  final _cache = <int, Uint8List>{};
  final _inflight = <int, Future<Uint8List>>{};
  final failure = Completer<InvalidAudioFrames>();
  int _cacheBytes = 0;
  bool closed = false;

  int get totalSize => header.totalSize;

  int fragmentAt(int position) {
    final fragments = header.fragments;
    var low = 0;
    var high = fragments.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (fragments[mid].virtualStart <= position) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  Future<Uint8List> readAudio(int index, {bool prefetch = true}) async {
    final bytes = await loadFragment(index, prefetch: prefetch);
    final samples = audioIndex?[index].sampleSizes;
    if (samples != null) {
      validateM4aFrames(
        bytes,
        samples,
        codec: init.metadata.codec,
        fragment: index,
        frameLength: init.metadata.frameLength,
      );
    }
    return bytes;
  }

  Future<Uint8List> loadFragment(int index, {bool prefetch = true}) {
    if (closed) {
      return Future.error(const AppleCbcsException('Apple Music 流已释放'));
    }
    if (prefetch) {
      for (var next = index + 1; next <= index + 2; next++) {
        if (next >= header.fragments.length) break;
        if (_cache.containsKey(next) || _inflight.containsKey(next)) continue;
        unawaited(
          loadFragment(next, prefetch: false).then((_) {}, onError: (_) {}),
        );
      }
    }
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return Future.value(cached);
    }
    final pending = _inflight[index];
    if (pending != null) return pending;

    final future = _fetchAndDecrypt(index);
    _inflight[index] = future;
    unawaited(
      future
          .whenComplete(() {
            if (identical(_inflight[index], future)) {
              _inflight.remove(index);
            }
          })
          .then<void>((_) {}, onError: (_) {}),
    );
    return future;
  }

  Future<Uint8List> _fetchAndDecrypt(int index) async {
    final slot = header.fragments[index];
    final template = templates[slot.keyUri];
    if (template == null) {
      throw const AppleCbcsException('缺少 Apple Music 密钥模板');
    }
    final sourceStart = slot.sourceStart ?? slot.remoteStart;
    final raw = await fetchRange(fileUrl, sourceStart, slot.remoteEnd);
    if (closed) {
      throw const AppleCbcsException('Apple Music 流已释放');
    }
    final moof = readMp4Box(raw, slot.moofOffset);
    if (moof.type != 'moof') {
      throw const AppleCbcsException('Apple Music 分片起点不是 moof');
    }
    final info = parseAppleFragment(
      raw,
      moof,
      init.trex,
      init.ivSize,
      sourceStart,
    );
    final plain = template.decryptFragmentSamples(
      data: raw,
      info: info,
      cryptBlocks: init.cryptBlocks,
      skipBlocks: init.skipBlocks,
      constantIv: init.constantIv,
    );
    if (plain.length != slot.bytes) {
      throw const AppleCbcsException('Apple Music 分片解密后长度不符');
    }
    if (!closed) _putCache(index, plain);
    return plain;
  }

  void _putCache(int index, Uint8List data) {
    final existing = _cache.remove(index);
    if (existing != null) _cacheBytes -= existing.length;
    _cache[index] = data;
    _cacheBytes += data.length;
    while (_cacheBytes > cacheLimitBytes && _cache.length > 1) {
      final oldestKey = _cache.keys.first;
      final oldest = _cache.remove(oldestKey);
      if (oldest != null) _cacheBytes -= oldest.length;
    }
  }

  void close() {
    closed = true;
    _cache.clear();
    _inflight.clear();
    _cacheBytes = 0;
    for (final template in templates.values.toSet()) {
      template.dispose();
    }
  }
}
