import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart'
    show AudioServiceRepeatMode, AudioServiceShuffleMode, MediaItem;
import 'package:bass_player/bass_player.dart'
    show BassPlaybackSnapshot, BassPlayerException, BassProcessingState;
import 'package:flutter/foundation.dart'
    show compute, defaultTargetPlatform, TargetPlatform, visibleForTesting;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/music_api.dart';
import '../../core/models/enums.dart';
import '../../core/models/lyric_info.dart';
import '../../core/models/music_info.dart';
import '../../core/music_sources/music_url_resolver.dart';
import '../../core/services/app_logger.dart';
import '../../core/services/embedded_artwork_cache.dart';
import '../../core/services/local_audio_source.dart';
import '../../core/services/m4a_frame_guard.dart';
import '../../core/services/storage_location.dart';
import '../../core/services/tagger.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/cover_image_source.dart';
import '../downloads/download_history_store.dart';
import '../equalizer/equalizer_store.dart';
import '../history/playback_history_store.dart';
import 'bluetooth_lyric_metadata.dart';
import 'lyric_parser.dart';
import 'media_item_copy.dart';
import 'next_track_preloader.dart';
import 'player_audio_handler.dart';
import 'player_models.dart';
import 'player_session_snapshot.dart';
import 'player_session_store.dart';
import 'vivo_music_metadata.dart';

export 'player_models.dart';

part 'player_controller_queue.dart';
part 'player_controller_metadata.dart';
part 'player_controller_session.dart';
part 'player_controller_groove_shift.dart';
part 'player_controller_remote_playback.dart';
part 'player_controller_transport.dart';

PlayerProcessingState _mapProcessingState(BassProcessingState value) =>
    switch (value) {
      BassProcessingState.idle => PlayerProcessingState.idle,
      BassProcessingState.loading => PlayerProcessingState.loading,
      BassProcessingState.buffering => PlayerProcessingState.buffering,
      BassProcessingState.ready => PlayerProcessingState.ready,
      BassProcessingState.completed => PlayerProcessingState.completed,
      BassProcessingState.error => PlayerProcessingState.idle,
    };

const _lyricLoadTimeout = Duration(seconds: 8);
const _embeddedTagReadTimeout = Duration(seconds: 8);
const _positionCheckpointInterval = Duration(seconds: 2);
const _stalledPlaybackRecoveryDelay = Duration(seconds: 12);
const _stallProgressResetThreshold = Duration(seconds: 1);
const _maxConsecutiveSourceFailureSkips = 10;
const _networkStallPauseDelay = Duration(minutes: 5);
const _networkRetryInterval = Duration(seconds: 15);
const _networkRetryLimit = Duration(minutes: 10);
const _bassErrorDriver = 3;
const _bassErrorStart = 9;
const _bassErrorReinit = 11;
const _bassErrorDevice = 23;
const _bassErrorNoNetwork = 32;
const _bassErrorTimeout = 40;

final playbackStallRecoveryDelayProvider = Provider<Duration>(
  (_) => _stalledPlaybackRecoveryDelay,
);

/// How long a stream may stay stalled by network trouble before pausing, which
/// stops it holding a wake lock for a network that may not return for hours.
final playbackNetworkStallPauseDelayProvider = Provider<Duration>(
  (_) => _networkStallPauseDelay,
);

final playbackNetworkRetryIntervalProvider = Provider<Duration>(
  (_) => _networkRetryInterval,
);

final _networkFailurePattern = RegExp(
  r'failed host lookup|socketexception|connection (errored|error|refused|reset|'
  r'closed|abort|timed out|timeout)|network is unreachable|no route to host|'
  r'no address associated|software caused connection abort|timed out|timeout|'
  r'超时|网络|无法连接',
  caseSensitive: false,
);

final _audioOutputFailurePattern = RegExp(
  r'audio output could not start|output device failed|bass play error 9|'
  r'bass play error 23|bass play error 3',
  caseSensitive: false,
);

/// Whether [error] means the network failed rather than this song or source.
/// Skipping cannot help then: the next song needs the same network.
@visibleForTesting
bool isNetworkFailure(Object error) {
  if (error is MusicSourceFallbackException) {
    return error.failures.isNotEmpty &&
        error.failures.every((failure) => isNetworkFailure(failure.error));
  }
  if (error is BassPlayerException &&
      (error.code == _bassErrorNoNetwork || error.code == _bassErrorTimeout)) {
    return true;
  }
  return _networkFailurePattern.hasMatch(error.toString());
}

/// Whether [error] means the audio hardware / output device failed rather
/// than this song or source. Skipping songs cannot fix an output device.
@visibleForTesting
bool isAudioOutputFailure(Object error) {
  if (error is BassPlayerException &&
      (error.code == _bassErrorStart ||
          error.code == _bassErrorDevice ||
          error.code == _bassErrorDriver ||
          error.code == _bassErrorReinit)) {
    return true;
  }
  return _audioOutputFailurePattern.hasMatch(error.toString());
}

class PlayerController extends StateNotifier<PlayerState>
    with WidgetsBindingObserver {
  PlayerController(this._ref)
    : _audioHandler = _ref.read(playerAudioHandlerProvider),
      _sessionStore = _ref.read(playerSessionStoreProvider),
      _stallRecoveryDelay = _ref.read(playbackStallRecoveryDelayProvider),
      _networkStallPauseAfter = _ref.read(
        playbackNetworkStallPauseDelayProvider,
      ),
      _networkRetryDelay = _ref.read(playbackNetworkRetryIntervalProvider),
      super(const PlayerState()) {
    _audioHandler.bindTransportCallbacks(
      owner: this,
      onPrevious: playPrevious,
      onNext: playNext,
      onQueueItem: playQueueItem,
      onRepeatMode: _handleSystemRepeatMode,
      onShuffleMode: _handleSystemShuffleMode,
      onVivoLoopMode: _handleVivoLoopMode,
    );
    _subscriptions = [
      _audioHandler.positionStream.listen((position) {
        if (!mounted || _transportSuppressionToken != null) return;
        state = state.copyWith(position: position);
        _recordPlaybackProgress(position);
        _syncBluetoothMetadata();
        _schedulePositionCheckpoint();
        _scheduleGrooveShift();
        _scheduleNextTrack();
      }),
      _audioHandler.durationStream.listen((duration) {
        if (!mounted || _transportSuppressionToken != null) return;
        state = state.copyWith(duration: duration ?? Duration.zero);
        _schedulePositionCheckpoint();
      }),
      _audioHandler.playerStateStream.listen((playerState) {
        if (!mounted || _transportSuppressionToken != null) return;
        if (_audioHandler.hasPendingSourceRetry) return;
        final wasPlaying = state.playing;
        if (playerState.playing) _resumeWhenNetworkUsable = false;
        if (!wasPlaying &&
            playerState.playing &&
            playerState.processingState != BassProcessingState.completed) {
          _completionHandledForTrackId = null;
          _pausedBySleepTimer = false;
        }
        state = state.copyWith(
          playing: playerState.playing,
          processingState: _mapProcessingState(playerState.processingState),
        );
        if (!wasPlaying &&
            playerState.playing &&
            playerState.processingState != BassProcessingState.completed) {
          _recordCurrentTrackToHistory();
        }
        _syncBluetoothMetadata();
        if ((wasPlaying && !playerState.playing) ||
            playerState.processingState == BassProcessingState.completed) {
          _persistPositionCheckpoint();
        }
        if (playerState.processingState == BassProcessingState.completed) {
          _autoAdvanceAfterCompletion();
        }
        _logPlaybackState(playerState);
        _updateStallRecovery(playerState);
      }),
      _audioHandler.errorStream.listen(_handlePlaybackError),
      _audioHandler.networkUsableStream.listen(_handleNetworkUsable),
      _audioHandler.grooveShiftStream.listen(_handleGrooveShift),
    ];
    _ref.listen<AppSettings>(settingsProvider, (previous, next) {
      if (previous?.grooveShiftEnabled != next.grooveShiftEnabled) {
        unawaited(_configureGrooveShift(next.grooveShiftEnabled));
      }
      if (previous?.allowMixWithOthers != next.allowMixWithOthers) {
        unawaited(_applyAudioMixingPreference(next.allowMixWithOthers));
      }
      if (previous?.bluetoothLyricEnabled != next.bluetoothLyricEnabled ||
          previous?.bluetoothFullLyricEnabled !=
              next.bluetoothFullLyricEnabled) {
        _syncBluetoothMetadata(force: true);
      }
    });
    _ref.listen<EqualizerSettings>(equalizerProvider, (_, next) {
      _scheduleEqualizerApply(next);
    }, fireImmediately: true);
    unawaited(
      _configureGrooveShift(_ref.read(settingsProvider).grooveShiftEnabled),
    );
    WidgetsBinding.instance.addObserver(this);

    final restored = _sessionStore.read();
    if (restored == null) {
      _publishPlaybackMode();
    } else {
      _pendingRestoredSession = restored;
      _hydrateRestoredSession(restored);
      _sessionRestoreFuture = _restorePersistedSession(
        restored,
        autoPlay: _ref.read(settingsProvider).autoPlayOnStartup,
      );
      unawaited(_sessionRestoreFuture);
    }
  }

  Future<void> _applyAudioMixingPreference(bool value) async {
    try {
      await _audioHandler.setAllowMixWithOthers(value);
    } catch (error) {
      await AppLogger.write(
        'player',
        'apply shared playback setting failed: $error',
      );
    }
  }

  String? _grooveShiftId;
  DownloadHistoryEntry? _grooveShiftEntry;
  bool _grooveShiftMixing = false;
  int _grooveShiftSerial = 0;
  String? _grooveShiftNativeId;

  final Ref _ref;
  final PlayerAudioHandler _audioHandler;
  final PlayerSessionStore _sessionStore;
  final Duration _stallRecoveryDelay;
  final Duration _networkStallPauseAfter;
  final Duration _networkRetryDelay;
  late final List<StreamSubscription<Object?>> _subscriptions;
  Timer? _positionCheckpointTimer;
  Timer? _stallRecoveryTimer;
  Timer? _networkRetryTimer;
  Future<void> _persistChain = Future<void>.value();
  int _snapshotRevision = 0;
  Object? _requestToken;
  NextTrackPreloader? _preloader;
  NextTrackPreloader get _nextTrack =>
      _preloader ??= _ref.read<NextTrackPreloader>(nextTrackPreloaderProvider);
  Future<void> Function()? _invalidateSource;
  int? _reservedShuffleNext;
  Object? _transportSuppressionToken;
  PlayerSessionSnapshot? _pendingRestoredSession;
  Future<void>? _sessionRestoreFuture;
  MusicInfo? _currentMusic;
  Quality? _currentQuality;
  List<DownloadHistoryEntry> _queueEntries = const [];
  List<DownloadHistoryEntry> get _queue => _queueEntries;
  set _queue(List<DownloadHistoryEntry> entries) =>
      _queueEntries = List<DownloadHistoryEntry>.unmodifiable(entries);
  List<DownloadHistoryEntry>? _publishedQueue;
  PlayerPlaybackMode? _publishedQueueMode;
  int _queueIndex = -1;
  String? _queuePlaylistId;
  List<int> _playOrder = const [];
  int _playOrderCursor = -1;
  final math.Random _random = math.Random();
  String? _completionHandledForTrackId;
  Set<String> _attemptedRemoteSourceIds = <String>{};
  bool _lateSourceFallbackActive = false;
  int _consecutiveSourceFailureSkips = 0;
  int _sleepTimerPauseGeneration = 0;
  bool _pausedBySleepTimer = false;
  int _softStallRecoveryAttempts = 0;
  Duration _networkStallElapsed = Duration.zero;
  bool _resumeWhenNetworkUsable = false;
  Stopwatch? _networkRetryElapsed;
  bool _networkAutoRetry = false;
  int _expiredUrlRefreshes = 0;
  Duration _stallProgressAnchor = Duration.zero;
  BassProcessingState? _lastLoggedProcessingState;
  bool? _lastLoggedPlaying;
  Stopwatch? _bufferingStopwatch;
  final BluetoothLyricMetadataCoordinator _bluetoothLyricMetadata =
      BluetoothLyricMetadataCoordinator();
  final VivoLyricEncoder _vivoLyricEncoder = VivoLyricEncoder();

  MusicInfo? get currentMusic => _currentMusic;

  /// Saved library playlist that started this queue, independent of browsing.
  String? get queuePlaylistId => _queuePlaylistId;

  /// Widget cold-start commands must wait until the saved audio source is
  /// ready; loading it still follows the existing startup/autoplay setting.
  Future<void> waitForSessionRestore() async {
    await _sessionRestoreFuture;
  }

  Future<void> playFromHistory(DownloadHistoryEntry entry) =>
      _playFromHistory(entry);

  Future<void> playFromHistoryQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> queue,
  ) =>
      _playFromHistoryQueue(entry, queue);

  Future<void> playFromPlaylistQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> queue, {
    String? playlistId,
  }) =>
      _playFromPlaylistQueue(entry, queue, playlistId: playlistId);

  Future<void> playSingleQueueEntry(DownloadHistoryEntry entry) =>
      _playSingleQueueEntry(entry);

  bool expandPlaylistQueue({
    required List<DownloadHistoryEntry> expectedQueue,
    required List<DownloadHistoryEntry> expandedQueue,
  }) =>
      _expandPlaylistQueue(
        expectedQueue: expectedQueue,
        expandedQueue: expandedQueue,
      );

  Future<void> playFromFile(String path) => _playFromFile(path);

  Future<void> enqueueNext(DownloadHistoryEntry entry) => _enqueueNext(entry);

  Future<void> removeQueueEntry(DownloadHistoryEntry entry) =>
      _removeQueueEntry(entry);

  Future<void> removeStandaloneTrack(String trackId) =>
      _removeStandaloneTrack(trackId);

  Future<void> clearQueue() => _clearQueueRequest();

  Future<bool> releaseLocalPathsBeforeDelete(
    Set<String> targetKeys, {
    required String Function(String) pathKey,
  }) =>
      _releaseLocalPathsBeforeDelete(targetKeys, pathKey: pathKey);

  Future<void> removeDeletedLocalPaths(
    Set<String> deletedKeys, {
    required String Function(String) pathKey,
    bool resumeIfCurrentRemoved = false,
  }) =>
      _removeDeletedLocalPaths(
        deletedKeys,
        pathKey: pathKey,
        resumeIfCurrentRemoved: resumeIfCurrentRemoved,
      );

  Future<void> playPrevious() => _playPrevious();

  Future<void> playNext() => _playNext();

  Future<void> playQueueItem(int index) => _playQueueItem(index);

  Future<void> playFromMusic(MusicInfo music, {Quality? quality}) async {
    _resetFailureBudget();
    _pendingRestoredSession = null;
    _clearQueue(syncState: false);
    await _playRemoteMusic(music, quality: quality);
  }

  Future<bool> switchQuality(Quality quality) async {
    final music = _currentMusic;
    final track = state.track;
    if (music == null || track == null || track.isLocal || state.loading) {
      return false;
    }
    final current = _currentQuality ?? Quality.tryFromCode(track.qualityLabel);
    if (current == quality) return true;
    final available = track.availableQualities;
    if (available.isNotEmpty && !available.contains(quality)) return false;

    _resetFailureBudget();
    return _playRemoteMusic(
      music,
      quality: quality,
      autoPlay: state.playing,
      initialPosition: state.position,
      restoredTrack: track,
      preservePresentation: true,
    );
  }

  Future<void> pauseForSleepTimer() async {
    unawaited(
      AppLogger.write('player-control', 'pause_request source=sleep_timer'),
    );
    // Leave an in-flight load intact, but revoke its permission to autoplay.
    _sleepTimerPauseGeneration++;
    _pausedBySleepTimer = true;
    _preloader?.clear();
    _cancelNetworkResume();
    _completionHandledForTrackId = state.track?.id;
    _resetStallRecovery(position: state.position);
    await _audioHandler.pause();
    if (!mounted) return;
    state = state.copyWith(playing: false);
    _persistPositionCheckpoint();
  }

  /// Stop at the beginning of this track without clearing the playback queue.
  Future<void> stopPlayback() async {
    if (state.loading ||
        state.track == null ||
        _transportSuppressionToken != null) {
      return;
    }
    final token = _requestToken;
    _cancelNetworkResume();
    _resetStallRecovery();
    await _audioHandler.pause();
    if (!mounted || !identical(_requestToken, token)) return;
    await seek(Duration.zero);
  }

  Future<void> toggle() async {
    if (state.loading ||
        state.track == null ||
        _transportSuppressionToken != null) {
      return;
    }
    _resetStallRecovery(position: state.position);
    _networkRetryElapsed = null;
    _cancelNetworkResume();
    final pendingRestore = _pendingRestoredSession;
    if (pendingRestore != null &&
        _audioHandler.processingState == BassProcessingState.idle) {
      await _restorePersistedSession(
        pendingRestore,
        autoPlay: true,
        showErrors: true,
      );
      return;
    }
    if (_audioHandler.playing) {
      unawaited(
        AppLogger.write('player-control', 'pause_request source=app_toggle'),
      );
      await _audioHandler.pause();
      _persistPositionCheckpoint();
    } else {
      await _audioHandler.play();
    }
  }

  Future<void> seek(Duration position) async {
    if (state.loading ||
        state.track == null ||
        _transportSuppressionToken != null) {
      return;
    }
    final trackId = state.track!.id;
    _invalidateGrooveShift();
    await _audioHandler.seek(position);
    if (!mounted || state.track?.id != trackId) return;
    state = state.copyWith(position: _audioHandler.position);
    _resetStallRecovery(position: state.position);
    _persistPositionCheckpoint();
  }

  Future<void> setVolume(double volume) =>
      _audioHandler.setVolume(volume.clamp(0.0, 1.0));

  void cyclePlaybackMode() {
    final next = switch (state.playbackMode) {
      PlayerPlaybackMode.sequence => PlayerPlaybackMode.shuffle,
      PlayerPlaybackMode.shuffle => PlayerPlaybackMode.repeatOne,
      PlayerPlaybackMode.repeatOne => PlayerPlaybackMode.sequence,
    };
    setPlaybackMode(next);
  }

  void setPlaybackMode(PlayerPlaybackMode mode) {
    if (mode == state.playbackMode) return;
    state = state.copyWith(playbackMode: mode);
    _rebuildPlayOrder(anchorIndex: _queueIndex);
    _publishPlaybackMode();
    _syncQueueAvailability();
    _persistFullSession();
  }

  Future<void> replay() async {
    if (state.loading ||
        state.track == null ||
        _transportSuppressionToken != null) {
      return;
    }
    _resetFailureBudget();
    await _restartCurrentTrack();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(
      AppLogger.write(
        'app-lifecycle',
        'state=${state.name} playing=${_audioHandler.playing} '
            'processing=${_audioHandler.processingState.name} '
            'positionMs=${_audioHandler.position.inMilliseconds}',
      ),
    );
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      unawaited(AppLogger.logAndroidDiagnostics(state.name));
      unawaited(AppLogger.flush());
    }
    if (state == AppLifecycleState.resumed &&
        mounted &&
        _transportSuppressionToken == null) {
      final position = _audioHandler.position;
      if (position != this.state.position) {
        this.state = this.state.copyWith(position: position);
      }
    }
    if (state != AppLifecycleState.resumed) {
      _persistPositionCheckpoint();
    }
  }

  @override
  void dispose() {
    _preloader?.clear();
    WidgetsBinding.instance.removeObserver(this);
    _persistPositionCheckpoint();
    _positionCheckpointTimer?.cancel();
    _stallRecoveryTimer?.cancel();
    _networkRetryTimer?.cancel();
    _audioHandler.unbindTransportCallbacks(this);
    unawaited(_audioHandler.cancelGrooveShift());
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }
}

final playerControllerProvider =
    StateNotifierProvider<PlayerController, PlayerState>(PlayerController.new);
