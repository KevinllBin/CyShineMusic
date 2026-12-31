part of 'player_controller.dart';

// These methods remain part of PlayerController's library so they can share
// its request-token and protected StateNotifier state without introducing
// another public state owner.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

extension PlayerControllerQueue on PlayerController {
  Future<void> _playFromHistory(DownloadHistoryEntry entry) async {
    _resetFailureBudget();
    _pendingRestoredSession = null;
    _setQueueForEntry(entry);
    await _playLocal(_trackFromHistory(entry), fallbackMusic: entry.musicInfo);
  }

  /// Library rows often already have a thumbnail in the shared embedded-art
  /// cache. Reuse it at the moment the transition starts so the Windows vinyl
  /// handoff never waits for a second disk read and image decode.
  PlayerTrack _trackFromHistory(DownloadHistoryEntry entry) {
    final path = entry.savedPath?.trim();
    return PlayerTrack.fromHistory(
      entry,
      coverBytes: path == null || path.isEmpty
          ? null
          : EmbeddedArtworkCache.peek(path),
    );
  }

  Future<void> _playFromHistoryQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> queue,
  ) {
    return _playFromQueue(entry, queue);
  }

  Future<void> _playFromPlaylistQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> queue, {
    String? playlistId,
  }) {
    return _playFromQueue(entry, queue, playlistId: playlistId);
  }

  /// Plays one song while retaining the queue, inserting after the current
  /// song only when it is not already queued.
  Future<void> _playSingleQueueEntry(DownloadHistoryEntry entry) {
    if (!_isPlayableEntry(entry)) {
      state = state.copyWith(error: '歌曲不可播放');
      return Future<void>.value();
    }
    _resetFailureBudget();
    final wasPendingRestore = _pendingRestoredSession != null;
    _pendingRestoredSession = null;
    var index = _queue.indexWhere((item) => _sameEntry(item, entry));
    if (index < 0) {
      index = _hasCurrentQueueTrack ? _queueIndex + 1 : 0;
      _queue = List<DownloadHistoryEntry>.of(_queue)..insert(index, entry);
    } else if (!_isPlayableEntry(_queue[index])) {
      // A missing local file can still be played using the search metadata.
      _queue = List<DownloadHistoryEntry>.of(_queue)..[index] = entry;
    }
    return _playQueueIndex(
      index,
      resetPlayOrder: true,
      allowRestartCurrent: !wasPendingRestore,
    );
  }

  /// Replaces a playlist queue after its remaining tracks finish loading,
  /// without restarting or seeking the active track.
  ///
  /// The replacement is ignored when the user has switched or edited the
  /// queue since [expectedQueue] began loading.
  bool _expandPlaylistQueue({
    required List<DownloadHistoryEntry> expectedQueue,
    required List<DownloadHistoryEntry> expandedQueue,
  }) {
    final expected = _playableQueue(expectedQueue);
    if (!_hasSameQueueIdentity(_queue, expected)) return false;

    final expanded = _playableQueue(expandedQueue);
    if (expanded.length < _queue.length) return false;
    if (expanded.length == _queue.length) return true;

    final current = _hasCurrentQueueTrack ? _queue[_queueIndex] : null;
    final nextIndex = current == null
        ? -1
        : expanded.indexWhere((entry) => _sameEntry(entry, current));
    if (current != null && nextIndex < 0) return false;

    _queue = expanded;
    _queueIndex = nextIndex;
    _rebuildPlayOrder(anchorIndex: _queueIndex);
    _syncQueueAvailability();
    _persistFullSession();
    return true;
  }

  Future<void> _playFromQueue(
    DownloadHistoryEntry entry,
    List<DownloadHistoryEntry> queue, {
    String? playlistId,
  }) async {
    _resetFailureBudget();
    _pendingRestoredSession = null;
    _queuePlaylistId = playlistId;
    _queue = _playableQueue(queue);
    _queueIndex = _queue.indexWhere((item) => _sameEntry(item, entry));
    if (_queueIndex < 0 && _isPlayableEntry(entry)) {
      _queue = [entry, ..._queue];
      _queueIndex = 0;
    }
    _rebuildPlayOrder(anchorIndex: _queueIndex);
    if (_queueIndex < 0) {
      state = state.copyWith(error: '歌曲不可播放');
      return;
    }
    await _playQueueEntry(_queue[_queueIndex]);
  }

  Future<void> _playFromFile(String path) async {
    if (!isLocalAudioSourceAvailable(path)) {
      state = state.copyWith(error: '文件不存在');
      return;
    }
    await playSingleQueueEntry(_entryForLocalFile(path));
  }

  DownloadHistoryEntry _entryForLocalFile(String path) {
    for (final item in _ref.read(downloadHistoryProvider)) {
      if (item.isCompleted && _sameLocalPath(item.savedPath, path)) {
        return item;
      }
    }
    final track = PlayerTrack.fromFile(path);
    return DownloadHistoryEntry(
      id: 'file:$path',
      musicId: path,
      name: track.title,
      singer: track.artist,
      albumName: track.album,
      sourceCode: MusicSource.all.code,
      qualityCode: track.qualityLabel,
      status: DownloadHistoryStatus.completed,
      createdAt: DateTime.now(),
      savedPath: path,
    );
  }

  Future<void> _enqueueNext(DownloadHistoryEntry entry) async {
    if (!_isPlayableEntry(entry)) {
      state = state.copyWith(error: '文件不存在');
      return;
    }
    final current = _hasCurrentQueueTrack ? _queue[_queueIndex] : null;
    final next = _queue.where((item) => !_sameEntry(item, entry)).toList();
    final currentIndex = current == null
        ? -1
        : next.indexWhere((item) => _sameEntry(item, current));
    final insertAt = currentIndex >= 0
        ? (currentIndex + 1).clamp(0, next.length)
        : 0;
    next.insert(insertAt, entry);
    _queue = next;
    _queueIndex = current == null
        ? -1
        : _queue.indexWhere((item) => _sameEntry(item, current));
    final forcedNextIndex = current != null && !_sameEntry(current, entry)
        ? insertAt
        : null;
    _rebuildPlayOrder(
      anchorIndex: _queueIndex,
      forcedNextIndex: forcedNextIndex,
    );
    _syncQueueAvailability();
    _persistFullSession();
  }

  Future<void> _removeQueueEntry(DownloadHistoryEntry entry) async {
    if (identical(_grooveShiftEntry, entry)) {
      // Cancellation may deliver a handoff that has already happened. Resolve
      // the current index after that event so we remove the right song.
      await _audioHandler.cancelGrooveShift();
      if (!mounted) return;
    }
    final index = _queue.indexOf(entry);
    if (index < 0) return;
    final removingCurrent = index == _queueIndex;
    if (removingCurrent &&
        (state.loading || _transportSuppressionToken != null)) {
      return;
    }
    final replacement = removingCurrent ? _nextPlayableQueueIndex() : null;
    int shiftedIndex(int oldIndex) =>
        oldIndex > index ? oldIndex - 1 : oldIndex;

    _queue = List<DownloadHistoryEntry>.of(_queue)..removeAt(index);
    _playOrder = [
      for (final oldIndex in _playOrder)
        if (oldIndex != index) shiftedIndex(oldIndex),
    ];
    if (_queue.isEmpty) _queuePlaylistId = null;

    if (!removingCurrent) {
      _queueIndex = shiftedIndex(_queueIndex);
      if (_hasCurrentQueueTrack) _alignPlayOrderCursor(_queueIndex);
      _syncQueueAvailability();
      _persistFullSession();
      return;
    }

    if (replacement == null) return _stopRemovedTrack();

    _resetFailureBudget();
    final playback = _playQueueIndex(
      shiftedIndex(replacement),
      autoPlay: _audioHandler.playing,
    );
    _syncQueueAvailability();
    _persistFullSession();
    return playback;
  }

  Future<void> _removeStandaloneTrack(String trackId) {
    if (_queue.isNotEmpty ||
        state.track?.id != trackId ||
        state.loading ||
        _transportSuppressionToken != null) {
      return Future<void>.value();
    }
    return _stopRemovedTrack();
  }

  /// Clears the entire playback queue and stops playback in a single atomic
  /// state transition and persistence write.
  Future<void> _clearQueueRequest() {
    if (_queue.isEmpty && state.track == null && !state.loading) {
      return Future<void>.value();
    }
    _clearQueue(syncState: false);
    return _stopRemovedTrack();
  }

  /// Stops playback and frees native file handles before deleting local files
  /// on desktop platforms (especially Windows, which locks open files).
  ///
  /// Returns whether a matching track was actively playing before stopping.
  Future<bool> _releaseLocalPathsBeforeDelete(
    Set<String> targetKeys, {
    required String Function(String) pathKey,
  }) async {
    if (targetKeys.isEmpty) return false;
    bool matchesPath(String? path) =>
        path != null && path.isNotEmpty && targetKeys.contains(pathKey(path));

    if (matchesPath(_grooveShiftEntry?.savedPath)) {
      await _audioHandler.cancelGrooveShift();
      if (!mounted) return false;
    }

    if (!matchesPath(state.track?.localPath)) return false;

    final wasPlaying = state.playing || _audioHandler.playing;
    final token = Object();
    _requestToken = token;
    _transportSuppressionToken = token;
    _cancelNetworkResume();
    _resetStallRecovery();
    _positionCheckpointTimer?.cancel();
    _positionCheckpointTimer = null;
    try {
      await _audioHandler.stop();
    } catch (error) {
      unawaited(AppLogger.write('player', 'stop before local delete: $error'));
    }
    if (!mounted || !identical(_requestToken, token)) return false;
    _endTransportSuppression(token);
    state = state.copyWith(playing: false);
    return wasPlaying;
  }

  /// Removes deleted local files from the playback queue and advances or stops
  /// playback if the currently loaded track was deleted.
  Future<void> _removeDeletedLocalPaths(
    Set<String> deletedKeys, {
    required String Function(String) pathKey,
    bool resumeIfCurrentRemoved = false,
  }) async {
    if (deletedKeys.isEmpty) return;
    bool matchesPath(String? path) =>
        path != null && path.isNotEmpty && deletedKeys.contains(pathKey(path));

    final currentDeleted = matchesPath(state.track?.localPath);
    if (_queue.isEmpty) {
      if (currentDeleted) {
        await _stopRemovedTrack();
      }
      return;
    }

    final removedIndices = <int>{};
    for (var i = 0; i < _queue.length; i++) {
      if (matchesPath(_queue[i].savedPath)) {
        removedIndices.add(i);
      }
    }
    if (removedIndices.isEmpty && !currentDeleted) return;

    final removingCurrent =
        currentDeleted ||
        (_queueIndex >= 0 && removedIndices.contains(_queueIndex));

    int? replacementOldIndex;
    if (removingCurrent && _playOrder.isNotEmpty) {
      final start = _playOrderCursor >= 0 ? _playOrderCursor + 1 : 0;
      for (var offset = 0; offset < _playOrder.length; offset++) {
        final candidate = _playOrder[(start + offset) % _playOrder.length];
        if (!removedIndices.contains(candidate) &&
            _isPlayableEntry(_queue[candidate])) {
          replacementOldIndex = candidate;
          break;
        }
      }
    }

    final oldToNew = <int, int>{};
    final nextQueue = <DownloadHistoryEntry>[];
    for (var i = 0; i < _queue.length; i++) {
      if (removedIndices.contains(i)) continue;
      oldToNew[i] = nextQueue.length;
      nextQueue.add(_queue[i]);
    }
    _queue = nextQueue;
    _playOrder = [for (final oldIndex in _playOrder) ?oldToNew[oldIndex]];
    if (_queue.isEmpty) _queuePlaylistId = null;

    if (!removingCurrent) {
      _queueIndex = oldToNew[_queueIndex] ?? -1;
      if (_hasCurrentQueueTrack) _alignPlayOrderCursor(_queueIndex);
      _syncQueueAvailability();
      _persistFullSession();
      return;
    }

    final mappedReplacement = replacementOldIndex == null
        ? null
        : oldToNew[replacementOldIndex];
    if (mappedReplacement == null) {
      return _stopRemovedTrack();
    }

    _resetFailureBudget();
    final playback = _playQueueIndex(
      mappedReplacement,
      autoPlay: resumeIfCurrentRemoved || _audioHandler.playing,
    );
    _syncQueueAvailability();
    _persistFullSession();
    return playback;
  }

  Future<void> _stopRemovedTrack() async {
    _preloader?.clear();
    _invalidateSource = null;
    final token = Object();
    _requestToken = token;
    _transportSuppressionToken = token;
    _pendingRestoredSession = null;
    _currentMusic = null;
    _currentQuality = null;
    _queueIndex = -1;
    _playOrder = const [];
    _playOrderCursor = -1;
    _cancelNetworkResume();
    _resetStallRecovery();
    _positionCheckpointTimer?.cancel();
    _positionCheckpointTimer = null;

    final stopping = _audioHandler.clearCurrentTrack();
    state = PlayerState(playbackMode: state.playbackMode);
    _syncQueueAvailability();
    _queueStoreOperation(_sessionStore.clear);
    try {
      await stopping;
    } catch (error) {
      unawaited(AppLogger.write('player', 'stop after queue removal: $error'));
    }
    if (!identical(_requestToken, token)) return;
    _endTransportSuppression(token);
  }

  bool get _queueNavigationBlocked =>
      (state.loading || _transportSuppressionToken != null) &&
      (defaultTargetPlatform != TargetPlatform.windows ||
          !_hasCurrentQueueTrack ||
          _queue.length < 2);

  Future<void> _playPrevious() {
    if (_queueNavigationBlocked) {
      return Future<void>.value();
    }
    _resetFailureBudget();
    final previousIndex = _previousQueueIndex;
    if (previousIndex == null) {
      return state.track == null
          ? Future<void>.value()
          : _restartCurrentTrack();
    }
    return _playQueueIndex(previousIndex);
  }

  Future<void> _playNext() {
    if (_queueNavigationBlocked) {
      return Future<void>.value();
    }
    _resetFailureBudget();
    final nextIndex = _nextQueueIndex();
    if (nextIndex == null) {
      return state.track == null
          ? Future<void>.value()
          : _restartCurrentTrack();
    }
    return _playQueueIndex(nextIndex);
  }

  Future<void> _playQueueItem(int index) {
    if (_queueNavigationBlocked || (state.loading && index == _queueIndex)) {
      return Future<void>.value();
    }
    _resetFailureBudget();
    return _playQueueIndex(index, resetPlayOrder: true);
  }

  List<DownloadHistoryEntry> _playableQueue(
    List<DownloadHistoryEntry> entries,
  ) {
    final out = <DownloadHistoryEntry>[];
    final seen = <String>{};
    for (final entry in entries) {
      if (!_isQueueCandidate(entry)) continue;
      final path = entry.savedPath?.trim();
      final key = path != null && path.isNotEmpty
          ? 'file:$path'
          : entry.musicId.isNotEmpty
          ? 'music:${entry.sourceCode}:${entry.musicId}'
          : entry.id;
      if (seen.add(key)) out.add(entry);
    }
    return out;
  }

  bool _isPlayableEntry(DownloadHistoryEntry entry) {
    if (!entry.isCompleted) return false;
    final path = entry.savedPath;
    if (path != null && path.isNotEmpty && isLocalAudioSourceAvailable(path)) {
      return true;
    }
    return entry.musicInfo != null;
  }

  bool _isQueueCandidate(DownloadHistoryEntry entry) {
    if (!entry.isCompleted) return false;
    final path = entry.savedPath?.trim();
    return (path != null && path.isNotEmpty) || entry.musicInfo != null;
  }

  void _updateCurrentQueueEntryMetadata(PlayerTrack resolvedTrack) {
    if (!_hasCurrentQueueTrack) return;
    final current = _queue[_queueIndex];
    if (current.musicJson != null ||
        !_sameLocalPath(current.savedPath, resolvedTrack.localPath)) {
      return;
    }
    if (current.name == resolvedTrack.title &&
        current.singer == resolvedTrack.artist &&
        current.albumName == resolvedTrack.album) {
      return;
    }
    final nextQueue = List<DownloadHistoryEntry>.of(_queue);
    nextQueue[_queueIndex] = DownloadHistoryEntry(
      id: current.id,
      musicId: current.musicId,
      name: resolvedTrack.title,
      singer: resolvedTrack.artist,
      albumName: resolvedTrack.album,
      sourceCode: current.sourceCode,
      qualityCode: current.qualityCode,
      status: current.status,
      createdAt: current.createdAt,
      modifiedAt: current.modifiedAt,
      savedPath: current.savedPath,
      message: current.message,
      picUrl: current.picUrl,
      sizeBytes: current.sizeBytes,
      musicJson: current.musicJson,
    );
    _queue = nextQueue;
    state = state.copyWith(
      queue: List<DownloadHistoryEntry>.unmodifiable(_queue),
    );
  }

  bool _sameLocalPath(String? a, String? b) {
    final left = a?.trim();
    final right = b?.trim();
    if (left == null || left.isEmpty || right == null || right.isEmpty) {
      return false;
    }
    if (left == right) return true;
    if (defaultTargetPlatform == TargetPlatform.windows &&
        !isContentLocation(left) &&
        !isContentLocation(right)) {
      return normalizeStorageLocation(left).toLowerCase() ==
          normalizeStorageLocation(right).toLowerCase();
    }
    return false;
  }

  bool _sameEntry(DownloadHistoryEntry a, DownloadHistoryEntry b) {
    if (a.id == b.id) return true;
    if (_sameLocalPath(a.savedPath, b.savedPath)) return true;
    return a.sourceCode == b.sourceCode &&
        a.musicId.isNotEmpty &&
        a.musicId == b.musicId;
  }

  bool _hasSameQueueIdentity(
    List<DownloadHistoryEntry> first,
    List<DownloadHistoryEntry> second,
  ) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index].id != second[index].id) return false;
    }
    return true;
  }

  void _clearQueue({bool syncState = true}) {
    _queuePlaylistId = null;
    _queue = const [];
    _queueIndex = -1;
    _playOrder = const [];
    _playOrderCursor = -1;
    if (syncState) _syncQueueAvailability();
  }

  void _rebuildPlayOrder({required int anchorIndex, int? forcedNextIndex}) {
    _reservedShuffleNext = null;
    if (anchorIndex < 0 || anchorIndex >= _queue.length) {
      _playOrder = const [];
      _playOrderCursor = -1;
      return;
    }
    if (state.playbackMode == PlayerPlaybackMode.shuffle) {
      final hasForcedNext =
          forcedNextIndex != null &&
          forcedNextIndex >= 0 &&
          forcedNextIndex < _queue.length &&
          forcedNextIndex != anchorIndex;
      final remaining = [
        for (var index = 0; index < _queue.length; index++)
          if (index != anchorIndex &&
              (!hasForcedNext || index != forcedNextIndex))
            index,
      ]..shuffle(_random);
      _playOrder = [
        anchorIndex,
        if (hasForcedNext) forcedNextIndex,
        ...remaining,
      ];
      _playOrderCursor = 0;
      return;
    }
    _playOrder = List<int>.generate(_queue.length, (index) => index);
    _playOrderCursor = anchorIndex;
  }

  void _alignPlayOrderCursor(int index) {
    if (_playOrder.length != _queue.length || !_playOrder.contains(index)) {
      _rebuildPlayOrder(anchorIndex: index);
      return;
    }
    _playOrderCursor = _playOrder.indexOf(index);
  }

  bool get _hasCurrentQueueTrack =>
      _queueIndex >= 0 && _queueIndex < _queue.length;

  bool get _canPlayPrevious {
    if (!_hasCurrentQueueTrack) return state.track != null;
    return _queue.isNotEmpty;
  }

  bool get _canPlayNext {
    if (!_hasCurrentQueueTrack) return state.track != null;
    return _queue.isNotEmpty;
  }

  int? get _previousQueueIndex {
    if (!_hasCurrentQueueTrack || _queue.isEmpty) return null;
    if (state.playbackMode == PlayerPlaybackMode.shuffle) {
      if (_playOrder.isEmpty) {
        _rebuildPlayOrder(anchorIndex: _queueIndex);
      }
      if (_playOrderCursor > 0) {
        return _playOrder[_playOrderCursor - 1];
      }
      return _playOrder.isEmpty ? _queueIndex : _playOrder.last;
    }
    return _queueIndex > 0 ? _queueIndex - 1 : _queue.length - 1;
  }

  int? _nextQueueIndex({bool automatic = false, bool peek = false}) {
    if (_queue.isEmpty) return null;
    if (!_hasCurrentQueueTrack) return state.track == null ? null : 0;
    if (automatic && state.playbackMode == PlayerPlaybackMode.repeatOne) {
      return _queueIndex;
    }
    if (state.playbackMode == PlayerPlaybackMode.shuffle) {
      if (_queue.length == 1) return _queueIndex;
      if (_playOrderCursor + 1 < _playOrder.length) {
        return _playOrder[_playOrderCursor + 1];
      }
      // At the end of a shuffle cycle, looking ahead must not change the
      // previous-song order. Reserve one choice until the actual advance.
      if (peek) {
        return _reservedShuffleNext ??=
            (_queueIndex + 1 + _random.nextInt(_queue.length - 1)) %
            _queue.length;
      }
      _rebuildPlayOrder(
        anchorIndex: _queueIndex,
        forcedNextIndex: _reservedShuffleNext,
      );
      return _playOrder.length > 1 ? _playOrder[1] : _queueIndex;
    }
    return _queueIndex + 1 < _queue.length ? _queueIndex + 1 : 0;
  }

  int? _nextPlayableQueueIndex() {
    final next = _nextQueueIndex();
    if (next == null || next == _queueIndex) return null;
    if (_isPlayableEntry(_queue[next])) return next;

    final start = _playOrder.indexOf(next);
    for (var offset = 1; offset < _playOrder.length; offset++) {
      final index = _playOrder[(start + offset) % _playOrder.length];
      if (index != _queueIndex && _isPlayableEntry(_queue[index])) return index;
    }
    return null;
  }

  void _scheduleNextTrack() {
    if (state.loading || _transportSuppressionToken != null) return;
    final remaining = state.duration - state.position;
    if (_queue.length < 2 ||
        state.playbackMode == PlayerPlaybackMode.repeatOne ||
        remaining > const Duration(seconds: 15)) {
      _preloader?.clear();
      return;
    }
    if (!state.playing ||
        remaining <= Duration.zero ||
        _audioHandler.isOffline ||
        _pausedBySleepTimer) {
      return;
    }
    final index = _nextQueueIndex(automatic: true, peek: true);
    if (index == null || index == _queueIndex) return;
    _nextTrack.prepare(
      _queue[index],
      _ref.read(playerUrlResolverProvider),
      _ref.read(settingsProvider).onlinePlaybackQuality,
    );
  }

  int? _nextQueueIndexAfterFailure() {
    if (_queue.isEmpty) return null;
    if (!_hasCurrentQueueTrack) return 0;
    // Failure skips repeat-one, but never wraps or reshuffles at the end.
    if (state.playbackMode == PlayerPlaybackMode.shuffle) {
      return _playOrderCursor + 1 < _playOrder.length
          ? _playOrder[_playOrderCursor + 1]
          : null;
    }
    return _queueIndex + 1 < _queue.length ? _queueIndex + 1 : null;
  }

  void _syncQueueAvailability() {
    if (!mounted) return;
    _invalidateGrooveShift();
    final index = _hasCurrentQueueTrack ? _queueIndex : null;
    if (!identical(_publishedQueue, _queue) ||
        _publishedQueueMode != state.playbackMode) {
      _reservedShuffleNext = null;
      _preloader?.clear();
      _publishedQueue = _queue;
      _publishedQueueMode = state.playbackMode;
      _audioHandler.publishQueue(
        _queue.map(_mediaItemForHistoryEntry).toList(growable: false),
        currentIndex: index,
      );
    } else {
      _audioHandler.updateQueueIndex(index);
    }
    state = state.copyWith(
      canPlayPrevious: _canPlayPrevious,
      canPlayNext: _canPlayNext,
      queue: _queue,
      queueIndex: _queueIndex,
    );
    _scheduleNextTrack();
  }
}
