import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import '../bass_player.dart';

// BASS constants (bass.h)
const int _bassDeviceDefault = -1;
const int _bassSampleFloat = 256;
const int _bassStreamAutoFree = 0x40000;
// Keep file reads off the stream-creation path. This is particularly useful
// when the first ALAC/FLAC stream causes the decoder to touch a cold file.
const int _bassAsyncFile = 0x40000000;
const int _bassUnicode = 0x80000000;
const int _bassPosByte = 0;
const int _bassAttribVol = 2;
const int _bassActiveStopped = 0;
const int _bassActivePlaying = 1;
const int _bassActiveStalled = 2;
const int _bassActivePaused = 3;
const int _bassDataFft1024 = 0x80000002;
const int _bassDataError = 0xFFFFFFFF;
const int _fftBinCount = 512;

typedef _BassInitNative =
    Int32 Function(
      Int32 device,
      Uint32 freq,
      Uint32 flags,
      Pointer<Void> win,
      Pointer<Void> dsguid,
    );
typedef _BassInitDart =
    int Function(
      int device,
      int freq,
      int flags,
      Pointer<Void> win,
      Pointer<Void> dsguid,
    );

typedef _BassFreeNative = Int32 Function();
typedef _BassFreeDart = int Function();

typedef _BassGetVersionNative = Uint32 Function();
typedef _BassGetVersionDart = int Function();

typedef _BassErrorGetCodeNative = Int32 Function();
typedef _BassErrorGetCodeDart = int Function();

typedef _BassPluginLoadNative =
    Uint32 Function(Pointer<Uint16> file, Uint32 flags);
typedef _BassPluginLoadDart = int Function(Pointer<Uint16> file, int flags);

typedef _BassStreamCreateFileNative =
    Uint32 Function(
      Int32 mem,
      Pointer<Void> file,
      Uint64 offset,
      Uint64 length,
      Uint32 flags,
    );
typedef _BassStreamCreateFileDart =
    int Function(
      int mem,
      Pointer<Void> file,
      int offset,
      int length,
      int flags,
    );

typedef _BassStreamCreateUrlNative =
    Uint32 Function(
      Pointer<Uint16> url,
      Uint32 offset,
      Uint32 flags,
      Pointer<Void> proc,
      Pointer<Void> user,
    );
typedef _BassStreamCreateUrlDart =
    int Function(
      Pointer<Uint16> url,
      int offset,
      int flags,
      Pointer<Void> proc,
      Pointer<Void> user,
    );

typedef _BassStreamFreeNative = Int32 Function(Uint32 handle);
typedef _BassStreamFreeDart = int Function(int handle);

typedef _BassChannelPlayNative = Int32 Function(Uint32 handle, Int32 restart);
typedef _BassChannelPlayDart = int Function(int handle, int restart);

typedef _BassChannelPauseNative = Int32 Function(Uint32 handle);
typedef _BassChannelPauseDart = int Function(int handle);

typedef _BassChannelStopNative = Int32 Function(Uint32 handle);
typedef _BassChannelStopDart = int Function(int handle);

typedef _BassChannelIsActiveNative = Uint32 Function(Uint32 handle);
typedef _BassChannelIsActiveDart = int Function(int handle);

typedef _BassChannelGetLengthNative =
    Uint64 Function(Uint32 handle, Uint32 mode);
typedef _BassChannelGetLengthDart = int Function(int handle, int mode);

typedef _BassChannelGetPositionNative =
    Uint64 Function(Uint32 handle, Uint32 mode);
typedef _BassChannelGetPositionDart = int Function(int handle, int mode);

typedef _BassChannelSetPositionNative =
    Int32 Function(Uint32 handle, Uint64 pos, Uint32 mode);
typedef _BassChannelSetPositionDart =
    int Function(int handle, int pos, int mode);

typedef _BassChannelBytes2SecondsNative =
    Double Function(Uint32 handle, Uint64 pos);
typedef _BassChannelBytes2SecondsDart = double Function(int handle, int pos);

typedef _BassChannelSeconds2BytesNative =
    Uint64 Function(Uint32 handle, Double pos);
typedef _BassChannelSeconds2BytesDart = int Function(int handle, double pos);

typedef _BassChannelSetAttributeNative =
    Int32 Function(Uint32 handle, Uint32 attrib, Float value);
typedef _BassChannelSetAttributeDart =
    int Function(int handle, int attrib, double value);

typedef _BassChannelGetDataNative =
    Uint32 Function(Uint32 handle, Pointer<Void> buffer, Uint32 length);
typedef _BassChannelGetDataDart =
    int Function(int handle, Pointer<Void> buffer, int length);

// Minimal Win32 GlobalAlloc/GlobalFree or Dart native memory allocation via
// kernel32 / ucrtbase is avoided by using `dart:ffi` HeapAlloc/HeapFree or
// calloc from ucrtbase.dll.
typedef _CallocNative = Pointer<Void> Function(IntPtr count, IntPtr size);
typedef _CallocDart = Pointer<Void> Function(int count, int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

class WindowsBassBackend {
  WindowsBassBackend({required this.onSnapshot});

  final void Function(BassPlaybackSnapshot snapshot) onSnapshot;

  DynamicLibrary? _lib;
  late _CallocDart _calloc;
  late _FreeDart _free;
  late _BassInitDart _init;
  late _BassFreeDart _bassFree;
  late _BassGetVersionDart _getVersion;
  late _BassErrorGetCodeDart _errorGetCode;
  late _BassPluginLoadDart _pluginLoad;
  late _BassStreamCreateFileDart _streamCreateFile;
  late _BassStreamCreateUrlDart _streamCreateUrl;
  late _BassStreamFreeDart _streamFree;
  late _BassChannelPlayDart _channelPlay;
  late _BassChannelPauseDart _channelPause;
  late _BassChannelStopDart _channelStop;
  late _BassChannelIsActiveDart _channelIsActive;
  late _BassChannelGetLengthDart _channelGetLength;
  late _BassChannelGetPositionDart _channelGetPosition;
  late _BassChannelSetPositionDart _channelSetPosition;
  late _BassChannelBytes2SecondsDart _bytes2Seconds;
  late _BassChannelSeconds2BytesDart _seconds2Bytes;
  late _BassChannelSetAttributeDart _channelSetAttribute;
  late _BassChannelGetDataDart _channelGetData;

  bool _initialized = false;
  int _stream = 0;
  Pointer<Float>? _fftBuffer;
  final List<double> _fftMagnitudes = List<double>.filled(_fftBinCount, 0.0);
  double _volume = 1.0;
  bool _wasPlaying = false;
  Timer? _pollTimer;
  Timer? _durationRefreshTimer;
  int _loadGeneration = 0;
  HttpClient? _downloadClient;
  final Map<String, Duration> _durationCache = <String, Duration>{};
  Duration? _activeDuration;

  BassEngineInfo initialize() {
    if (_initialized) {
      return _engineInfo();
    }
    final crt = DynamicLibrary.open('ucrtbase.dll');
    _calloc = crt.lookupFunction<_CallocNative, _CallocDart>('calloc');
    _free = crt.lookupFunction<_FreeNative, _FreeDart>('free');

    final dllPath = _resolveDllPath('bass.dll');
    final lib = DynamicLibrary.open(dllPath);
    _lib = lib;

    _init = lib.lookupFunction<_BassInitNative, _BassInitDart>('BASS_Init');
    _bassFree = lib.lookupFunction<_BassFreeNative, _BassFreeDart>('BASS_Free');
    _getVersion = lib
        .lookupFunction<_BassGetVersionNative, _BassGetVersionDart>(
          'BASS_GetVersion',
        );
    _errorGetCode = lib
        .lookupFunction<_BassErrorGetCodeNative, _BassErrorGetCodeDart>(
          'BASS_ErrorGetCode',
        );
    _pluginLoad = lib
        .lookupFunction<_BassPluginLoadNative, _BassPluginLoadDart>(
          'BASS_PluginLoad',
        );
    _streamCreateFile = lib
        .lookupFunction<_BassStreamCreateFileNative, _BassStreamCreateFileDart>(
          'BASS_StreamCreateFile',
        );
    _streamCreateUrl = lib
        .lookupFunction<_BassStreamCreateUrlNative, _BassStreamCreateUrlDart>(
          'BASS_StreamCreateURL',
        );
    _streamFree = lib
        .lookupFunction<_BassStreamFreeNative, _BassStreamFreeDart>(
          'BASS_StreamFree',
        );
    _channelPlay = lib
        .lookupFunction<_BassChannelPlayNative, _BassChannelPlayDart>(
          'BASS_ChannelPlay',
        );
    _channelPause = lib
        .lookupFunction<_BassChannelPauseNative, _BassChannelPauseDart>(
          'BASS_ChannelPause',
        );
    _channelStop = lib
        .lookupFunction<_BassChannelStopNative, _BassChannelStopDart>(
          'BASS_ChannelStop',
        );
    _channelIsActive = lib
        .lookupFunction<_BassChannelIsActiveNative, _BassChannelIsActiveDart>(
          'BASS_ChannelIsActive',
        );
    _channelGetLength = lib
        .lookupFunction<_BassChannelGetLengthNative, _BassChannelGetLengthDart>(
          'BASS_ChannelGetLength',
        );
    _channelGetPosition = lib
        .lookupFunction<
          _BassChannelGetPositionNative,
          _BassChannelGetPositionDart
        >('BASS_ChannelGetPosition');
    _channelSetPosition = lib
        .lookupFunction<
          _BassChannelSetPositionNative,
          _BassChannelSetPositionDart
        >('BASS_ChannelSetPosition');
    _bytes2Seconds = lib
        .lookupFunction<
          _BassChannelBytes2SecondsNative,
          _BassChannelBytes2SecondsDart
        >('BASS_ChannelBytes2Seconds');
    _seconds2Bytes = lib
        .lookupFunction<
          _BassChannelSeconds2BytesNative,
          _BassChannelSeconds2BytesDart
        >('BASS_ChannelSeconds2Bytes');
    _channelSetAttribute = lib
        .lookupFunction<
          _BassChannelSetAttributeNative,
          _BassChannelSetAttributeDart
        >('BASS_ChannelSetAttribute');
    _channelGetData = lib
        .lookupFunction<_BassChannelGetDataNative, _BassChannelGetDataDart>(
          'BASS_ChannelGetData',
        );

    var ok = _init(_bassDeviceDefault, 48000, 0, nullptr, nullptr);
    if (ok == 0) {
      final code = _errorGetCode();
      // BASS_ERROR_ALREADY (14) means a previous Dart isolate (e.g. before a
      // Flutter hot restart) left BASS initialized in the host process with
      // potentially active orphaned streams. Free and re-initialize so stale
      // audio is stopped cleanly instead of playing alongside the new isolate.
      if (code == 14) {
        _bassFree();
        ok = _init(_bassDeviceDefault, 48000, 0, nullptr, nullptr);
      }
      if (ok == 0) {
        throw BassPlayerException(
          code: _errorGetCode(),
          message: 'BASS_Init failed on Windows',
          operation: 'initialize',
        );
      }
    }
    _tryLoadPlugin('bassalac.dll');
    _tryLoadPlugin('bassflac.dll');
    _tryLoadPlugin('bassopus.dll');
    _fftBuffer ??= _calloc(_fftBinCount, 4).cast<Float>();
    _initialized = true;
    return _engineInfo();
  }

  BassEngineInfo _engineInfo() {
    final v = _getVersion();
    final version =
        '${(v >> 24) & 0xFF}.${(v >> 16) & 0xFF}.${(v >> 8) & 0xFF}.${v & 0xFF}';
    return BassEngineInfo(
      version: version,
      fxVersion: 'windows-ffi',
      plugins: const {},
    );
  }

  void _tryLoadPlugin(String name) {
    final path = _tryResolveDllPath(name);
    if (path == null) return;
    final ptr = _toUtf16(path);
    try {
      _pluginLoad(ptr, _bassUnicode);
    } finally {
      _free(ptr.cast());
    }
  }

  String _resolveDllPath(String fileName) {
    return _tryResolveDllPath(fileName) ?? fileName;
  }

  String? _tryResolveDllPath(String fileName) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      '$exeDir\\$fileName',
      '$exeDir\\bass\\$fileName',
      'windows\\runner\\bass\\$fileName',
      'docs\\apple_music_probe\\bass-win\\bass\\x64\\$fileName',
      'docs\\apple_music_probe\\bass-win\\bassalac\\x64\\$fileName',
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  Pointer<Uint16> _toUtf16(String value) {
    final units = value.codeUnits;
    final ptr = _calloc(units.length + 1, 2).cast<Uint16>();
    for (var i = 0; i < units.length; i++) {
      ptr[i] = units[i];
    }
    ptr[units.length] = 0;
    return ptr;
  }

  Future<String> _downloadToTempCache(
    Uri source,
    Map<String, String> headers,
    int generation,
  ) async {
    final cacheDir = Directory(
      '${Directory.systemTemp.path}\\cyshine_audio_cache',
    );
    await cacheDir.create(recursive: true);
    final key = source.toString().hashCode.toUnsigned(32).toRadixString(16);
    final ext = _guessAudioExtension(source.path);
    final targetFile = File('${cacheDir.path}\\$key$ext');
    if (await targetFile.exists() && await targetFile.length() > 4096) {
      return targetFile.path;
    }

    if (generation != _loadGeneration) return targetFile.path;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    _downloadClient = client;
    final tempFile = File('${targetFile.path}.$pid.$generation.part');
    try {
      final request = await client.getUrl(source);
      headers.forEach((k, v) => request.headers.set(k, v));
      if (request.headers.value(HttpHeaders.userAgentHeader) == null) {
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        );
      }
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw BassPlayerException(
          code: response.statusCode,
          message: 'HTTP ${response.statusCode} loading audio stream',
          operation: 'load',
        );
      }
      final sink = tempFile.openWrite();
      try {
        await response.pipe(sink);
      } finally {
        await sink.close();
      }
      if (generation == _loadGeneration) {
        await tempFile.rename(targetFile.path);
      }
      return targetFile.path;
    } finally {
      if (identical(_downloadClient, client)) _downloadClient = null;
      client.close(force: true);
      if (await tempFile.exists()) await tempFile.delete();
    }
  }

  void cancelPendingLoad() {
    _loadGeneration++;
    _durationRefreshTimer?.cancel();
    _durationRefreshTimer = null;
    _downloadClient?.close(force: true);
    _downloadClient = null;
  }

  String _guessAudioExtension(String path) {
    final lower = path.toLowerCase();
    for (final ext in const [
      '.flac',
      '.mp3',
      '.m4a',
      '.aac',
      '.ogg',
      '.wav',
      '.opus',
    ]) {
      if (lower.endsWith(ext)) return ext;
    }
    return '.audio';
  }

  Future<BassPlaybackSnapshot> load(
    Uri source, {
    Map<String, String> headers = const {},
  }) async {
    cancelPendingLoad();
    final generation = _loadGeneration;
    _freeStream();
    final isFile = source.scheme == 'file' || source.scheme.isEmpty;
    final String filePath;
    if (isFile) {
      filePath = source.scheme == 'file'
          ? source.toFilePath(windows: true)
          : source.toString();
    } else {
      try {
        filePath = await _downloadToTempCache(source, headers, generation);
      } catch (_) {
        if (generation != _loadGeneration) {
          return const BassPlaybackSnapshot.idle();
        }
        rethrow;
      }
      if (generation != _loadGeneration) {
        return const BassPlaybackSnapshot.idle();
      }
    }

    // Let Flutter paint the track handoff before the synchronous BASS handle
    // creation below. The decoder still opens immediately after that frame,
    // while the visible transition no longer starts with a blocked first tick.
    await Future<void>.delayed(Duration.zero);
    if (generation != _loadGeneration) {
      return const BassPlaybackSnapshot.idle();
    }

    final ptr = _toUtf16(filePath);
    int handle;
    try {
      handle = _streamCreateFile(
        0,
        ptr.cast(),
        0,
        0,
        _bassUnicode | _bassSampleFloat | _bassAsyncFile,
      );
    } finally {
      _free(ptr.cast());
    }
    if (handle == 0 && !isFile) {
      final headerLines = headers.entries
          .map((e) => '${e.key}: ${e.value}\r\n')
          .join();
      final urlWithHeaders = headerLines.isEmpty
          ? source.toString()
          : '${source.toString()}\r\n$headerLines';
      final urlPtr = _toUtf16(urlWithHeaders);
      try {
        handle = _streamCreateUrl(
          urlPtr,
          0,
          _bassUnicode | _bassSampleFloat | _bassStreamAutoFree,
          nullptr,
          nullptr,
        );
      } finally {
        _free(urlPtr.cast());
      }
    }
    if (handle == 0) {
      final code = _errorGetCode();
      throw BassPlayerException(
        code: code,
        message: 'Failed to open audio stream: $source',
        operation: 'load',
      );
    }
    if (generation != _loadGeneration) {
      _streamFree(handle);
      return const BassPlaybackSnapshot.idle();
    }
    _stream = handle;
    _wasPlaying = false;
    _channelSetAttribute(_stream, _bassAttribVol, _volume);
    final cachedDuration = _durationCache[filePath];
    _activeDuration = cachedDuration;
    // BASS may scan all seek points on the first length query. Do that after
    // the handoff has been painted, then publish the duration through the
    // normal snapshot stream. Subsequent opens reuse the small path cache.
    final snapshot = _currentSnapshot(
      overrideState: BassProcessingState.ready,
      readDuration: false,
      durationOverride: cachedDuration,
    );
    onSnapshot(snapshot);
    if (cachedDuration == null) {
      _durationRefreshTimer = Timer(const Duration(milliseconds: 360), () {
        _durationRefreshTimer = null;
        if (generation != _loadGeneration || handle != _stream) return;
        final refreshed = _currentSnapshot(readDuration: true);
        final duration = refreshed.duration;
        _activeDuration = duration;
        if (duration != null) _durationCache[filePath] = duration;
        onSnapshot(refreshed);
      });
    }
    return snapshot;
  }

  BassPlaybackSnapshot play() {
    if (_stream == 0) return const BassPlaybackSnapshot.idle();
    final ok = _channelPlay(_stream, 0);
    if (ok == 0) {
      throw BassPlayerException(
        code: _errorGetCode(),
        message: 'BASS_ChannelPlay failed',
        operation: 'play',
      );
    }
    _wasPlaying = true;
    _startPolling();
    final snapshot = _currentSnapshot();
    onSnapshot(snapshot);
    return snapshot;
  }

  BassPlaybackSnapshot pause() {
    if (_stream == 0) return const BassPlaybackSnapshot.idle();
    _channelPause(_stream);
    _wasPlaying = false;
    _stopPolling();
    final snapshot = _currentSnapshot();
    onSnapshot(snapshot);
    return snapshot;
  }

  BassPlaybackSnapshot stop() {
    cancelPendingLoad();
    if (_stream == 0) return const BassPlaybackSnapshot.idle();
    _channelStop(_stream);
    _wasPlaying = false;
    _freeStream();
    const snapshot = BassPlaybackSnapshot.idle();
    onSnapshot(snapshot);
    return snapshot;
  }

  BassPlaybackSnapshot seek(Duration position) {
    if (_stream == 0) return const BassPlaybackSnapshot.idle();
    final seconds = position.inMilliseconds / 1000.0;
    final bytes = _seconds2Bytes(_stream, seconds < 0 ? 0.0 : seconds);
    _channelSetPosition(_stream, bytes, _bassPosByte);
    final snapshot = _currentSnapshot();
    onSnapshot(snapshot);
    return snapshot;
  }

  void setVolume(double volume) {
    _volume = volume.clamp(0.0, 1.0);
    if (_stream != 0) {
      _channelSetAttribute(_stream, _bassAttribVol, _volume);
    }
  }

  /// Reads the current 1024-point FFT from the active playback stream without
  /// advancing playback. Returns `null` when idle, paused, or unavailable.
  BassAudioSpectrum? sampleSpectrum() {
    final buffer = _fftBuffer;
    if (!_initialized || _stream == 0 || buffer == null) return null;
    if (_channelIsActive(_stream) != _bassActivePlaying) return null;
    final bytes = _channelGetData(_stream, buffer.cast(), _bassDataFft1024);
    if (bytes == 0 || bytes == _bassDataError) return null;
    for (var i = 0; i < _fftBinCount; i++) {
      _fftMagnitudes[i] = buffer[i];
    }
    return analyzeBassFftMagnitudes(_fftMagnitudes);
  }

  void _startPolling() {
    _pollTimer ??= Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_stream == 0) return;
      final active = _channelIsActive(_stream);
      if (active == _bassActiveStopped && _wasPlaying) {
        _wasPlaying = false;
        _stopPolling();
        onSnapshot(
          _currentSnapshot(overrideState: BassProcessingState.completed),
        );
        return;
      }
      onSnapshot(_currentSnapshot());
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  BassPlaybackSnapshot _currentSnapshot({
    BassProcessingState? overrideState,
    bool readDuration = false,
    Duration? durationOverride,
  }) {
    if (_stream == 0) return const BassPlaybackSnapshot.idle();
    final active = _channelIsActive(_stream);
    final lenBytes = readDuration
        ? _channelGetLength(_stream, _bassPosByte)
        : 0;
    final posBytes = _channelGetPosition(_stream, _bassPosByte);
    final duration = durationOverride ?? _activeDuration;
    final durationSec = duration == null
        ? _bytes2Seconds(_stream, lenBytes)
        : duration.inMicroseconds / Duration.microsecondsPerSecond;
    final posSec = _bytes2Seconds(_stream, posBytes);
    final resolvedDuration = durationSec > 0
        ? Duration(milliseconds: (durationSec * 1000).round())
        : null;
    final position = posSec > 0
        ? Duration(milliseconds: (posSec * 1000).round())
        : Duration.zero;
    final state =
        overrideState ??
        switch (active) {
          _bassActivePlaying => BassProcessingState.ready,
          _bassActivePaused => BassProcessingState.ready,
          _bassActiveStalled => BassProcessingState.buffering,
          _ => BassProcessingState.idle,
        };
    return BassPlaybackSnapshot(
      playing: active == _bassActivePlaying,
      processingState: state,
      position: position,
      bufferedPosition: resolvedDuration ?? position,
      duration: resolvedDuration,
    );
  }

  void _freeStream() {
    _stopPolling();
    _durationRefreshTimer?.cancel();
    _durationRefreshTimer = null;
    _activeDuration = null;
    if (_stream != 0) {
      _streamFree(_stream);
      _stream = 0;
    }
  }

  void dispose() {
    cancelPendingLoad();
    _freeStream();
    final buffer = _fftBuffer;
    if (buffer != null) {
      _fftBuffer = null;
      _free(buffer.cast());
    }
    if (_initialized && _lib != null) {
      _bassFree();
      _initialized = false;
    }
  }
}
