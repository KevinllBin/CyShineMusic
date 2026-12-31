part of 'player_controller.dart';

// The extension remains in the PlayerController library so private playback
// state and request-token checks stay shared with the orchestrator.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
extension PlayerControllerTransport on PlayerController {
  Future<bool> _playLocal(
    PlayerTrack track, {
    MusicInfo? fallbackMusic,
    bool autoPlay = true,
    Duration initialPosition = Duration.zero,
    bool showErrors = true,
  }) async {
    final path = track.localPath;
    if (path == null || path.isEmpty || !isLocalAudioSourceAvailable(path)) {
      state = state.copyWith(error: '文件不存在');
      return false;
    }

    final token = Object();
    _preloader?.clear();
    _invalidateSource = null;
    _invalidateGrooveShift();
    _cancelNetworkResume();
    _requestToken = token;
    _transportSuppressionToken = token;
    _pausedBySleepTimer = false;
    final pauseGeneration = _sleepTimerPauseGeneration;
    _currentMusic = fallbackMusic;
    _currentQuality = Quality.tryFromCode(track.qualityLabel);
    _logPlayback(
      'load_start kind=local source=${_singleLine(track.sourceLabel)} '
      'quality=${_singleLine(track.qualityLabel)} '
      'initialPositionMs=${initialPosition.inMilliseconds} autoPlay=$autoPlay '
      'title="${_singleLine(track.title)}"',
    );
    state = state.beginTrackLoading(
      nextTrack: track,
      canPlayPrevious: _canPlayPrevious,
      canPlayNext: _canPlayNext,
      queue: _queue,
      queueIndex: _queueIndex,
    );
    _completionHandledForTrackId = null;

    await _beginAudioTransition(
      token,
      _buildMediaItem(track, artUri: _networkArtworkUri(track.coverUrl)),
    );
    if (!identical(_requestToken, token)) return false;

    try {
      // Windows can skip again while audio is opening. Defer its artwork and
      // lyric read until this choice has survived the load.
      final tagsFuture = defaultTargetPlatform == TargetPlatform.windows
          ? null
          : _readEmbeddedTagsForLocal(path);

      await _audioHandler.load(
        item: _buildMediaItem(
          track,
          artUri: _networkArtworkUri(track.coverUrl),
        ),
        sourceUri: localAudioSourceUri(path),
        queueIndex: _hasCurrentQueueTrack ? _queueIndex : null,
      );
      if (!identical(_requestToken, token)) return false;
      await _seekAfterRestore(initialPosition, token);
      if (!identical(_requestToken, token)) return false;
      _endTransportSuppression(token);
      state = state.copyWith(
        loading: false,
        playing: _audioHandler.playing,
        position: _audioHandler.position,
        duration: _audioHandler.duration ?? Duration.zero,
        processingState: _mapProcessingState(_audioHandler.processingState),
        error: null,
      );
      _logPlayback(
        'load_ready kind=local positionMs=${state.position.inMilliseconds} '
        'durationMs=${state.duration.inMilliseconds} '
        'quality=${_singleLine(track.qualityLabel)} '
        'title="${_singleLine(track.title)}"',
      );
      _syncBluetoothMetadata(force: true);
      _syncQueueAvailability();
      _persistFullSession();
      if (!identical(_requestToken, token)) return false;
      if (autoPlay && pauseGeneration == _sleepTimerPauseGeneration) {
        await _audioHandler.play();
        if (!identical(_requestToken, token)) return false;
      }

      final embedded = await (tagsFuture ?? _readEmbeddedTagsForLocal(path));
      if (!identical(_requestToken, token)) return false;
      var resolvedTrack = track;
      if (embedded != null) {
        resolvedTrack = track.withEmbeddedTags(embedded);
        state = state.copyWith(track: resolvedTrack);
        _updateCurrentQueueEntryMetadata(resolvedTrack);
        // Refreshes the system media session and Bluetooth metadata with the
        // tags that were still being read while playback started.
        _publishMediaMetadata(
          _buildMediaItem(
            resolvedTrack,
            duration: _audioHandler.duration,
            artUri: _networkArtworkUri(resolvedTrack.coverUrl),
          ),
        );
        _persistFullSession();
      }
      unawaited(_publishEmbeddedArtworkAfterEntrance(resolvedTrack, token));

      final rawLyrics = embedded?.lyrics;
      final embeddedLyrics = rawLyrics != null && rawLyrics.trim().isNotEmpty
          ? rawLyrics
          : null;
      if (embeddedLyrics != null) {
        final parsed = await compute(
          KaraokeLyricsParser.parseEmbedded,
          embeddedLyrics,
          debugLabel: 'player-embedded-lyrics',
        );
        if (!mounted || !identical(_requestToken, token)) return false;
        state = state
            .withLoadedLyrics(
              info: LyricInfo(lyric: embeddedLyrics),
              parsed: parsed,
            )
            .copyWith(
              position: _audioHandler.position,
              duration: _audioHandler.duration ?? state.duration,
              playing: _audioHandler.playing,
            );
        _syncBluetoothMetadata(force: true);
        return true;
      }

      if (fallbackMusic == null) {
        state = state.copyWith(lyricLoading: false);
        return true;
      }
      await _loadLyricsForMusic(
        fallbackMusic,
        token,
        logPrefix: 'local lyric load',
      );
      return identical(_requestToken, token);
    } catch (e) {
      await AppLogger.write('player', 'play local failed: $e');
      if (!identical(_requestToken, token)) return false;
      _audioHandler.failTrackTransition(e);
      _endTransportSuppression(token);
      state = state.copyWith(
        loading: false,
        lyricLoading: false,
        playing: false,
        processingState: PlayerProcessingState.idle,
        error: showErrors ? '无法播放这个文件：$e' : null,
      );
      return false;
    }
  }

  void _setQueueForEntry(DownloadHistoryEntry entry) {
    _queuePlaylistId = null;
    final history = _playableQueue(_ref.read(downloadHistoryProvider));
    if (history.isEmpty) {
      _queue = _isPlayableEntry(entry) ? [entry] : const [];
      _queueIndex = _queue.isEmpty ? -1 : 0;
    } else {
      _queue = history;
      _queueIndex = _queue.indexWhere((item) => _sameEntry(item, entry));
      if (_queueIndex < 0 && _isPlayableEntry(entry)) {
        _queue = [entry, ..._queue];
        _queueIndex = 0;
      }
    }
    _rebuildPlayOrder(anchorIndex: _queueIndex);
  }

  Future<void> _playQueueIndex(
    int index, {
    bool resetPlayOrder = false,
    bool autoPlay = true,
    bool allowRestartCurrent = true,
  }) {
    if (index < 0 || index >= _queue.length) {
      _syncQueueAvailability();
      return Future<void>.value();
    }
    _queueIndex = index;
    if (resetPlayOrder) {
      _rebuildPlayOrder(anchorIndex: index);
    } else {
      _alignPlayOrderCursor(index);
    }
    final entry = _queue[index];
    return _playQueueEntry(
      entry,
      autoPlay: autoPlay,
      allowRestartCurrent: allowRestartCurrent,
    );
  }

  Future<void> _playQueueEntry(
    DownloadHistoryEntry entry, {
    bool autoPlay = true,
    bool allowRestartCurrent = true,
  }) {
    final wasPendingRestore = _pendingRestoredSession != null;
    _pendingRestoredSession = null;
    final canRestartCurrent =
        autoPlay && allowRestartCurrent && !wasPendingRestore && !state.loading;
    final path = entry.savedPath?.trim();
    if (path != null && path.isNotEmpty && isLocalAudioSourceAvailable(path)) {
      if (canRestartCurrent && _sameLocalPath(state.track?.localPath, path)) {
        _syncQueueAvailability();
        return _restartCurrentTrack();
      }
      return _playLocal(
        _trackFromHistory(entry),
        fallbackMusic: entry.musicInfo,
        autoPlay: autoPlay,
      );
    }
    final music = entry.musicInfo;
    if (music != null) {
      final remoteTrackId = '${music.source.code}:${music.id}:remote';
      if (canRestartCurrent && state.track?.id == remoteTrackId) {
        _syncQueueAvailability();
        return _restartCurrentTrack();
      }
      return _playRemoteMusic(music, autoPlay: autoPlay);
    }
    state = state.copyWith(error: '歌曲不可播放');
    return Future<void>.value();
  }

  Future<void> _restartCurrentTrack() async {
    if (_audioHandler.hasPendingSourceRetry) {
      await _audioHandler.play();
      return;
    }
    final token = _requestToken;
    final pauseGeneration = _sleepTimerPauseGeneration;
    _completionHandledForTrackId = null;
    await _audioHandler.seek(Duration.zero);
    if (!mounted ||
        !identical(_requestToken, token) ||
        pauseGeneration != _sleepTimerPauseGeneration) {
      return;
    }
    await _audioHandler.play();
    if (!identical(_requestToken, token)) return;
    _persistPositionCheckpoint();
  }

  void _autoAdvanceAfterCompletion() {
    if (_pausedBySleepTimer) return;
    final trackId = state.track?.id;
    if (trackId == null || _completionHandledForTrackId == trackId) return;
    _resetFailureBudget();
    _completionHandledForTrackId = trackId;
    if (state.playbackMode == PlayerPlaybackMode.repeatOne) {
      unawaited(_restartCurrentTrack());
      return;
    }
    final nextIndex = _nextQueueIndex(automatic: true);
    if (nextIndex == null) return;
    unawaited(_playQueueIndex(nextIndex));
  }

  Future<void> _loadLyricsForMusic(
    MusicInfo music,
    Object token, {
    required String logPrefix,
    MusicApi? api,
  }) async {
    try {
      final lyricApi = api ?? _ref.read<MusicApi>(musicApiProvider);
      final lyricInfo = await lyricApi
          .getLyric(musicInfo: music)
          .timeout(_lyricLoadTimeout);
      if (!identical(_requestToken, token)) return;
      final parsed = await compute(
        KaraokeLyricsParser.parse,
        lyricInfo,
        debugLabel: 'player-network-lyrics',
      );
      if (!mounted || !identical(_requestToken, token)) return;
      state = state.withLoadedLyrics(info: lyricInfo, parsed: parsed);
      _syncBluetoothMetadata(force: true);
    } on TimeoutException catch (e) {
      await AppLogger.write(
        'player',
        '$logPrefix timeout after ${_lyricLoadTimeout.inSeconds}s: $e',
      );
      if (!identical(_requestToken, token)) return;
      state = state.copyWith(lyricLoading: false);
    } catch (e) {
      await AppLogger.write('player', '$logPrefix failed: $e');
      if (!identical(_requestToken, token)) return;
      state = state.copyWith(lyricLoading: false);
    }
  }

  Future<void> _beginAudioTransition(Object token, MediaItem item) async {
    _resetStallRecovery();
    _bufferingStopwatch?.stop();
    _bufferingStopwatch = null;
    _lastLoggedProcessingState = null;
    _lastLoggedPlaying = null;
    try {
      await _audioHandler.beginTrackTransition(
        item: item,
        queueIndex: _hasCurrentQueueTrack ? _queueIndex : null,
      );
      _bluetoothLyricMetadata.reset();
    } catch (e) {
      await AppLogger.write(
        'player',
        'pause before track transition failed: $e',
      );
    }
    if (!identical(_requestToken, token)) return;
  }

  void _endTransportSuppression(Object token) {
    if (identical(_transportSuppressionToken, token)) {
      _transportSuppressionToken = null;
    }
  }

  Future<EmbeddedAudioTags?> _readEmbeddedTagsForLocal(String path) async {
    try {
      return await Tagger.readEmbeddedTags(
        path,
      ).timeout(_embeddedTagReadTimeout);
    } on TimeoutException catch (e) {
      await AppLogger.write(
        'player',
        'embedded tag read timeout after '
            '${_embeddedTagReadTimeout.inSeconds}s: $e',
      );
      return null;
    } catch (e) {
      await AppLogger.write('player', 'embedded tag read failed: $e');
      return null;
    }
  }

}
