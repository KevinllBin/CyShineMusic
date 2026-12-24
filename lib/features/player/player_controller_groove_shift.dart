part of 'player_controller.dart';

// The extension remains in the PlayerController library so private playback
// state and request-token checks stay shared with the orchestrator.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
extension PlayerControllerGrooveShift on PlayerController {
  Future<void> _configureGrooveShift(bool enabled) async {
    try {
      await _audioHandler.setGrooveShiftEnabled(enabled);
      if (!mounted) return;
      _grooveShiftId = null;
      if (enabled) _scheduleGrooveShift();
    } catch (error) {
      unawaited(AppLogger.write('groove-shift', 'configure failed: $error'));
    }
  }

  void _scheduleGrooveShift() {
    if (!mounted ||
        _grooveShiftMixing ||
        state.loading ||
        _transportSuppressionToken != null) {
      return;
    }
    DownloadHistoryEntry? entry;
    final path = state.track?.localPath;
    if (_ref.read(settingsProvider).grooveShiftEnabled &&
        path != null &&
        state.duration > Duration.zero &&
        state.duration - state.position <= const Duration(seconds: 90)) {
      final index = _nextQueueIndex(automatic: true);
      if (index != null) {
        final candidate = _queue[index];
        final nextPath = candidate.savedPath;
        if (nextPath != null && isLocalAudioSourceAvailable(nextPath)) {
          entry = candidate;
        }
      }
    }
    final identity = entry == null
        ? null
        : '${state.track!.id}:${entry.id}:${entry.savedPath}';
    if (identity == _grooveShiftId) return;
    _grooveShiftId = identity;
    _grooveShiftEntry = entry;
    final id = identity == null ? null : 'mx-${++_grooveShiftSerial}';
    _grooveShiftNativeId = id;
    _traceGrooveShift('queue_prepare', {
      'transition': id,
      'nextEntry': entry?.id,
      'nextTitle': entry?.name,
    });
    unawaited(
      _audioHandler
          .setGrooveShiftNext(
            id: id,
            uri: entry == null ? null : localAudioSourceUri(entry.savedPath!),
          )
          .catchError((Object error) {
            unawaited(
              AppLogger.write('groove-shift', 'prepare failed: $error'),
            );
          }),
    );
  }

  void _traceGrooveShift(
    String action, [
    Map<String, Object?> fields = const {},
  ]) {
    unawaited(
      AppLogger.write(
        'groove-shift-ui',
        jsonEncode({
          'action': action,
          'track': state.track?.id,
          'title': state.track?.title,
          'queueIndex': _queueIndex,
          'positionMs': state.position.inMilliseconds,
          'durationMs': state.duration.inMilliseconds,
          'expectedTransition': _grooveShiftNativeId,
          'transportSuppressed': _transportSuppressionToken != null,
          ...fields,
        }),
      ),
    );
  }

  void _handleGrooveShift(Map<Object?, Object?> event) {
    if (!mounted) return;
    _traceGrooveShift('phase_received', {
      'phase': event['phase'],
      'transition': event['transitionId'],
      'source': event['sourceId'],
      'snapshotSeq': event['snapshotSeq'],
      'nativePositionMs': event['positionMs'],
      'nativeDurationMs': event['durationMs'],
      'accepted': event['transitionId'] == _grooveShiftNativeId,
    });
    if (event['transitionId'] != _grooveShiftNativeId) return;
    final phase = event['phase'];
    if (phase == 'reserve') {
      final index = _nextQueueIndex(automatic: true);
      if (_ref.read(settingsProvider).grooveShiftEnabled &&
          index != null &&
          _grooveShiftEntry != null &&
          _sameEntry(_queue[index], _grooveShiftEntry!)) {
        _grooveShiftMixing = true;
        unawaited(_audioHandler.confirmGrooveShift(_grooveShiftNativeId!));
      } else {
        unawaited(_audioHandler.cancelGrooveShift());
      }
    } else if (phase == 'handoff') {
      if (_transportSuppressionToken != null) return;
      final entry = _grooveShiftEntry;
      if (entry == null) return;
      final index = _queue.indexWhere((item) => _sameEntry(item, entry));
      if (index < 0) return;
      final token = Object();
      _requestToken = token;
      _queueIndex = index;
      _alignPlayOrderCursor(index);
      _currentMusic = entry.musicInfo;
      _currentQuality = Quality.tryFromCode(entry.qualityCode);
      _completionHandledForTrackId = null;
      final track = _trackFromHistory(entry);
      _audioHandler.adoptGrooveShiftTrack(_buildMediaItem(track), index);
      state = state
          .beginTrackLoading(
            nextTrack: track,
            canPlayPrevious: _canPlayPrevious,
            canPlayNext: _canPlayNext,
            queue: _queue,
            queueIndex: index,
          )
          .copyWith(
            loading: false,
            playing: _audioHandler.playing,
            position: _audioHandler.position,
            duration: _audioHandler.duration ?? Duration.zero,
            processingState: PlayerProcessingState.ready,
          );
      _traceGrooveShift('handoff_applied');
      _syncBluetoothMetadata(force: true);
      _persistFullSession();
      unawaited(_loadGrooveShiftMetadata(track, entry, token));
    } else if (phase == 'finished' || phase == 'cancelled') {
      _grooveShiftMixing = false;
      _grooveShiftId = null;
      _grooveShiftNativeId = null;
      _grooveShiftEntry = null;
    }
  }

  Future<void> _loadGrooveShiftMetadata(
    PlayerTrack track,
    DownloadHistoryEntry entry,
    Object token,
  ) async {
    final embedded = await _readEmbeddedTagsForLocal(track.localPath!);
    if (!mounted || !identical(_requestToken, token)) return;
    final resolved = embedded == null
        ? track
        : track.withEmbeddedTags(embedded);
    state = state.copyWith(track: resolved);
    _publishMediaMetadata(
      _buildMediaItem(resolved, duration: _audioHandler.duration),
    );
    unawaited(_publishEmbeddedArtworkAfterEntrance(resolved, token));
    final raw = embedded?.lyrics;
    if (raw != null && raw.trim().isNotEmpty) {
      final parsed = await compute(KaraokeLyricsParser.parseEmbedded, raw);
      if (!mounted || !identical(_requestToken, token)) return;
      state = state.copyWith(lyrics: parsed, lyricLoading: false);
      _syncBluetoothMetadata(force: true);
    } else if (entry.musicInfo != null) {
      await _loadLyricsForMusic(
        entry.musicInfo!,
        token,
        logPrefix: 'groove-shift lyric load',
      );
    } else {
      state = state.copyWith(lyricLoading: false);
    }
  }

  void _invalidateGrooveShift() {
    if (_grooveShiftId != null || _grooveShiftMixing) {
      _traceGrooveShift('invalidate');
    }
    _grooveShiftId = null;
    // Keep the identifier until cancellation is acknowledged: a playback-time
    // handoff may already be queued ahead of a transport command.
    _grooveShiftMixing = false;
    unawaited(_audioHandler.cancelGrooveShift());
  }

}
