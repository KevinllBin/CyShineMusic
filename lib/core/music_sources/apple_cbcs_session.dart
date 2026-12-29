part of 'apple_cbcs_stream_server.dart';

/// Deduplicate concurrent reads and dispose handles even when a request
/// completes after a track switch.
class _AppleTemplates {
  _AppleTemplates(this.fetch);

  final Future<AppleTemplateDecryptor> Function(String) fetch;
  final _jobs = <String, Future<AppleTemplateDecryptor>>{};
  final _ready = <AppleTemplateDecryptor>{};
  bool _closed = false;

  Future<AppleTemplateDecryptor> get(String uri) =>
      _jobs.putIfAbsent(uri, () => _load(uri));

  Future<AppleTemplateDecryptor> _load(String uri) async {
    if (_closed) throw const AppleCbcsException('Apple Music 流已释放');
    try {
      final template = await fetch(uri);
      if (_closed) {
        template.dispose();
        throw const AppleCbcsException('Apple Music 流已释放');
      }
      _ready.add(template);
      return template;
    } catch (_) {
      _jobs.remove(uri);
      rethrow;
    }
  }

  Future<void> warm(Iterable<String> uris) async {
    for (final uri in uris) {
      if (_closed) break;
      try {
        await get(uri);
      } catch (_) {
        // The foreground read can retry.
      }
    }
  }

  void close() {
    _closed = true;
    for (final template in _ready) {
      template.dispose();
    }
    _ready.clear();
    _jobs.clear();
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
  final _AppleTemplates templates;
  final Future<Uint8List> Function(String url, int start, int end) fetchRange;
  final int cacheLimitBytes;

  final _cache = <int, Uint8List>{};
  final _inflight = <int, Future<Uint8List>>{};
  final failure = Completer<InvalidAudioFrames>();
  int _cacheBytes = 0;
  bool closed = false;
  bool _probed = false;

  /// Reuse the full first range that supplied the initial sample index.
  Future<void> prime(Uint8List first) async {
    _decode(0, first, await templates.get(header.fragments.first.keyUri));
    await readAudio(0, prefetch: false);
  }

  /// Validate the continuation without making the first read wait for a
  /// distant network range. Every fragment is also checked before delivery.
  Future<void> probeContinuation() async {
    if (_probed || audioIndex == null || closed) return;
    _probed = true;
    final count = header.fragments.length;
    for (final index in {
      if (init.metadata.isAlac && count > 1) 1,
      count * 3 ~/ 4,
    }) {
      if (closed || index == 0) continue;
      try {
        await readAudio(index, prefetch: false);
      } on InvalidAudioFrames catch (error) {
        if (!closed && !failure.isCompleted) failure.complete(error);
        return;
      } catch (_) {
        // Speculative network failures can be retried by the real reader.
      }
    }
  }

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
    // Give the requested fragment first choice of the two network slots.
    final current = _loadFragment(index);
    final next = index + 1;
    if (prefetch &&
        next < header.fragments.length &&
        !_cache.containsKey(next)) {
      _loadFragment(next).ignore();
    }
    final bytes = await current;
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

  Future<Uint8List> _loadFragment(int index) {
    if (closed) {
      return Future.error(const AppleCbcsException('Apple Music 流已释放'));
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
    final template = await templates.get(slot.keyUri);
    if (closed) throw const AppleCbcsException('Apple Music 流已释放');
    final raw = await fetchRange(
      fileUrl,
      slot.sourceStart ?? slot.remoteStart,
      slot.remoteEnd,
    );
    return _decode(index, raw, template);
  }

  Uint8List _decode(int index, Uint8List raw, AppleTemplateDecryptor template) {
    final slot = header.fragments[index];
    final sourceStart = slot.sourceStart ?? slot.remoteStart;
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
    templates.close();
  }
}
