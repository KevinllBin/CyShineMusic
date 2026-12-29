library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/windows_bass_backend.dart';

enum BassProcessingState { idle, loading, buffering, ready, completed, error }

enum BassBiquadFilter { peaking, lowShelf, highShelf, lowPass, highPass }

@immutable
class BassEqualizerBand {
  const BassEqualizerBand({
    required this.id,
    required this.filter,
    required this.frequencyHz,
    this.enabled = true,
    this.gainDb = 0,
    this.q = 0.707,
  });

  final String id;
  final BassBiquadFilter filter;
  final double frequencyHz;
  final bool enabled;
  final double gainDb;
  final double q;

  Map<String, Object> toMap() => {
    'id': id,
    'filter': filter.name,
    'frequencyHz': frequencyHz,
    'enabled': enabled,
    'gainDb': gainDb,
    'q': q,
  };
}

@immutable
class BassEqualizerConfiguration {
  const BassEqualizerConfiguration({
    required this.enabled,
    this.inputGainDb = 0,
    this.outputGainDb = 0,
    this.bands = const [],
  }) : assert(bands.length <= 32);

  const BassEqualizerConfiguration.disabled()
    : enabled = false,
      inputGainDb = 0,
      outputGainDb = 0,
      bands = const [];

  final bool enabled;
  final double inputGainDb;
  final double outputGainDb;
  final List<BassEqualizerBand> bands;

  Map<String, Object> toMap() => {
    'enabled': enabled,
    'inputGainDb': inputGainDb,
    'outputGainDb': outputGainDb,
    'bands': bands.map((band) => band.toMap()).toList(growable: false),
  };
}

@immutable
class BassEngineInfo {
  const BassEngineInfo({
    required this.version,
    required this.fxVersion,
    required this.plugins,
  });

  final String version;
  final String fxVersion;
  final Map<String, String> plugins;

  factory BassEngineInfo.fromMap(Map<Object?, Object?> map) {
    final rawPlugins = map['plugins'];
    return BassEngineInfo(
      version: map['version'] as String? ?? 'unknown',
      fxVersion: map['fxVersion'] as String? ?? 'unknown',
      plugins: rawPlugins is Map
          ? rawPlugins.map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : const {},
    );
  }
}

@immutable
class BassAudioSpectrum {
  const BassAudioSpectrum({
    required this.bass,
    required this.mid,
    required this.treble,
    required this.level,
    required this.bands,
  });

  static const int bandCount = 16;

  static const BassAudioSpectrum silent = BassAudioSpectrum(
    bass: 0,
    mid: 0,
    treble: 0,
    level: 0,
    bands: <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  );

  /// Normalized low-frequency rhythm energy (sub-bass & kick, ~45–180 Hz).
  final double bass;

  /// Normalized mid-frequency energy (snare, vocals, body, ~180–1600 Hz).
  final double mid;

  /// Normalized high-frequency energy (hats, shimmer, ~1.6–8 kHz).
  final double treble;

  /// Overall perceived energy in [0, 1].
  final double level;

  /// 16 logarithmically-spaced frequency bands in [0, 1].
  final List<double> bands;
}

/// Converts a 512-bin (1024-point) BASS FFT magnitude array into a normalized
/// [BassAudioSpectrum] with 16 log-spaced bands and perceptual compression.
BassAudioSpectrum analyzeBassFftMagnitudes(List<double> bins) {
  const bandEdges = <int>[
    1,
    2,
    3,
    4,
    6,
    8,
    11,
    15,
    20,
    27,
    36,
    48,
    64,
    86,
    115,
    154,
    200,
  ];
  final binCount = bins.length;
  if (binCount <= 1) return BassAudioSpectrum.silent;

  const logScale = 28.0;
  final invLogNorm = 1.0 / math.log(1.0 + logScale);
  final bands = List<double>.filled(BassAudioSpectrum.bandCount, 0.0);

  for (var b = 0; b < BassAudioSpectrum.bandCount; b++) {
    final start = bandEdges[b];
    if (start >= binCount) break;
    final end = math.min(bandEdges[b + 1], binCount);
    if (end <= start) continue;
    var sumSq = 0.0;
    var count = 0;
    for (var i = start; i < end; i++) {
      final value = bins[i];
      if (value.isFinite && value > 0) {
        sumSq += value * value;
      }
      count++;
    }
    if (count == 0 || sumSq <= 0) continue;
    final rms = math.sqrt(sumSq / count);
    // Compensate natural 1/f spectral roll-off so mid and treble voices still
    // animate the secondary wave cleanly.
    final compensated = rms * (1.0 + b * 0.24);
    bands[b] = (math.log(1.0 + compensated * logScale) * invLogNorm).clamp(
      0.0,
      1.0,
    );
  }

  final bass =
      (bands[0] * 0.32 + bands[1] * 0.32 + bands[2] * 0.22 + bands[3] * 0.14)
          .clamp(0.0, 1.0);
  var midSum = 0.0;
  for (var b = 4; b <= 10; b++) {
    midSum += bands[b];
  }
  final mid = (midSum / 7.0).clamp(0.0, 1.0);
  var trebleSum = 0.0;
  for (var b = 11; b <= 15; b++) {
    trebleSum += bands[b];
  }
  final treble = (trebleSum / 5.0).clamp(0.0, 1.0);
  final level = (bass * 0.48 + mid * 0.36 + treble * 0.16).clamp(0.0, 1.0);
  return BassAudioSpectrum(
    bass: bass,
    mid: mid,
    treble: treble,
    level: level,
    bands: bands,
  );
}

@immutable
class BassPlaybackSnapshot {
  const BassPlaybackSnapshot({
    required this.playing,
    required this.processingState,
    required this.position,
    required this.bufferedPosition,
    required this.duration,
  });

  const BassPlaybackSnapshot.idle()
    : playing = false,
      processingState = BassProcessingState.idle,
      position = Duration.zero,
      bufferedPosition = Duration.zero,
      duration = null;

  final bool playing;
  final BassProcessingState processingState;
  final Duration position;
  final Duration bufferedPosition;
  final Duration? duration;

  BassPlaybackSnapshot copyWith({
    bool? playing,
    BassProcessingState? processingState,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    bool clearDuration = false,
  }) {
    return BassPlaybackSnapshot(
      playing: playing ?? this.playing,
      processingState: processingState ?? this.processingState,
      position: position ?? this.position,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      duration: clearDuration ? null : duration ?? this.duration,
    );
  }
}

class BassPlayerException implements Exception {
  const BassPlayerException({
    required this.code,
    required this.message,
    this.operation,
  });

  final int code;
  final String message;
  final String? operation;

  factory BassPlayerException.fromPlatform(PlatformException exception) {
    final details = exception.details;
    final detailCode = details is Map ? details['bassCode'] : null;
    final parsedCode = detailCode is num
        ? detailCode.toInt()
        : int.tryParse(
            RegExp(r'^BASS_(-?\d+)$').firstMatch(exception.code)?.group(1) ??
                '',
          );
    return BassPlayerException(
      code: parsedCode ?? -1,
      message: exception.message ?? exception.code,
      operation: details is Map ? details['operation']?.toString() : null,
    );
  }

  @override
  String toString() {
    final prefix = operation == null ? 'BASS' : 'BASS $operation';
    return '$prefix error $code: $message';
  }
}

class BassPlayer {
  BassPlayer({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methods =
          methodChannel ??
          const MethodChannel('com.cyshine.music/bass_player/methods'),
      _events =
          eventChannel ??
          const EventChannel('com.cyshine.music/bass_player/events');

  final MethodChannel _methods;
  final EventChannel _events;
  final Stopwatch _clock = Stopwatch()..start();
  final StreamController<BassPlaybackSnapshot> _playbackController =
      StreamController<BassPlaybackSnapshot>.broadcast(sync: true);
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration?> _durationController =
      StreamController<Duration?>.broadcast(sync: true);
  final StreamController<BassPlayerException> _errorController =
      StreamController<BassPlayerException>.broadcast(sync: true);
  final StreamController<bool> _networkController =
      StreamController<bool>.broadcast(sync: true);

  BassPlaybackSnapshot _snapshot = const BassPlaybackSnapshot.idle();
  bool? _networkAvailable;
  String? _networkError;
  Duration _anchorPosition = Duration.zero;
  Duration _anchorElapsed = Duration.zero;
  StreamSubscription<Object?>? _eventSubscription;
  Timer? _positionTimer;
  Duration _allowPositionRewindUntil = Duration.zero;
  String? _lastNativeSource;
  int? _lastNativeSequence;
  final _traceTimes = <String, Duration>{};
  final _traceOmitted = <String, int>{};
  bool _playbackDiagnosticsEnabled = false;
  bool _smartTransitionDiagnosticsEnabled = false;
  final _diagnosticController =
      StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  Stream<Map<Object?, Object?>> get diagnosticStream =>
      _diagnosticController.stream;

  void _trace(
    String action,
    Map<Object?, Object?> fields, {
    bool limited = false,
    bool smartTransition = false,
  }) {
    if (!(smartTransition
        ? _smartTransitionDiagnosticsEnabled
        : _playbackDiagnosticsEnabled)) {
      return;
    }
    final now = _clock.elapsed;
    final last = _traceTimes[action];
    if (limited && last != null && now - last < const Duration(seconds: 1)) {
      _traceOmitted[action] = (_traceOmitted[action] ?? 0) + 1;
      return;
    }
    _traceTimes[action] = now;
    _diagnosticController.add({
      'action': action,
      'scope': smartTransition ? 'groove-shift-trace' : 'player-trace',
      'dartMonoMs': now.inMilliseconds,
      ...fields,
      if (_traceOmitted.containsKey(action))
        'omitted': _traceOmitted.remove(action),
    });
  }

  Future<BassEngineInfo>? _initialization;
  WindowsBassBackend? _windowsBackend;
  int _windowsLoadGeneration = 0;
  BassEqualizerConfiguration? _pendingEqualizer;
  bool _equalizerPumpRunning = false;
  bool _disposed = false;

  Stream<BassPlaybackSnapshot> get playbackEventStream =>
      _playbackController.stream;
  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<BassPlayerException> get errorStream => _errorController.stream;

  /// Emits whenever [networkUsable] flips.
  Stream<bool> get networkUsableStream => _networkController.stream;
  BassPlaybackSnapshot get snapshot => _snapshot;

  /// False when Android reports no default network; null until it is known.
  bool? get networkAvailable => _networkAvailable;

  /// Why the active remote stream is reconnecting; null while its data flows.
  String? get networkError => _networkError;

  /// Whether nothing currently indicates a network problem.
  bool get networkUsable => _networkAvailable != false && _networkError == null;
  Duration get position => _interpolatedPosition();
  Duration? get duration => _snapshot.duration;
  Duration get bufferedPosition => _snapshot.bufferedPosition;
  bool get playing => _snapshot.playing;
  BassProcessingState get processingState => _snapshot.processingState;
  double get speed => 1;

  /// Samples the active playback stream's real-time FFT spectrum when running
  /// on a backend that supports synchronous analysis (Windows BASS FFI).
  BassAudioSpectrum? sampleSpectrum() {
    if (_disposed) return null;
    return _windowsBackend?.sampleSpectrum();
  }

  Future<void> setDiagnosticRecording({
    required bool playback,
    required bool smartTransition,
  }) async {
    _playbackDiagnosticsEnabled = playback;
    _smartTransitionDiagnosticsEnabled = smartTransition;
    _traceTimes.clear();
    _traceOmitted.clear();
    if (_initialization == null || _disposed) return;
    await _sendDiagnosticRecording();
  }

  Future<void> _sendDiagnosticRecording() async {
    if (_windowsBackend != null) return;
    await _invokeMap('setDiagnosticRecording', {
      'playback': _playbackDiagnosticsEnabled,
      'smartTransition': _smartTransitionDiagnosticsEnabled,
    });
  }

  Future<BassEngineInfo> initialize() async {
    _throwIfDisposed();
    final existing = _initialization;
    if (existing != null) return await existing;

    final pending = _initialize();
    _initialization = pending;
    try {
      return await pending;
    } catch (_) {
      if (identical(_initialization, pending)) _initialization = null;
      rethrow;
    }
  }

  Future<BassEngineInfo> _initialize() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final backend = WindowsBassBackend(
        onSnapshot: (snapshot) => _applyLocalState(snapshot),
      );
      final info = backend.initialize();
      if (_disposed) {
        backend.dispose();
        throw StateError('BassPlayer was disposed during startup');
      }
      _windowsBackend = backend;
      return info;
    }
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      throw UnsupportedError('BASS playback requires Android, iOS or Windows');
    }
    _eventSubscription ??= _events.receiveBroadcastStream().listen(
      _handleEvent,
      onError: _handleStreamError,
    );
    await _sendDiagnosticRecording();
    final raw = await _invokeMap('initialize');
    if (_disposed) throw StateError('BassPlayer was disposed during startup');
    return BassEngineInfo.fromMap(raw);
  }

  Future<Duration?> load(
    Uri source, {
    Map<String, String> headers = const {},
    String? formatHint,
    bool shortNetworkPrebuffer = false,
  }) async {
    final generation = ++_windowsLoadGeneration;
    await initialize();
    final windows = _windowsBackend;
    if (windows != null && generation != _windowsLoadGeneration) return null;
    _applyLocalState(
      _snapshot.copyWith(
        playing: false,
        processingState: BassProcessingState.loading,
        position: Duration.zero,
        bufferedPosition: Duration.zero,
        clearDuration: true,
      ),
    );
    if (windows != null) {
      final snap = await windows.load(source, headers: headers);
      return snap.duration;
    }
    final raw = await _invokeMap('load', {
      'uri': source.toString(),
      'headers': headers,
      'formatHint': formatHint,
      if (shortNetworkPrebuffer) 'shortNetworkPrebuffer': true,
    });
    _updateFromMap(raw, notifyPlayback: true);
    return _snapshot.duration;
  }

  /// Stop downloading a superseded Windows source while its replacement resolves.
  void cancelPendingWindowsLoad() {
    _windowsLoadGeneration++;
    _windowsBackend?.cancelPendingLoad();
  }

  Future<void> play() async {
    await initialize();
    if (_snapshot.processingState == BassProcessingState.completed) {
      _allowPositionRewindUntil =
          _clock.elapsed + const Duration(milliseconds: 800);
    }
    final windows = _windowsBackend;
    if (windows != null) {
      windows.play();
      return;
    }
    _updateFromMap(await _invokeMap('play'), notifyPlayback: true);
  }

  Future<void> pause() async {
    if (_initialization == null) return;
    final windows = _windowsBackend;
    if (windows != null) {
      windows.pause();
      return;
    }
    _updateFromMap(await _invokeMap('pause'), notifyPlayback: true);
  }

  Future<void> stop() async {
    _windowsLoadGeneration++;
    if (_initialization == null) return;
    final windows = _windowsBackend;
    if (windows != null) {
      windows.stop();
      return;
    }
    _updateFromMap(await _invokeMap('stop'), notifyPlayback: true);
  }

  Future<void> seek(Duration position) async {
    if (_initialization == null) return;
    _allowPositionRewindUntil =
        _clock.elapsed + const Duration(milliseconds: 800);
    final windows = _windowsBackend;
    if (windows != null) {
      await windows.seek(position);
      return;
    }
    _updateFromMap(
      await _invokeMap('seek', {'positionMs': position.inMilliseconds}),
      notifyPlayback: true,
    );
  }

  Future<void> setVolume(double volume) async {
    if (_initialization == null) return;
    final windows = _windowsBackend;
    if (windows != null) {
      windows.setVolume(volume);
      return;
    }
    await _invokeMap('setVolume', {'volume': volume.clamp(0.0, 1.0)});
  }

  Future<void> setEqualizer(BassEqualizerConfiguration configuration) async {
    _pendingEqualizer = configuration;
    if (_equalizerPumpRunning) return;
    _equalizerPumpRunning = true;
    Object? firstError;
    StackTrace? firstStackTrace;
    try {
      while (!_disposed) {
        final pending = _pendingEqualizer;
        _pendingEqualizer = null;
        if (pending == null) break;
        try {
          await initialize();
          if (_windowsBackend != null) continue;
          await _invokeMap('setEqualizer', pending.toMap());
        } catch (error, stackTrace) {
          firstError ??= error;
          firstStackTrace ??= stackTrace;
        }
      }
    } finally {
      _equalizerPumpRunning = false;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _windowsLoadGeneration++;
    _disposed = true;
    _positionTimer?.cancel();
    _positionTimer = null;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    if (_windowsBackend != null) {
      _windowsBackend!.dispose();
      _windowsBackend = null;
    } else if (_initialization != null) {
      try {
        await _methods.invokeMethod<void>('dispose');
      } on MissingPluginException {
        // A unit test or a shutting-down Flutter engine may have no Android
        // plugin attached. The Dart resources still need to be released.
      }
    }
    await _playbackController.close();
    await _positionController.close();
    await _durationController.close();
    await _errorController.close();
    await _networkController.close();
    await _grooveShiftController.close();
    await _diagnosticController.close();
  }

  Future<Map<Object?, Object?>> _invokeMap(
    String method, [
    Object? arguments,
  ]) async {
    if (_windowsBackend != null) return const {};
    try {
      final value = await _methods.invokeMethod<Object?>(method, arguments);
      if (value is Map<Object?, Object?>) return value;
      if (value is Map) return Map<Object?, Object?>.from(value);
      return const {};
    } on PlatformException catch (error) {
      throw BassPlayerException.fromPlatform(error);
    }
  }

  final _grooveShiftController =
      StreamController<Map<Object?, Object?>>.broadcast(sync: true);
  Stream<Map<Object?, Object?>> get grooveShiftStream =>
      _grooveShiftController.stream;
  Future<void> setGrooveShiftEnabled(bool enabled) async {
    if (!enabled && _initialization == null) return;
    await initialize();
    if (_windowsBackend != null) return;
    await _invokeMap('setGrooveShift', {'enabled': enabled});
  }

  Future<void> setGrooveShiftNext({String? id, Uri? uri}) async {
    if (_windowsBackend != null) return;
    await _invokeMap('setGrooveShiftNext', {'id': id, 'uri': uri?.toString()});
  }

  Future<void> confirmGrooveShift(String id) async {
    if (_windowsBackend != null) return;
    await _invokeMap('confirmGrooveShift', {'id': id});
  }

  Future<void> cancelGrooveShift() async {
    if (_initialization == null || _disposed || _windowsBackend != null) return;
    await _invokeMap('cancelGrooveShift');
  }

  void _handleEvent(Object? event) {
    if (_disposed || event is! Map) return;
    final map = Map<Object?, Object?>.from(event);
    if (map['event'] == 'diagnostic') {
      final record = map['record'];
      if (record is Map) {
        final enabled = record['scope'] == 'player-trace'
            ? _playbackDiagnosticsEnabled
            : _smartTransitionDiagnosticsEnabled;
        if (enabled) {
          _diagnosticController.add(Map<Object?, Object?>.from(record));
        }
      }
      return;
    }
    if (map['event'] == 'network') {
      _updateNetwork(
        available: _nativeFlag(map['available']),
        error: _networkError,
      );
      return;
    }
    _updateFromMap(map);
    if (map['event'] == 'groove-shift') _grooveShiftController.add(map);
    if (map['event'] == 'error') {
      _errorController.add(
        BassPlayerException(
          code: (map['errorCode'] as num?)?.toInt() ?? -1,
          message: map['errorMessage']?.toString() ?? 'unknown error',
          operation: map['operation']?.toString(),
        ),
      );
    }
  }

  void _handleStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    final exception = error is PlatformException
        ? BassPlayerException.fromPlatform(error)
        : BassPlayerException(code: -1, message: error.toString());
    _errorController.add(exception);
  }

  // The original iOS bridge boxed C comparison results as integers.
  static bool? _nativeFlag(Object? value) => switch (value) {
    bool flag => flag,
    1 => true,
    0 => false,
    _ => null,
  };

  void _updateNetwork({required bool? available, required String? error}) {
    final wasUsable = networkUsable;
    _networkAvailable = available ?? _networkAvailable;
    _networkError = error;
    if (wasUsable != networkUsable) _networkController.add(networkUsable);
  }

  void _updateFromMap(
    Map<Object?, Object?> map, {
    bool notifyPlayback = false,
  }) {
    if (_disposed || !map.containsKey('processingState')) return;
    _updateNetwork(
      available: _nativeFlag(map['networkAvailable']),
      error: map['networkError']?.toString(),
    );
    final processingState = _processingState(
      map['processingState']?.toString(),
    );
    var position = _duration(map['positionMs']) ?? Duration.zero;
    final reportedDuration = _duration(map['durationMs']);
    final previousDuration = _snapshot.duration;
    final source = map['sourceId']?.toString();
    final sequence = (map['snapshotSeq'] as num?)?.toInt();
    final changedSource = source != null && source != _lastNativeSource;
    final oldSequence =
        sequence != null &&
        _lastNativeSequence != null &&
        sequence < _lastNativeSequence!;
    final jump =
        (position - _interpolatedPosition()).inMilliseconds.abs() > 700;
    if (changedSource ||
        oldSequence ||
        jump ||
        map['event'] == 'groove-shift') {
      _trace(
        'dart_frame',
        {
          'event': map['event'],
          'phase': map['phase'],
          'transition': map['transitionId'],
          'seq': sequence,
          'previousSeq': _lastNativeSequence,
          'source': source,
          'previousSource': _lastNativeSource,
          'stale': oldSequence,
          'previousMs': _snapshot.position.inMilliseconds,
          'rawMs': position.inMilliseconds,
          'durationMs': reportedDuration?.inMilliseconds,
          'previousDurationMs': previousDuration?.inMilliseconds,
        },
        limited: map['event'] != 'groove-shift',
        smartTransition:
            map['event'] == 'groove-shift' ||
            (source?.startsWith('local-') ?? false),
      );
    }
    _lastNativeSource = source;
    _lastNativeSequence = sequence;
    // At EOF a mixer source can briefly expose its reset cursor after the
    // final PCM block has already been heard. Keep the UI clock at the end;
    // loading/seek paths still publish their explicit zero position.
    if ((processingState == BassProcessingState.ready ||
            processingState == BassProcessingState.completed) &&
        previousDuration != null &&
        reportedDuration == previousDuration &&
        _clock.elapsed > _allowPositionRewindUntil &&
        _snapshot.position >=
            previousDuration - const Duration(milliseconds: 1500) &&
        position <= const Duration(milliseconds: 1000)) {
      _trace(
        'dart_eof_guard',
        {
          'source': source,
          'seq': sequence,
          'rawMs': position.inMilliseconds,
          'publishedMs': previousDuration.inMilliseconds,
        },
        limited: true,
        smartTransition: source?.startsWith('local-') ?? false,
      );
      position = previousDuration;
    }
    final next = BassPlaybackSnapshot(
      playing: _nativeFlag(map['playing']) ?? false,
      processingState: processingState,
      position: position,
      bufferedPosition: _duration(map['bufferedPositionMs']) ?? Duration.zero,
      duration: reportedDuration,
    );
    _applySnapshot(next, notifyPlayback: notifyPlayback);
  }

  void _applyLocalState(BassPlaybackSnapshot next) {
    _applySnapshot(next, notifyPlayback: true);
  }

  void _applySnapshot(
    BassPlaybackSnapshot next, {
    required bool notifyPlayback,
  }) {
    final previous = _snapshot;
    _snapshot = next;
    _anchorPosition = next.position;
    _anchorElapsed = _clock.elapsed;
    _syncPositionTimer();
    _positionController.add(next.position);
    if (previous.duration != next.duration) {
      _durationController.add(next.duration);
    }
    if (notifyPlayback ||
        previous.playing != next.playing ||
        previous.processingState != next.processingState ||
        previous.duration != next.duration) {
      // MediaSession extrapolates position from updatePosition/updateTime.
      // Publishing every 100 ms can starve incoming system transport commands
      // on vendor Android builds, so native anchors only update the lyric/UI
      // clock unless playback state materially changed.
      _playbackController.add(next);
    }
  }

  void _publishInterpolatedPosition() {
    if (_disposed || !_snapshot.playing) return;
    if (_snapshot.processingState != BassProcessingState.ready) return;
    _positionController.add(_interpolatedPosition());
  }

  void _syncPositionTimer() {
    final shouldRun =
        !_disposed &&
        _snapshot.playing &&
        _snapshot.processingState == BassProcessingState.ready;
    if (shouldRun) {
      _positionTimer ??= Timer.periodic(
        const Duration(milliseconds: 40),
        (_) => _publishInterpolatedPosition(),
      );
    } else {
      _positionTimer?.cancel();
      _positionTimer = null;
    }
  }

  Duration _interpolatedPosition() {
    if (!_snapshot.playing ||
        _snapshot.processingState != BassProcessingState.ready) {
      return _anchorPosition;
    }
    var result = _anchorPosition + (_clock.elapsed - _anchorElapsed);
    final duration = _snapshot.duration;
    if (duration != null && result > duration) result = duration;
    return result.isNegative ? Duration.zero : result;
  }

  BassProcessingState _processingState(String? name) {
    for (final value in BassProcessingState.values) {
      if (value.name == name) return value;
    }
    return BassProcessingState.idle;
  }

  Duration? _duration(Object? milliseconds) {
    if (milliseconds is! num || milliseconds.toInt() < 0) return null;
    return Duration(milliseconds: milliseconds.toInt());
  }

  void _throwIfDisposed() {
    if (_disposed) throw StateError('BassPlayer has been disposed');
  }
}
