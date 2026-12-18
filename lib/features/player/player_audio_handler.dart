import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:bass_player/bass_player.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/models/enums.dart';
import '../../core/services/app_logger.dart';
import '../../core/services/log_category.dart';
import 'media_item_copy.dart';
import 'player_models.dart' show PlayerPlaybackMode;
import 'vivo_music_metadata.dart';
import 'vivo_queue_browser.dart';

typedef PlayerTransportCallback = Future<void> Function();
typedef PlayerQueueItemCallback = Future<void> Function(int index);
typedef PlayerRepeatModeCallback =
    Future<void> Function(AudioServiceRepeatMode mode);
typedef PlayerShuffleModeCallback =
    Future<void> Function(AudioServiceShuffleMode mode);
typedef PlayerVivoLoopModeCallback = Future<void> Function(int mode);

const playerAudioServiceConfig = AudioServiceConfig(
  androidNotificationChannelId: 'com.cyshine.music.channel.audio_playback',
  androidNotificationChannelName: '音乐播放',
  androidNotificationChannelDescription: '显示正在播放的歌曲和媒体控制',
  androidNotificationIcon: 'drawable/ic_stat_app',
  androidShowNotificationBadge: false,
  androidNotificationOngoing: false,
  // Keep the MediaSession and notification alive while a track is paused or
  // replaced. Restarting a foreground service from the lock screen is not
  // reliable across Android vendors and can leave stale system metadata.
  androidStopForegroundOnPause: false,
  notificationColor: Color(0xFF006A60),
  artDownscaleWidth: 512,
  artDownscaleHeight: 512,
);

/// Upper bound for a single [PlayerAudioHandler.load] attempt.
const playerLoadTimeout = Duration(seconds: 40);

/// Guards a hung native remote load. The native stream already fails over a
/// URL that gets no response within 8 seconds, then allows 10 more for reading
/// the file headers, which a weak network legitimately needs.
const playerRemoteLoadTimeout = Duration(seconds: 30);

class PlayerLoadTimeoutException implements Exception {
  const PlayerLoadTimeoutException(this.timeout);

  final Duration timeout;

  @override
  String toString() => '加载超时（${timeout.inSeconds} 秒），文件可能过大或音源响应过慢';
}

AudioSessionConfiguration playerAudioSessionConfiguration({
  required bool allowMixWithOthers,
}) {
  if (!allowMixWithOthers) {
    return const AudioSessionConfiguration.music();
  }
  return const AudioSessionConfiguration(
    avAudioSessionCategory: AVAudioSessionCategory.playback,
    avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.mixWithOthers,
    avAudioSessionMode: AVAudioSessionMode.defaultMode,
    androidAudioAttributes: AndroidAudioAttributes(
      contentType: AndroidAudioContentType.music,
      usage: AndroidAudioUsage.media,
    ),
    androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
  );
}

bool shouldActivatePlayerAudioSession({
  required bool allowMixWithOthers,
  required bool isAndroid,
}) => !allowMixWithOthers || !isAndroid;

Future<PlayerAudioHandler> initializePlayerAudioHandler({
  bool allowMixWithOthers = false,
}) async {
  final handler = await AudioService.init<PlayerAudioHandler>(
    builder: () => PlayerAudioHandler(allowMixWithOthers: allowMixWithOthers),
    config: playerAudioServiceConfig,
  );

  await handler.setAllowMixWithOthers(allowMixWithOthers);
  return handler;
}

class PlayerAudioHandler extends BaseAudioHandler with SeekHandler {
  PlayerAudioHandler({
    bool allowMixWithOthers = false,
    BassPlayer? player,
    Duration remoteLoadTimeout = playerRemoteLoadTimeout,
  }) : _player = player ?? BassPlayer(),
       _allowMixWithOthers = allowMixWithOthers,
       _remoteLoadTimeout = remoteLoadTimeout {
    _playbackSubscription = _player.playbackEventStream.listen(_broadcastState);
    _durationSubscription = _player.durationStream.listen(_updateDuration);
    _errorSubscription = _player.errorStream.listen((error) {
      _broadcastError(error, StackTrace.current);
    });
    _diagnosticSubscription = _player.diagnosticStream.listen((record) {
      final scope = record['scope'] == 'player-trace'
          ? 'player-trace'
          : 'groove-shift-trace';
      if (AppLogger.isRecordingScope(scope)) {
        unawaited(AppLogger.write(scope, jsonEncode(record)));
      }
    });
    AppLogger.recordingCategories.addListener(_syncDiagnosticRecording);
    _syncDiagnosticRecording();
    _broadcastState(_player.snapshot);
  }

  final BassPlayer _player;
  final Duration _remoteLoadTimeout;
  // Notification and home-widget updates often request the same byte buffer.
  // Weak keys share that work without retaining artwork from old tracks.
  final _artworkFiles = Expando<Future<Uri>>('player-artwork-files');
  final _networkArtworkFiles = <String, Future<Uri?>>{};
  bool _allowMixWithOthers;
  bool _audioSessionConfigured = false;
  bool _engineInitialized = false;
  BassEqualizerConfiguration? _pendingEqualizer;
  StreamSubscription<BassPlaybackSnapshot>? _playbackSubscription;
  StreamSubscription<Map<Object?, Object?>>? _diagnosticSubscription;
  StreamSubscription<Duration?>? _durationSubscription;
  StreamSubscription<BassPlayerException>? _errorSubscription;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;
  bool _resumeAfterInterruption = false;
  bool _ducked = false;
  double _volume = 1.0;
  double get _effectiveVolume => _ducked ? _volume * 0.2 : _volume;
  int _pauseGeneration = 0;

  Duration _loadTimeoutFor(Uri sourceUri) {
    return switch (sourceUri.scheme.toLowerCase()) {
      'http' || 'https' || 'ftp' => _remoteLoadTimeout,
      _ => playerLoadTimeout,
    };
  }

  void _syncDiagnosticRecording() {
    unawaited(
      _player
          .setDiagnosticRecording(
            playback: AppLogger.isRecording(AppLogCategory.playback),
            smartTransition: AppLogger.isRecording(
              AppLogCategory.smartTransition,
            ),
          )
          .catchError((Object error) {
            return AppLogger.write(
              'player-engine',
              'diagnostic settings failed: $error',
            );
          }),
    );
  }

  Object? _callbackOwner;
  PlayerTransportCallback? _onPrevious;
  PlayerTransportCallback? _onNext;
  PlayerQueueItemCallback? _onQueueItem;
  PlayerRepeatModeCallback? _onRepeatMode;
  PlayerShuffleModeCallback? _onShuffleMode;
  PlayerVivoLoopModeCallback? _onVivoLoopMode;
  int? _queueIndex;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.all;
  AudioServiceShuffleMode _shuffleMode = AudioServiceShuffleMode.none;
  MediaItem? _currentMediaItem;
  MediaItem? _mediaItemBeforeTransition;
  int? _queueIndexBeforeTransition;
  bool _trackTransitionActive = false;
  PlayerTransportCallback? _retryAfterSourceFailure;
  // BASS owns one stream at a time. A load can outlive its Dart timeout, so
  // keep a generation to prevent an old timeout from stopping a newer load.
  int _loadGeneration = 0;

  Stream<Map<Object?, Object?>> get grooveShiftStream =>
      _player.grooveShiftStream;
  Future<void> setGrooveShiftEnabled(bool enabled) =>
      _player.setGrooveShiftEnabled(enabled);
  Future<void> setGrooveShiftNext({String? id, Uri? uri}) =>
      _player.setGrooveShiftNext(id: id, uri: uri);
  Future<void> confirmGrooveShift(String id) => _player.confirmGrooveShift(id);
  Future<void> cancelGrooveShift() => _player.cancelGrooveShift();

  void adoptGrooveShiftTrack(MediaItem item, int index) {
    ++_loadGeneration;
    _queueIndex = index;
    _trackTransitionActive = false;
    _clearTransitionSnapshot();
    _publishMediaItem(item);
  }

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<BassPlaybackSnapshot> get playerStateStream =>
      _player.playbackEventStream;
  Stream<BassPlayerException> get errorStream => _player.errorStream;

  /// Emits whenever [hasNetworkTrouble] flips.
  Stream<bool> get networkUsableStream => _player.networkUsableStream;
  MediaItem? get currentMediaItem => _currentMediaItem;

  /// The system has no network, so any remote request would fail.
  bool get isOffline => _player.networkAvailable == false;

  /// Offline, or the active stream cannot reach its server. Buffering is then
  /// no fault of the source, and the stream resumes once the network returns.
  bool get hasNetworkTrouble => !_player.networkUsable;

  Duration get position => _player.position;
  Duration? get duration => _player.duration;
  bool get hasPendingSourceRetry => _retryAfterSourceFailure != null;
  bool get playing => !hasPendingSourceRetry && _player.playing;
  BassProcessingState get processingState => hasPendingSourceRetry
      ? BassProcessingState.ready
      : _player.processingState;

  Duration? _spectrumFrame;
  BassAudioSpectrum? _frameSpectrum;

  /// The vinyl and the bottom strip share one FFT read on a given tick.
  BassAudioSpectrum? sampleAudioSpectrum() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase != SchedulerPhase.transientCallbacks) {
      return _player.sampleSpectrum();
    }
    final frame = scheduler.currentFrameTimeStamp;
    if (_spectrumFrame != frame) {
      _spectrumFrame = frame;
      _frameSpectrum = _player.sampleSpectrum();
    }
    return _frameSpectrum;
  }

  Future<void> initializeEngine() async {
    final info = await _player.initialize();
    _engineInitialized = true;
    // The desktop volume may have been restored before BASS had a backend.
    if (_effectiveVolume != 1.0) await _player.setVolume(_effectiveVolume);
    final pendingEqualizer = _pendingEqualizer;
    _pendingEqualizer = null;
    if (pendingEqualizer != null) {
      await _player.setEqualizer(pendingEqualizer);
    }
    await AppLogger.write(
      'player-engine',
      'BASS ${info.version}; BASS_FX ${info.fxVersion}; '
          'plugins=${info.plugins.entries.map((entry) => '${entry.key}:${entry.value}').join(',')}',
    );
  }

  Future<void> setAllowMixWithOthers(bool value) async {
    unawaited(
      AppLogger.write('audio-session', 'configure allowMixWithOthers=$value'),
    );
    _allowMixWithOthers = value;
    final session = await AudioSession.instance;
    _bindAudioSessionEvents(session);
    await session.configure(
      playerAudioSessionConfiguration(allowMixWithOthers: value),
    );
    _audioSessionConfigured = true;

    if (Platform.isAndroid && value) {
      // Release focus acquired under the normal mode so another app can
      // resume immediately while this player keeps rendering audio.
      await session.setActive(false);
    } else if (_player.playing) {
      await session.setActive(true);
    }
  }

  void _bindAudioSessionEvents(AudioSession session) {
    _interruptionSubscription ??= session.interruptionEventStream.listen(
      (event) => unawaited(handleAudioInterruption(event)),
    );
    _becomingNoisySubscription ??= session.becomingNoisyEventStream.listen(
      (_) => unawaited(_pausePlayer(reason: 'becoming_noisy')),
    );
  }

  @visibleForTesting
  Future<void> handleAudioInterruption(AudioInterruptionEvent event) async {
    unawaited(
      AppLogger.write(
        'audio-session',
        'interruption begin=${event.begin} type=${event.type.name} '
            'playing=${_player.playing} allowMixWithOthers=$_allowMixWithOthers '
            'resumeAfterInterruption=$_resumeAfterInterruption',
      ),
    );
    if (event.type == AudioInterruptionType.duck) {
      _ducked = event.begin;
      await _player.setVolume(_effectiveVolume);
      return;
    }
    if (event.begin) {
      _resumeAfterInterruption = _player.playing;
      if (_resumeAfterInterruption) {
        await _pausePlayer(
          preserveInterruptionResume: true,
          reason: 'audio_interruption_${event.type.name}',
        );
      }
      return;
    }
    if (!_resumeAfterInterruption) return;
    final pauseGeneration = _pauseGeneration;
    _resumeAfterInterruption = false;
    if (_ducked) {
      _ducked = false;
      await _player.setVolume(_volume);
    }
    if (pauseGeneration != _pauseGeneration) return;
    await play();
  }

  Future<void> setVolume(double volume) {
    _volume = volume.clamp(0.0, 1.0);
    return _player.setVolume(_effectiveVolume);
  }

  void bindTransportCallbacks({
    required Object owner,
    required PlayerTransportCallback onPrevious,
    required PlayerTransportCallback onNext,
    required PlayerQueueItemCallback onQueueItem,
    required PlayerRepeatModeCallback onRepeatMode,
    required PlayerShuffleModeCallback onShuffleMode,
    PlayerVivoLoopModeCallback? onVivoLoopMode,
  }) {
    _callbackOwner = owner;
    _onPrevious = onPrevious;
    _onNext = onNext;
    _onQueueItem = onQueueItem;
    _onRepeatMode = onRepeatMode;
    _onShuffleMode = onShuffleMode;
    _onVivoLoopMode = onVivoLoopMode;
    _broadcastState(_player.snapshot);
  }

  void unbindTransportCallbacks(Object owner) {
    if (!identical(_callbackOwner, owner)) return;
    _callbackOwner = null;
    _onPrevious = null;
    _onNext = null;
    _onQueueItem = null;
    _onRepeatMode = null;
    _onShuffleMode = null;
    _onVivoLoopMode = null;
  }

  Future<void> beginTrackTransition({
    required MediaItem item,
    int? queueIndex,
  }) async {
    _loadGeneration++;
    _player.cancelPendingWindowsLoad();
    _retryAfterSourceFailure = null;
    if (!_trackTransitionActive) {
      _mediaItemBeforeTransition = _currentMediaItem;
      _queueIndexBeforeTransition = _queueIndex;
    }
    _trackTransitionActive = true;
    _queueIndex = queueIndex;
    _publishMediaItem(item);
    _broadcastState(_player.snapshot);
    if (_player.playing) {
      _logTransport('pause', reason: 'track_transition');
      await _player.pause();
    }
  }

  void failTrackTransition(Object error) {
    if (!_trackTransitionActive) return;
    final previousItem = _mediaItemBeforeTransition;
    _queueIndex = _queueIndexBeforeTransition;
    if (previousItem != null) {
      _publishMediaItem(previousItem);
    }
    _trackTransitionActive = false;
    _clearTransitionSnapshot();
    final restoredState = _transformEvent(_player.snapshot);
    playbackState.add(
      restoredState.copyWith(
        processingState:
            restoredState.processingState == AudioProcessingState.idle
            ? AudioProcessingState.error
            : restoredState.processingState,
        playing: false,
        errorCode: 1,
        errorMessage: error.toString(),
      ),
    );
  }

  void pauseAfterSourceFailure({
    required MediaItem item,
    required PlayerTransportCallback onRetry,
    int? queueIndex,
  }) {
    _retryAfterSourceFailure = onRetry;
    _trackTransitionActive = false;
    _clearTransitionSnapshot();
    _queueIndex = queueIndex;
    _publishMediaItem(item);
    _broadcastState(_player.snapshot);
  }

  Future<void> Function()? _streamRelease;

  Future<Duration?> load({
    required MediaItem item,
    required Uri sourceUri,
    int? queueIndex,
    Future<void> Function()? release,
  }) async {
    final loadGeneration = ++_loadGeneration;
    final previousRelease = _streamRelease;
    _streamRelease = release;
    _retryAfterSourceFailure = null;
    _queueIndex = queueIndex;
    _publishMediaItem(item);
    final Duration? resolvedDuration;
    try {
      resolvedDuration = await _loadSourceBounded(
        sourceUri,
        formatHint: item.extras?['quality']?.toString(),
        shortNetworkPrebuffer:
            item.extras?['source'] == MusicSource.am.label &&
            sourceUri.scheme == 'http' &&
            sourceUri.host == InternetAddress.loopbackIPv4.address,
        loadGeneration: loadGeneration,
      );
    } catch (_) {
      await release?.call();
      if (loadGeneration == _loadGeneration) _streamRelease = null;
      rethrow;
    } finally {
      await previousRelease?.call();
    }
    if (loadGeneration != _loadGeneration) return resolvedDuration;
    _trackTransitionActive = false;
    _clearTransitionSnapshot();
    _updateDuration(resolvedDuration);
    _broadcastState(_player.snapshot);
    return resolvedDuration;
  }

  Future<Duration?> _loadSourceBounded(
    Uri sourceUri, {
    String? formatHint,
    required bool shortNetworkPrebuffer,
    required int loadGeneration,
  }) async {
    if (!_engineInitialized) await initializeEngine();
    // A newer transition may have started while the BASS engine was
    // initializing. Do not let this stale request become the active stream.
    if (loadGeneration != _loadGeneration) return null;
    final stopwatch = Stopwatch()..start();
    final timeout = _loadTimeoutFor(sourceUri);
    unawaited(
      AppLogger.write(
        'player-load',
        'START scheme=${sourceUri.scheme} host=${sourceUri.host} '
            'format=${formatHint ?? 'unknown'}',
      ),
    );
    final loading = _player.load(
      sourceUri,
      formatHint: formatHint,
      shortNetworkPrebuffer: shortNetworkPrebuffer,
    );
    try {
      final resolvedDuration = await loading.timeout(timeout);
      stopwatch.stop();
      unawaited(
        AppLogger.write(
          'player-load',
          'OK scheme=${sourceUri.scheme} host=${sourceUri.host} '
              'format=${formatHint ?? 'unknown'} '
              'elapsed=${stopwatch.elapsedMilliseconds}ms '
              'duration=${resolvedDuration?.inMilliseconds ?? -1}ms',
        ),
      );
      return resolvedDuration;
    } on TimeoutException {
      stopwatch.stop();
      unawaited(loading.then((_) {}, onError: (Object _) {}));
      if (loadGeneration == _loadGeneration) {
        try {
          await _player.stop();
        } catch (_) {
          // Best effort: the load already failed, keep the original reason.
        }
      }
      await AppLogger.write(
        'player-load',
        'TIMEOUT scheme=${sourceUri.scheme} host=${sourceUri.host} '
            'format=${formatHint ?? 'unknown'} '
            'after=${stopwatch.elapsedMilliseconds}ms',
      );
      throw PlayerLoadTimeoutException(timeout);
    } catch (error) {
      stopwatch.stop();
      await AppLogger.write(
        'player-load',
        'FAIL scheme=${sourceUri.scheme} host=${sourceUri.host} '
            'format=${formatHint ?? 'unknown'} '
            'elapsed=${stopwatch.elapsedMilliseconds}ms: $error',
      );
      rethrow;
    }
  }

  void updateMediaMetadata(MediaItem item) {
    final resolvedDuration = item.duration ?? _player.duration;
    final resolved = resolvedDuration == null
        ? item
        : preserveMediaItemArtHeaders(
            item,
            item.copyWith(duration: resolvedDuration),
          );
    _publishMediaItem(resolved);
  }

  MediaItem _withVivoPlaybackMode(MediaItem item) {
    final mode = _shuffleMode != AudioServiceShuffleMode.none
        ? PlayerPlaybackMode.shuffle
        : _repeatMode == AudioServiceRepeatMode.one
        ? PlayerPlaybackMode.repeatOne
        : PlayerPlaybackMode.sequence;
    final loopMode = VivoMusicMetadata.loopModeFor(mode);
    if (item.extras?[VivoMusicMetadata.supportEventsKey] ==
            VivoMusicMetadata.supportEvents &&
        item.extras?[VivoMusicMetadata.loopModeKey] == loopMode) {
      return item;
    }
    return preserveMediaItemArtHeaders(
      item,
      item.copyWith(
        extras: {
          ...?item.extras,
          VivoMusicMetadata.supportEventsKey: VivoMusicMetadata.supportEvents,
          VivoMusicMetadata.loopModeKey: loopMode,
        },
      ),
    );
  }

  void _publishMediaItem(MediaItem item) {
    _currentMediaItem = _withVivoPlaybackMode(item);
    mediaItem.add(_currentMediaItem);
  }

  void publishQueue(List<MediaItem> items, {int? currentIndex}) {
    _queueIndex = currentIndex;
    queue.add(List<MediaItem>.unmodifiable(items.map(_withVivoPlaybackMode)));
    _broadcastState(_player.snapshot);
  }

  void updateQueueIndex(int? index) {
    if (_queueIndex == index) return;
    _queueIndex = index;
    _broadcastState(_player.snapshot);
  }

  void updatePlaybackModes({
    required AudioServiceRepeatMode repeatMode,
    required AudioServiceShuffleMode shuffleMode,
  }) {
    _repeatMode = repeatMode;
    _shuffleMode = shuffleMode;
    final item = _currentMediaItem;
    if (item != null) _publishMediaItem(item);
    _broadcastState(_player.snapshot);
  }

  Future<Uri?> cacheArtwork(Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return null;
    final cached = _artworkFiles[bytes];
    if (cached != null) return cached;
    final pending = _cacheArtwork(bytes);
    _artworkFiles[bytes] = pending;
    try {
      return await pending;
    } catch (_) {
      _artworkFiles[bytes] = null;
      rethrow;
    }
  }

  Future<Uri> _cacheArtwork(Uint8List bytes) async {
    final cacheRoot = await getTemporaryDirectory();
    final digest = await compute(
      _artworkDigest,
      bytes,
      debugLabel: 'player-artwork-hash',
    );
    final artDirectory = Directory(
      '${cacheRoot.path}${Platform.pathSeparator}media_art',
    );
    if (!await artDirectory.exists()) {
      await artDirectory.create(recursive: true);
    }
    final extension = _artworkExtension(bytes);
    final file = File(
      '${artDirectory.path}${Platform.pathSeparator}'
      '$digest.$extension',
    );
    if (!await file.exists()) {
      await file.writeAsBytes(bytes, flush: true);
    }
    return file.uri;
  }

  /// Downloads a remote cover once and returns a local file URI so the media
  /// session can expose a real artwork bitmap to SystemUI consumers.
  Future<Uri?> cacheNetworkArtwork(String? url) async {
    final value = url?.trim();
    if (value == null || value.isEmpty) return null;
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      return null;
    }
    final cached = _networkArtworkFiles[value];
    if (cached != null) return cached;
    final pending = _cacheNetworkArtwork(value);
    _networkArtworkFiles[value] = pending;
    try {
      return await pending;
    } catch (_) {
      _networkArtworkFiles.remove(value);
      return null;
    }
  }

  Future<Uri?> _cacheNetworkArtwork(String url) async {
    final cacheRoot = await getTemporaryDirectory();
    final digest = sha256.convert(utf8.encode(url)).toString();
    final artDirectory = Directory(
      '${cacheRoot.path}${Platform.pathSeparator}media_art',
    );
    if (!await artDirectory.exists()) {
      await artDirectory.create(recursive: true);
    }
    final file = File(
      '${artDirectory.path}${Platform.pathSeparator}net_$digest.img',
    );
    if (await file.exists() && await file.length() > 0) return file.uri;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      final response = await request
          .close()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != HttpStatus.ok) return null;
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        bytes.addAll(chunk);
        if (bytes.length > 4 * 1024 * 1024) return null;
      }
      if (bytes.isEmpty) return null;
      await file.writeAsBytes(bytes, flush: true);
      return file.uri;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> play() async {
    if (_trackTransitionActive) return;
    final retry = _retryAfterSourceFailure;
    if (retry != null) {
      await retry();
      return;
    }
    final pauseGeneration = _pauseGeneration;
    _logTransport('play');
    if (_player.processingState == BassProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    if (!_audioSessionConfigured) {
      await setAllowMixWithOthers(_allowMixWithOthers);
    }
    if (shouldActivatePlayerAudioSession(
      allowMixWithOthers: _allowMixWithOthers,
      isAndroid: Platform.isAndroid,
    )) {
      final session = await AudioSession.instance;
      final granted = await session.setActive(true);
      unawaited(AppLogger.write('audio-session', 'activate granted=$granted'));
      if (!granted) return;
    }
    if (pauseGeneration != _pauseGeneration) return;
    await _player.play();
  }

  @override
  Future<void> pause() => _pausePlayer();

  Future<void> _pausePlayer({
    bool preserveInterruptionResume = false,
    String reason = 'transport_callback',
  }) {
    _pauseGeneration++;
    if (!preserveInterruptionResume) _resumeAfterInterruption = false;
    _logTransport('pause', reason: reason);
    return _player.pause();
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    unawaited(AppLogger.write('player-control', 'media_button=${button.name}'));
    switch (button) {
      case MediaButton.media:
        if (playing) {
          await _pausePlayer(reason: 'media_button');
        } else {
          await play();
        }
        return;
      case MediaButton.next:
        await skipToNext();
        return;
      case MediaButton.previous:
        await skipToPrevious();
        return;
    }
  }

  @override
  Future<void> seek(Duration position) {
    if (_trackTransitionActive || hasPendingSourceRetry) {
      return Future<void>.value();
    }
    _logTransport('seek', target: position);
    return _player.seek(position);
  }

  Future<void> setEqualizer(BassEqualizerConfiguration configuration) async {
    if (!_engineInitialized) {
      _pendingEqualizer = configuration;
      return;
    }
    await _player.setEqualizer(configuration);
  }

  @override
  Future<void> skipToPrevious() async {
    await _onPrevious?.call();
  }

  @override
  Future<void> skipToNext() async {
    await _onNext?.call();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    await _onQueueItem?.call(index);
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (parentMediaId != VivoMusicMetadata.currentListId) {
      return super.getChildren(parentMediaId, options);
    }
    return VivoQueueBrowser.page(
      VivoQueueBrowser.snapshot(
        queue: queue.value,
        current: _currentMediaItem,
        currentIndex: _queueIndex,
      ),
      options,
    );
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    if (mediaId == VivoQueueBrowser.emptyItemId) return;
    // Resolve against the live queue, including the local-to-online fallback
    // ID of its active row. Old pages must not dispatch a now-unrelated index.
    final index = queue.value.indexWhere((item) => item.id == mediaId);
    if (index >= 0) {
      await skipToQueueItem(index);
    } else if (_currentMediaItem?.id == mediaId) {
      final currentIndex = _queueIndex;
      if (currentIndex != null &&
          currentIndex >= 0 &&
          currentIndex < queue.value.length) {
        await skipToQueueItem(currentIndex);
      } else {
        await play();
      }
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _repeatMode = repeatMode;
    _broadcastState(_player.snapshot);
    await _onRepeatMode?.call(repeatMode);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _shuffleMode = shuffleMode;
    _broadcastState(_player.snapshot);
    await _onShuffleMode?.call(shuffleMode);
  }

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name != VivoMusicMetadata.playModeAction) {
      return super.customAction(name, extras);
    }
    final value = extras?[VivoMusicMetadata.loopModeKey];
    if (value is! num || (value != 1 && value != 2 && value != 3)) return null;
    final mode = value.toInt();
    _logTransport('vivo_play_mode_$mode');
    await _onVivoLoopMode?.call(mode);
    return null;
  }

  Future<void> clearCurrentTrack() {
    _loadGeneration++;
    _pauseGeneration++;
    _resumeAfterInterruption = false;
    _trackTransitionActive = false;
    _clearTransitionSnapshot();
    _currentMediaItem = null;
    _queueIndex = null;
    mediaItem.add(null);
    return stop();
  }

  @override
  Future<void> stop() async {
    final loadGeneration = _loadGeneration;
    final release = _streamRelease;
    _streamRelease = null;
    _retryAfterSourceFailure = null;
    _logTransport('stop');
    try {
      await _player.stop();
    } finally {
      await release?.call();
    }
    if (loadGeneration != _loadGeneration) return;
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    _logTransport('task_removed');
    await super.onTaskRemoved();
    await AppLogger.flush();
  }

  @override
  Future<void> onNotificationDeleted() async {
    _logTransport('notification_deleted');
    await super.onNotificationDeleted();
    await AppLogger.flush();
  }

  Future<void> disposeHandler() async {
    AppLogger.recordingCategories.removeListener(_syncDiagnosticRecording);
    await _playbackSubscription?.cancel();
    await _diagnosticSubscription?.cancel();
    await _durationSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _interruptionSubscription?.cancel();
    await _becomingNoisySubscription?.cancel();
    await _player.dispose();
    await _streamRelease?.call();
    _streamRelease = null;
  }

  void _clearTransitionSnapshot() {
    _mediaItemBeforeTransition = null;
    _queueIndexBeforeTransition = null;
  }

  void _updateDuration(Duration? duration) {
    if (duration == null) return;
    final item = _currentMediaItem;
    if (item == null || item.duration == duration) return;
    _publishMediaItem(
      preserveMediaItemArtHeaders(item, item.copyWith(duration: duration)),
    );
  }

  void _broadcastError(Object error, StackTrace stackTrace) {
    unawaited(
      AppLogger.write(
        'player-error',
        'engine_error state=${_player.processingState.name} '
            'playing=${_player.playing} positionMs=${_player.position.inMilliseconds} '
            'bufferedMs=${_player.bufferedPosition.inMilliseconds} '
            'error=$error',
      ),
    );
    if (hasPendingSourceRetry) {
      _broadcastState(_player.snapshot);
      return;
    }
    if (_trackTransitionActive) {
      playbackState.add(_transitionState(_player.snapshot));
      return;
    }
    playbackState.add(
      _transformEvent(_player.snapshot).copyWith(
        processingState: AudioProcessingState.error,
        errorCode: 1,
        errorMessage: error.toString(),
      ),
    );
  }

  void _broadcastState(BassPlaybackSnapshot event) {
    playbackState.add(
      _trackTransitionActive ? _transitionState(event) : _transformEvent(event),
    );
  }

  PlaybackState _transitionState(BassPlaybackSnapshot event) {
    return _transformEvent(event).copyWith(
      processingState: AudioProcessingState.loading,
      playing: false,
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      queueIndex: _queueIndex,
    );
  }

  PlaybackState _transformEvent(BassPlaybackSnapshot event) {
    final hasItem = _currentMediaItem != null;
    final controls = hasItem
        ? <MediaControl>[
            MediaControl.skipToPrevious,
            if (playing) MediaControl.pause else MediaControl.play,
            MediaControl.skipToNext,
          ]
        : const <MediaControl>[];
    return PlaybackState(
      controls: controls,
      androidCompactActionIndices: hasItem ? const [0, 1, 2] : null,
      systemActions: hasItem
          ? const {
              MediaAction.seek,
              MediaAction.seekForward,
              MediaAction.seekBackward,
              MediaAction.setRepeatMode,
              MediaAction.setShuffleMode,
            }
          : const {},
      processingState: switch (processingState) {
        BassProcessingState.idle => AudioProcessingState.idle,
        BassProcessingState.loading => AudioProcessingState.loading,
        BassProcessingState.buffering => AudioProcessingState.buffering,
        BassProcessingState.ready => AudioProcessingState.ready,
        BassProcessingState.completed => AudioProcessingState.completed,
        BassProcessingState.error => AudioProcessingState.error,
      },
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _queueIndex,
      repeatMode: _repeatMode,
      shuffleMode: _shuffleMode,
    );
  }

  void _logTransport(String action, {Duration? target, String? reason}) {
    final extras = _currentMediaItem?.extras;
    final kind = extras?['trackKind']?.toString() ?? 'none';
    final source = extras?['source']?.toString() ?? 'none';
    final quality = extras?['quality']?.toString() ?? 'none';
    unawaited(
      AppLogger.write(
        'player-transport',
        'action=$action state=${_player.processingState.name} '
            'reason=${reason ?? 'transport_callback'} '
            'lifecycle=${WidgetsBinding.instance.lifecycleState?.name ?? 'unknown'} '
            'playing=${_player.playing} positionMs=${_player.position.inMilliseconds} '
            'targetMs=${target?.inMilliseconds ?? -1} '
            'kind=$kind source=$source quality=$quality',
      ),
    );
  }

  String _artworkExtension(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    return 'jpg';
  }
}

final playerAudioHandlerProvider = Provider<PlayerAudioHandler>((ref) {
  throw StateError('playerAudioHandlerProvider must be overridden at startup');
});

String _artworkDigest(Uint8List bytes) => sha256.convert(bytes).toString();
