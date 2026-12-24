part of 'player_controller.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

extension PlayerControllerSession on PlayerController {
  void _hydrateRestoredSession(PlayerSessionSnapshot snapshot) {
    _queuePlaylistId = snapshot.queuePlaylistId;
    final restoredTrack = _playerTrackFromPersisted(snapshot.track);
    final savedQueueEntry =
        snapshot.queueIndex >= 0 && snapshot.queueIndex < snapshot.queue.length
        ? snapshot.queue[snapshot.queueIndex]
        : null;
    _queue = _playableQueue(
      snapshot.queue.where(_isPlayableEntry).toList(growable: false),
    );
    _queueIndex = savedQueueEntry == null
        ? -1
        : _queue.indexWhere((entry) => _sameEntry(entry, savedQueueEntry));
    if (_queueIndex < 0) {
      _queueIndex = _queue.indexWhere(
        (entry) => _entryMatchesTrack(entry, restoredTrack, snapshot.music),
      );
    }

    _currentMusic = snapshot.music;
    _currentQuality = _qualityForSnapshot(snapshot, restoredTrack);
    final playbackMode = _playbackModeFromCode(snapshot.playbackModeCode);
    final restoredDuration = snapshot.duration;
    final restoredPosition =
        restoredDuration > Duration.zero && snapshot.position > restoredDuration
        ? restoredDuration
        : snapshot.position;
    state = PlayerState(
      track: restoredTrack,
      loading: true,
      lyricLoading: true,
      playing: false,
      position: restoredPosition,
      duration: restoredDuration,
      processingState: PlayerProcessingState.loading,
      queue: _queue,
      queueIndex: _queueIndex,
      playbackMode: playbackMode,
    );
    _rebuildPlayOrder(anchorIndex: _queueIndex);
    _publishPlaybackMode();
    _syncQueueAvailability();
  }

  Future<void> _restorePersistedSession(
    PlayerSessionSnapshot snapshot, {
    bool autoPlay = false,
    bool showErrors = false,
  }) async {
    if (!identical(_pendingRestoredSession, snapshot)) return;
    final restoredTrack = _playerTrackFromPersisted(snapshot.track);
    final quality = _qualityForSnapshot(snapshot, restoredTrack);
    bool restored;

    if (restoredTrack.isLocal) {
      final path = restoredTrack.localPath?.trim();
      if (path != null &&
          path.isNotEmpty &&
          isLocalAudioSourceAvailable(path)) {
        restored = await _playLocal(
          restoredTrack,
          fallbackMusic: snapshot.music,
          autoPlay: autoPlay,
          initialPosition: snapshot.position,
          showErrors: showErrors,
        );
      } else if (snapshot.music != null) {
        restored = await _playRemoteMusic(
          snapshot.music!,
          quality: quality,
          autoPlay: autoPlay,
          initialPosition: snapshot.position,
          restoredTrack: PlayerTrack.fromMusic(
            music: snapshot.music!,
            quality: quality ?? snapshot.music!.bestQuality,
            url: '',
            coverUrl: restoredTrack.coverUrl,
          ),
          showErrors: showErrors,
        );
      } else {
        await AppLogger.write(
          'player',
          'discard restored local track because the file no longer exists: '
              '${restoredTrack.localPath}',
        );
        if (!identical(_pendingRestoredSession, snapshot)) return;
        _discardInvalidRestoredSession();
        return;
      }
    } else {
      final music = snapshot.music;
      if (music == null) {
        await AppLogger.write(
          'player',
          'discard restored remote track without MusicInfo: '
              '${restoredTrack.id}',
        );
        if (!identical(_pendingRestoredSession, snapshot)) return;
        _discardInvalidRestoredSession();
        return;
      }
      restored = await _playRemoteMusic(
        music,
        quality: quality,
        autoPlay: autoPlay,
        initialPosition: snapshot.position,
        restoredTrack: restoredTrack,
        showErrors: showErrors,
      );
    }

    if (restored && identical(_pendingRestoredSession, snapshot)) {
      _pendingRestoredSession = null;
    }
  }

  void _discardInvalidRestoredSession() {
    _pendingRestoredSession = null;
    _requestToken = Object();
    _transportSuppressionToken = null;
    _currentMusic = null;
    _currentQuality = null;
    _clearQueue(syncState: false);
    state = const PlayerState();
    _publishPlaybackMode();
    _syncQueueAvailability();
    _queueStoreOperation(_sessionStore.clear);
  }

  Future<void> _seekAfterRestore(Duration requested, Object token) async {
    if (requested <= Duration.zero || !identical(_requestToken, token)) return;
    final duration = _audioHandler.duration;
    final target =
        duration != null && duration > Duration.zero && requested > duration
        ? duration
        : requested;
    try {
      await _audioHandler.seek(target);
    } catch (error, stackTrace) {
      await AppLogger.write(
        'player',
        'seek after restore non-fatal error target=${target.inMilliseconds}ms: $error\n'
            '$stackTrace',
      );
    }
  }

  void _schedulePositionCheckpoint() {
    if (state.track == null || _positionCheckpointTimer != null) return;
    _positionCheckpointTimer = Timer(_positionCheckpointInterval, () {
      _positionCheckpointTimer = null;
      _persistPositionCheckpoint();
    });
  }

  void _persistFullSession() {
    final track = state.track;
    if (track == null) return;
    final revision = ++_snapshotRevision;
    final snapshot = PlayerSessionSnapshot(
      track: _persistedTrackFromPlayer(track),
      music: _currentMusic,
      qualityCode:
          _currentQuality?.code ??
          Quality.tryFromCode(track.qualityLabel)?.code,
      position: state.position,
      duration: state.duration,
      queue: _queue,
      queueIndex: _queueIndex,
      queuePlaylistId: _queuePlaylistId,
      playbackModeCode: state.playbackMode.name,
    );
    // The structural snapshot already includes the current position and duration.
    _queueStoreOperation(() async {
      if (revision == _snapshotRevision) {
        await _sessionStore.writeSnapshot(snapshot);
      }
    });
  }

  void _persistPositionCheckpoint() {
    _positionCheckpointTimer?.cancel();
    _positionCheckpointTimer = null;
    final checkpoint = _checkpointForCurrentTrack();
    if (checkpoint == null) return;
    _queueStoreOperation(() => _sessionStore.writeCheckpoint(checkpoint));
  }

  PlayerSessionCheckpoint? _checkpointForCurrentTrack() {
    final track = state.track;
    if (track == null) return null;
    return PlayerSessionCheckpoint(
      trackId: track.id,
      position: state.position,
      duration: state.duration,
    );
  }

  void _queueStoreOperation(Future<void> Function() operation) {
    _persistChain = _persistChain.then((_) async {
      try {
        await operation();
      } catch (error) {
        await AppLogger.write('player', 'persist session failed: $error');
      }
    });
  }

  PlayerTrack _playerTrackFromPersisted(PersistedPlayerTrack track) {
    return PlayerTrack(
      id: track.id,
      kind: track.kindCode == PlayerTrackKind.localFile.name
          ? PlayerTrackKind.localFile
          : PlayerTrackKind.remote,
      title: track.title,
      artist: track.artist,
      album: track.album,
      sourceLabel: track.sourceLabel,
      qualityLabel: track.qualityLabel,
      coverUrl: track.coverUrl,
      localPath: track.localPath,
    );
  }

  PersistedPlayerTrack _persistedTrackFromPlayer(PlayerTrack track) {
    return PersistedPlayerTrack(
      id: track.id,
      kindCode: track.kind.name,
      title: track.title,
      artist: track.artist,
      album: track.album,
      sourceLabel: track.sourceLabel,
      qualityLabel: track.qualityLabel,
      coverUrl: track.coverUrl,
      localPath: track.localPath,
    );
  }

  bool _entryMatchesTrack(
    DownloadHistoryEntry entry,
    PlayerTrack track,
    MusicInfo? music,
  ) {
    final path = track.localPath?.trim();
    if (path != null && path.isNotEmpty && entry.savedPath?.trim() == path) {
      return true;
    }
    if (music == null || music.id.isEmpty) return false;
    return entry.sourceCode == music.source.code && entry.musicId == music.id;
  }

  Quality? _qualityForSnapshot(
    PlayerSessionSnapshot snapshot,
    PlayerTrack track,
  ) {
    final stored = snapshot.qualityCode;
    return stored == null
        ? Quality.tryFromCode(track.qualityLabel)
        : Quality.tryFromCode(stored);
  }

  PlayerPlaybackMode _playbackModeFromCode(String code) {
    for (final mode in PlayerPlaybackMode.values) {
      if (mode.name == code) return mode;
    }
    return PlayerPlaybackMode.sequence;
  }

}
