part of 'player_controller.dart';

// The extension remains in the PlayerController library so private playback
// state and request-token checks stay shared with the orchestrator.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
extension PlayerControllerRemotePlayback on PlayerController {
  Future<bool> _playRemoteMusic(
    MusicInfo music, {
    Quality? quality,
    bool autoPlay = true,
    Duration initialPosition = Duration.zero,
    PlayerTrack? restoredTrack,
    bool showErrors = true,
    bool preservePresentation = false,
    Set<String> excludedSourceIds = const <String>{},
    bool keepTrackOnFailure = false,
    bool announceNetworkWait = true,
    InvalidAudioFrames? previousInvalidAudio,
  }) async {
    _completionHandledForTrackId = null;
    _pausedBySleepTimer = false;
    _cancelNetworkResume();
    final pauseGeneration = _sleepTimerPauseGeneration;
    final previousDuration = state.duration;
    final token = Object();
    _invalidateGrooveShift();
    _requestToken = token;
    _transportSuppressionToken = token;
    final playbackPreference = _ref
        .read(settingsProvider)
        .onlinePlaybackQuality;
    var selectedQuality =
        quality ?? initialPlaybackQuality(music, playbackPreference);
    _currentMusic = music;
    if (!preservePresentation) _currentQuality = selectedQuality;
    _logPlayback(
      'load_start kind=remote music=${music.source.code}:${music.id} '
      'requestedQuality=${quality?.code ?? playbackPreference.code} '
      'initialPositionMs=${initialPosition.inMilliseconds} '
      'autoPlay=$autoPlay excludedSources=${excludedSourceIds.length}',
    );
    if (excludedSourceIds.isEmpty) {
      _attemptedRemoteSourceIds = <String>{};
    }
    final transitionTrack = PlayerTrack.fromMusic(
      music: music,
      quality: selectedQuality,
      url: '',
      coverUrl: music.meta.picUrl,
    );
    if (preservePresentation) {
      state = state.copyWith(
        track: restoredTrack ?? state.track,
        loading: true,
        playing: false,
        processingState: PlayerProcessingState.loading,
        canPlayPrevious: _canPlayPrevious,
        canPlayNext: _canPlayNext,
        queue: _queue,
        queueIndex: _queueIndex,
        error: null,
      );
    } else {
      state = state.beginTrackLoading(
        nextTrack: restoredTrack ?? transitionTrack,
        canPlayPrevious: _canPlayPrevious,
        canPlayNext: _canPlayNext,
        queue: _queue,
        queueIndex: _queueIndex,
      );
    }

    await _beginAudioTransition(
      token,
      _buildMediaItem(
        transitionTrack,
        artUri: _networkArtworkUri(transitionTrack.coverUrl),
      ),
    );
    if (!identical(_requestToken, token)) return false;

    try {
      final api = _ref.read(musicApiProvider);
      final resolver = _ref.read(playerUrlResolverProvider);
      // Start lyrics after stopping the old transport. Restart pending lyrics
      // if a quality switch superseded their request.
      if (!preservePresentation || state.lyricLoading || state.lyrics.isEmpty) {
        unawaited(
          _loadLyricsForMusic(music, token, logPrefix: 'lyric load', api: api),
        );
      }
      if (quality == null &&
          playbackPreference == OnlinePlaybackQuality.highest) {
        // Catalogue quality lists can be absent (Qishui) or incomplete. Start
        // with the enabled sources' highest quality; the resolver downgrades
        // only after those sources fail to supply it.
        selectedQuality = await resolver.highestQualityFor(music);
        if (!identical(_requestToken, token)) return false;
      }
      Future<String?> fetchCover() async {
        final String? coverUrl;
        try {
          coverUrl = await api.getPicUrl(musicInfo: music);
        } catch (_) {
          return music.meta.picUrl;
        }
        // Artwork can finish before source resolution. Publish it while the
        // track is still loading so list playback can prepare its colors too.
        if (mounted &&
            identical(_requestToken, token) &&
            !preservePresentation &&
            state.loading &&
            state.track?.id == transitionTrack.id &&
            coverUrl != null &&
            coverUrl.isNotEmpty &&
            coverUrl != state.track?.coverUrl) {
          state = state.copyWith(
            track: PlayerTrack.fromMusic(
              music: music,
              quality: selectedQuality,
              url: '',
              coverUrl: coverUrl,
            ),
          );
        }
        return coverUrl;
      }

      final coverFuture = fetchCover();

      final fallback = await _nextTrack.load(
        resolver,
        music: music,
        quality: selectedQuality,
        excludedSourceIds: excludedSourceIds,
        isCancelled: () => !mounted || !identical(_requestToken, token),
        use: (_, resolved) async {
          if (resolved.url.trim().isEmpty) {
            throw Exception('音源没有返回播放地址');
          }
          final resolvedQuality = resolved.type ?? selectedQuality;
          final initialTrack = PlayerTrack.fromMusic(
            music: music,
            quality: resolvedQuality,
            url: resolved.url,
            coverUrl: music.meta.picUrl,
          );
          final initialItem = await _mediaItemForTrack(initialTrack);
          if (!identical(_requestToken, token)) {
            throw const MusicSourceFallbackCancelledException();
          }
          Exception? rejected;
          unawaited(resolved.playbackFailure?.then<void>((e) => rejected = e));
          try {
            await _audioHandler.load(
              item: initialItem,
              sourceUri: Uri.parse(resolved.url),
              release: resolved.release,
              queueIndex: _hasCurrentQueueTrack ? _queueIndex : null,
            );
          } catch (_) {
            if (rejected != null) throw rejected!;
            rethrow;
          }
          if (!identical(_requestToken, token)) {
            throw const MusicSourceFallbackCancelledException();
          }
          if (rejected != null) throw rejected!;
          return resolved;
        },
      );
      if (!identical(_requestToken, token)) return false;
      final resolved = fallback.value;
      _invalidateSource = resolved.invalidate;
      final resolvedQuality = resolved.type ?? selectedQuality;
      _currentQuality = resolvedQuality;
      _attemptedRemoteSourceIds = {
        if (resolvedQuality == selectedQuality) ...excludedSourceIds,
        ...fallback.attemptedSourceIds,
      };
      final coverUrl = await coverFuture;
      if (!identical(_requestToken, token)) return false;

      final sourceQualities = fallback.source.qualitiesFor(music.source);
      final track = PlayerTrack.fromMusic(
        music: music,
        quality: resolvedQuality,
        url: resolved.url,
        coverUrl: coverUrl,
        availableQualities: sourceQualities.isEmpty
            ? music.sortedQualities.map((item) => item.type)
            : sourceQualities,
      );
      final finalItem = await _mediaItemForTrack(
        track,
        duration: _audioHandler.duration,
      );
      if (!identical(_requestToken, token)) return false;
      _endTransportSuppression(token);
      await _seekAfterRestore(initialPosition, token);
      if (!identical(_requestToken, token)) return false;
      state = state.copyWith(
        track: track,
        loading: false,
        playing: _audioHandler.playing,
        position: _audioHandler.position,
        duration: _audioHandler.duration ?? Duration.zero,
        processingState: _mapProcessingState(_audioHandler.processingState),
        error: null,
      );
      _logPlayback(
        'load_ready kind=remote music=${music.source.code}:${music.id} '
        'resolverSource=${fallback.source.id} quality=${resolvedQuality.code} '
        'attemptedSources=${fallback.attemptedSourceIds.join(',')} '
        'positionMs=${state.position.inMilliseconds} '
        'durationMs=${state.duration.inMilliseconds}',
      );
      _publishMediaMetadata(finalItem);
      _syncQueueAvailability();
      _persistFullSession();
      if (!identical(_requestToken, token)) return false;
      if (autoPlay && pauseGeneration == _sleepTimerPauseGeneration) {
        await _audioHandler.play();
        if (!identical(_requestToken, token)) return false;
      }
      // A local HTTP response may already have sent its 200/206 headers when
      // the producer discovers bad frames. Do not wait for a socket timeout.
      unawaited(
        resolved.playbackFailure?.then<void>((error) {
          // A replacement may have failed during seek. Allow the previous
          // fallback's finally block to finish before handling its successor.
          void recover() {
            if (!mounted || !identical(_requestToken, token)) return;
            _handlePlaybackError(error, keepTrack: true);
          }

          if (_lateSourceFallbackActive) {
            Timer.run(recover);
          } else {
            recover();
          }
        }),
      );
      return true;
    } on MusicSourceFallbackCancelledException {
      return false;
    } catch (e) {
      if (e is MusicSourceFallbackException) {
        _attemptedRemoteSourceIds.addAll(
          e.failures.map((failure) => failure.source.id),
        );
      }
      await AppLogger.write('player', 'play remote failed: $e');
      if (!mounted || !identical(_requestToken, token)) return false;
      final skipLimitReached =
          _consecutiveSourceFailureSkips >= _maxConsecutiveSourceFailureSkips;
      final networkFailure = _audioHandler.isOffline || isNetworkFailure(e);
      final outputFailure = isAudioOutputFailure(e);
      final corruptAudio =
          previousInvalidAudio != null ||
          e is InvalidAudioFrames ||
          (e is MusicSourceFallbackException &&
              e.failures.any(
                (failure) => failure.error is InvalidAudioFrames,
              ));
      if (networkFailure) {
        _logPlayback('network failure, staying on this track');
      } else if (outputFailure) {
        _logPlayback('audio output failure, staying on this track');
      } else if (corruptAudio) {
        _logPlayback(
          'invalid audio after quality fallback, staying on this track',
        );
      } else if (autoPlay &&
          pauseGeneration == _sleepTimerPauseGeneration &&
          !skipLimitReached &&
          !keepTrackOnFailure) {
        final nextIndex = _nextQueueIndexAfterFailure();
        if (nextIndex != null) {
          _consecutiveSourceFailureSkips++;
          _logPlayback(
            'all sources failed, skipping to queueIndex=$nextIndex '
            'consecutiveSkips=$_consecutiveSourceFailureSkips',
          );
          await _playQueueIndex(nextIndex);
          return false;
        }
      }
      if (skipLimitReached &&
          !networkFailure &&
          !outputFailure &&
          !corruptAudio) {
        _logPlayback(
          'source failure skip limit reached '
          'count=$_consecutiveSourceFailureSkips; pausing',
        );
      }
      try {
        await _audioHandler.pause();
      } catch (pauseError) {
        await AppLogger.write(
          'player',
          'pause after source failure: $pauseError',
        );
      }
      if (!mounted || !identical(_requestToken, token)) return false;
      final failedTrack = restoredTrack ?? transitionTrack;
      _currentQuality =
          Quality.tryFromCode(failedTrack.qualityLabel) ?? selectedQuality;
      _audioHandler.pauseAfterSourceFailure(
        item: _buildMediaItem(
          failedTrack,
          artUri: _networkArtworkUri(failedTrack.coverUrl),
        ),
        queueIndex: _hasCurrentQueueTrack ? _queueIndex : null,
        onRetry: () async {
          _consecutiveSourceFailureSkips = 0;
          await _playRemoteMusic(
            music,
            quality: selectedQuality,
            initialPosition: initialPosition,
            restoredTrack: failedTrack,
            preservePresentation: true,
            keepTrackOnFailure: keepTrackOnFailure,
            announceNetworkWait: !_networkAutoRetry,
          );
        },
      );
      _endTransportSuppression(token);
      state = state.copyWith(
        track: failedTrack,
        loading: false,
        lyricLoading: preservePresentation ? state.lyricLoading : false,
        playing: false,
        position: initialPosition,
        duration: initialPosition > Duration.zero ? previousDuration : null,
        processingState: PlayerProcessingState.ready,
        error: null,
      );
      _syncQueueAvailability();
      final waitForNetwork =
          networkFailure &&
          autoPlay &&
          pauseGeneration == _sleepTimerPauseGeneration;
      // The notice stays up across automatic retries instead of repeating.
      if (showErrors && (announceNetworkWait || !waitForNetwork)) {
        state = state.copyWith(
          error: waitForNetwork
              ? '网络不可用，恢复后将自动继续播放'
              : networkFailure
              ? '网络不可用，请检查网络后重试'
              : outputFailure
              ? '音频输出设备不可用，已暂停播放'
              : corruptAudio
              ? '音源返回的音频损坏，已停止播放以避免杂音。请切换服务或稍后重试。'
              : skipLimitReached
              ? '连续切换 $_maxConsecutiveSourceFailureSkips 首歌曲仍无法播放，已暂停'
              : describeDioError(e),
        );
      }
      if (waitForNetwork) _scheduleNetworkResume();
      _persistFullSession();
      return false;
    }
  }

  void _handlePlaybackError(Object error, {bool keepTrack = false}) {
    if (!mounted ||
        _pausedBySleepTimer ||
        _audioHandler.hasPendingSourceRetry) {
      return;
    }
    if (_transportSuppressionToken != null ||
        _lateSourceFallbackActive ||
        state.loading) {
      // The active load pipeline owns this failure and reports it through its
      // own catch. Log it anyway so a stall that never reaches that catch is
      // not completely invisible.
      unawaited(
        AppLogger.write(
          'player',
          'playback error while loading (handled by load path): $error',
        ),
      );
      return;
    }
    final music = _currentMusic;
    final track = state.track;
    if (music == null || track == null || track.isLocal) return;

    final quality = _currentQuality;
    final position = state.position;
    // Links expire, for example during a long pause. Ask the same source for a
    // fresh one before treating it as failed and downgrading the quality.
    final refreshUrl =
        error is BassPlayerException &&
        error.operation == 'source-expired' &&
        _expiredUrlRefreshes == 0;
    if (refreshUrl) _expiredUrlRefreshes++;
    final excluded = refreshUrl
        ? const <String>{}
        : Set<String>.of(_attemptedRemoteSourceIds);
    // A download keeps running during a pause, and its failure must not start
    // playback. Every other error ended a stream that was actually playing.
    final downloadFailed =
        error is BassPlayerException &&
        (error.operation == 'source-expired' || error.operation == 'network');
    final autoPlay =
        (!downloadFailed && error is! InvalidAudioFrames) ||
        _audioHandler.playing;
    final pauseGeneration = _sleepTimerPauseGeneration;
    final token = _requestToken;
    _lateSourceFallbackActive = true;
    final invalidate = _invalidateSource;
    unawaited(() async {
      await AppLogger.write(
        'player',
        'active source playback failed, trying fallback: $error',
      );
      try {
        if (!mounted || !identical(_requestToken, token)) return;
        await invalidate?.call();
        if (!mounted ||
            !identical(_requestToken, token) ||
            pauseGeneration != _sleepTimerPauseGeneration) {
          return;
        }
        await _playRemoteMusic(
          music,
          quality: quality,
          autoPlay: autoPlay,
          initialPosition: position,
          restoredTrack: track,
          excludedSourceIds: excluded,
          keepTrackOnFailure: keepTrack || isAudioOutputFailure(error),
          previousInvalidAudio: error is InvalidAudioFrames ? error : null,
        );
      } finally {
        _lateSourceFallbackActive = false;
      }
    }());
  }

  void _handleNetworkUsable(bool usable) {
    if (!mounted || !usable || !_resumeWhenNetworkUsable) return;
    _logPlayback('network usable again, resuming');
    _resumeAfterNetworkWait();
  }

  /// Keeps trying a track that failed for lack of network. A usable network is
  /// the prompt signal, but a DNS or portal failure never reports a change, so
  /// also retry periodically while the system considers itself online.
  void _scheduleNetworkResume() {
    _resumeWhenNetworkUsable = true;
    _networkRetryElapsed ??= Stopwatch()..start();
    _networkRetryTimer?.cancel();
    if (_networkRetryElapsed!.elapsed >= _networkRetryLimit) return;
    _networkRetryTimer = Timer(_networkRetryDelay, () {
      _networkRetryTimer = null;
      if (!mounted || !_resumeWhenNetworkUsable) return;
      if (_audioHandler.isOffline) {
        _scheduleNetworkResume();
      } else {
        _resumeAfterNetworkWait();
      }
    });
  }

  void _resumeAfterNetworkWait() {
    _cancelNetworkResume();
    if (_pausedBySleepTimer) return;
    // The waiting notice is shown once; a failed retry sets it again if needed.
    if (state.error != null) state = state.copyWith(error: null);
    _networkAutoRetry = true;
    final resuming = _audioHandler.play();
    _networkAutoRetry = false;
    unawaited(
      resuming.catchError((Object error) {
        return AppLogger.write('player', 'resume after network failed: $error');
      }),
    );
  }

  void _cancelNetworkResume() {
    _resumeWhenNetworkUsable = false;
    _networkRetryTimer?.cancel();
    _networkRetryTimer = null;
  }

  /// A choice by the user, or audio actually playing, starts these limits over.
  void _resetFailureBudget() {
    _consecutiveSourceFailureSkips = 0;
    _networkRetryElapsed = null;
  }

  void _updateStallRecovery(BassPlaybackSnapshot playerState) {
    final track = state.track;
    final stalled =
        !state.loading &&
        track != null &&
        !track.isLocal &&
        playerState.playing &&
        playerState.processingState == BassProcessingState.buffering;
    if (!stalled) {
      _cancelStallRecoveryTimer();
      return;
    }
    _armStallRecovery(track.id);
  }

  void _armStallRecovery(String trackId) {
    if (_stallRecoveryTimer?.isActive ?? false) return;

    final requestToken = _requestToken;
    _stallRecoveryTimer = Timer(_stallRecoveryDelay, () {
      _stallRecoveryTimer = null;
      if (!mounted ||
          state.loading ||
          state.track?.id != trackId ||
          !identical(_requestToken, requestToken) ||
          !_audioHandler.playing ||
          _audioHandler.processingState != BassProcessingState.buffering) {
        return;
      }
      unawaited(_recoverStalledPlayback(trackId, requestToken));
    });
  }

  void _logPlaybackState(BassPlaybackSnapshot playerState) {
    final previousState = _lastLoggedProcessingState;
    final previousPlaying = _lastLoggedPlaying;
    if (previousState == playerState.processingState &&
        previousPlaying == playerState.playing) {
      return;
    }
    _lastLoggedProcessingState = playerState.processingState;
    _lastLoggedPlaying = playerState.playing;

    if (playerState.processingState == BassProcessingState.buffering &&
        previousState != BassProcessingState.buffering) {
      _bufferingStopwatch = Stopwatch()..start();
      _logPlayback('buffering_start ${_playbackLogContext(playerState)}');
      return;
    }

    if (previousState == BassProcessingState.buffering) {
      final stopwatch = _bufferingStopwatch;
      stopwatch?.stop();
      _bufferingStopwatch = null;
      _logPlayback(
        'buffering_end elapsedMs=${stopwatch?.elapsedMilliseconds ?? -1} '
        '${_playbackLogContext(playerState)}',
      );
      return;
    }

    _logPlayback('state_change ${_playbackLogContext(playerState)}');
  }

  String _playbackLogContext(BassPlaybackSnapshot playerState) {
    final track = state.track;
    final trackKind = track == null
        ? 'none'
        : track.isLocal
        ? 'local'
        : 'remote';
    final source = _singleLine(track?.sourceLabel ?? 'none');
    final quality = _singleLine(track?.qualityLabel ?? 'none');
    final title = _singleLine(track?.title ?? 'none');
    return 'state=${playerState.processingState.name} '
        'playing=${playerState.playing} positionMs=${playerState.position.inMilliseconds} '
        'bufferedMs=${playerState.bufferedPosition.inMilliseconds} '
        'durationMs=${playerState.duration?.inMilliseconds ?? -1} '
        'trackKind=$trackKind source=$source quality=$quality '
        'queueIndex=$_queueIndex title="$title"';
  }

  void _logPlayback(String message) {
    unawaited(AppLogger.write('player-playback', message));
  }

  String _singleLine(String value) =>
      value.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('"', "'").trim();

  Future<void> _recoverStalledPlayback(
    String trackId,
    Object? requestToken,
  ) async {
    final pauseGeneration = _sleepTimerPauseGeneration;
    if (_audioHandler.hasNetworkTrouble) {
      await _waitOutNetworkStall(trackId);
      return;
    }
    if (_softStallRecoveryAttempts == 0) {
      _softStallRecoveryAttempts++;
      await AppLogger.write(
        'player',
        'playback stalled for ${_stallRecoveryDelay.inSeconds}s; '
            'restarting transport at ${state.position.inMilliseconds}ms',
      );
      try {
        if (!mounted || pauseGeneration != _sleepTimerPauseGeneration) return;
        unawaited(
          AppLogger.write(
            'player-control',
            'pause_request source=stall_recovery',
          ),
        );
        await _audioHandler.pause();
        if (!mounted ||
            pauseGeneration != _sleepTimerPauseGeneration ||
            state.loading ||
            state.track?.id != trackId ||
            !identical(_requestToken, requestToken)) {
          return;
        }
        await _audioHandler.play();
      } catch (error) {
        _handlePlaybackError(error);
      }
      return;
    }

    _handlePlaybackError(
      TimeoutException('网络音频持续缓冲，自动切换备用音源', _stallRecoveryDelay),
      keepTrack: true,
    );
  }

  /// Network trouble is no reason to replace this source: the stream reconnects
  /// by itself and keeps what it has downloaded, so wait for it to recover.
  Future<void> _waitOutNetworkStall(String trackId) async {
    _networkStallElapsed += _stallRecoveryDelay;
    if (_networkStallElapsed < _networkStallPauseAfter) {
      _armStallRecovery(trackId);
      return;
    }
    _networkStallElapsed = Duration.zero;
    unawaited(
      AppLogger.write(
        'player-control',
        'pause_request source=network_stall_limit',
      ),
    );
    final token = _requestToken;
    await _audioHandler.pause();
    if (!mounted || !identical(_requestToken, token)) return;
    _persistPositionCheckpoint();
    // The network can return while pausing, and that event has already passed.
    if (!_audioHandler.hasNetworkTrouble) {
      await _audioHandler.play();
      return;
    }
    // Playback resumed by the user clears this through the state stream.
    _resumeWhenNetworkUsable = true;
    state = state.copyWith(playing: false, error: '网络长时间不可用，已暂停，恢复后将自动继续播放');
  }

  void _recordPlaybackProgress(Duration position) {
    final track = state.track;
    if (track == null ||
        !state.playing ||
        state.processingState != PlayerProcessingState.ready) {
      return;
    }
    final progress = position - _stallProgressAnchor;
    // A resolved URL or a ready state alone does not prove that audio played.
    // Reset only after playback actually advances, including local songs.
    if (progress >= _stallProgressResetThreshold) {
      _resetFailureBudget();
      _expiredUrlRefreshes = 0;
      _networkStallElapsed = Duration.zero;
    }
    if (track.isLocal) return;
    if (progress >= _stallProgressResetThreshold || progress.isNegative) {
      _softStallRecoveryAttempts = 0;
      _stallProgressAnchor = position;
    }
  }

  void _recordCurrentTrackToHistory() {
    final track = state.track;
    if (track == null) return;
    final music = _currentMusic;
    final trackSource = track.id.split(':').first;
    final sourceCode =
        music?.source.code ??
        MusicSource.tryFromCode(trackSource)?.code ??
        MusicSource.all.code;
    unawaited(
      _ref
          .read(playbackHistoryProvider.notifier)
          .recordSong(
            trackId: track.id,
            title: track.title,
            artist: track.artist,
            albumName: track.album,
            sourceCode: sourceCode,
            qualityCode: track.qualityLabel,
            coverUrl: track.coverUrl,
            localPath: track.localPath,
            music: music,
          ),
    );
  }

  void _cancelStallRecoveryTimer() {
    _stallRecoveryTimer?.cancel();
    _stallRecoveryTimer = null;
  }

  void _resetStallRecovery({Duration position = Duration.zero}) {
    _cancelStallRecoveryTimer();
    _softStallRecoveryAttempts = 0;
    _networkStallElapsed = Duration.zero;
    _stallProgressAnchor = position;
  }

  void _scheduleEqualizerApply(EqualizerSettings settings) {
    unawaited(
      _audioHandler.setEqualizer(settings.toBassConfiguration()).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        return AppLogger.write('player-equalizer', 'apply failed: $error');
      }),
    );
  }

}
