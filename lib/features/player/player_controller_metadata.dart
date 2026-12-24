part of 'player_controller.dart';

// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member

extension PlayerControllerMetadata on PlayerController {
  Future<MediaItem> _mediaItemForTrack(
    PlayerTrack track, {
    Duration? duration,
  }) async {
    final embeddedArtwork = await _audioHandler.cacheArtwork(track.coverBytes);
    return _buildMediaItem(
      track,
      duration: duration,
      artUri: embeddedArtwork ?? _networkArtworkUri(track.coverUrl),
    );
  }

  Future<void> _publishEmbeddedArtworkAfterEntrance(
    PlayerTrack track,
    Object token,
  ) async {
    final bytes = track.coverBytes;
    if (bytes == null || bytes.isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 360));
    if (!identical(_requestToken, token)) return;
    final item = await _mediaItemForTrack(
      track,
      duration: _audioHandler.duration,
    );
    if (!identical(_requestToken, token)) return;
    _publishMediaMetadata(item);
  }

  MediaItem _mediaItemForHistoryEntry(DownloadHistoryEntry entry) {
    // Queue metadata is descriptive only. The selected item is validated in
    // _playQueueEntry, so avoid synchronously stat-ing every library file
    // while the player route is trying to render its first frame.
    final track = PlayerTrack.fromQueueEntry(entry, trustSavedPath: true);
    return _buildMediaItem(track, artUri: _networkArtworkUri(track.coverUrl));
  }

  MediaItem _buildMediaItem(
    PlayerTrack track, {
    Duration? duration,
    Uri? artUri,
  }) {
    final album = track.album.trim();
    final sourceDescription = [
      track.sourceLabel.trim(),
      track.qualityLabel.trim(),
    ].where((part) => part.isNotEmpty).join(' · ');
    return MediaItem(
      id: track.id,
      title: track.title.trim().isEmpty ? '未知歌曲' : track.title.trim(),
      artist: track.artist.trim().isEmpty ? '未知歌手' : track.artist.trim(),
      album: album.isEmpty ? null : album,
      duration: duration != null && duration > Duration.zero ? duration : null,
      artUri: artUri,
      artHeaders: CoverImageSource.headersFor(artUri?.toString()),
      displayTitle: track.title,
      displaySubtitle: track.artist,
      displayDescription: sourceDescription.isEmpty ? null : sourceDescription,
      extras: {
        'trackKind': track.kind.name,
        'source': track.sourceLabel,
        'quality': track.qualityLabel,
        VivoMusicMetadata.songTitleKey: track.title.trim().isEmpty
            ? '未知歌曲'
            : track.title.trim(),
        VivoMusicMetadata.songArtistKey: track.artist.trim().isEmpty
            ? '未知歌手'
            : track.artist.trim(),
        VivoMusicMetadata.lyricKey: track.id == state.track?.id
            ? _vivoLyricEncoder.encode(state.lyrics)
            : '',
      },
    );
  }

  void _publishMediaMetadata(MediaItem item) {
    _audioHandler.updateMediaMetadata(_withVivoLyrics(item));
    _bluetoothLyricMetadata.reset();
    _syncBluetoothMetadata(force: true);
  }

  void _syncBluetoothMetadata({bool force = false}) {
    if (!mounted) return;
    final track = state.track;
    final current = _audioHandler.currentMediaItem;
    if (track == null || current == null || current.id != track.id) return;

    final settings = _ref.read(settingsProvider);
    final canPublishLine =
        settings.bluetoothLyricEnabled &&
        state.playing &&
        !state.loading &&
        !state.buffering &&
        state.processingState != PlayerProcessingState.completed &&
        !state.lyrics.isEmpty;
    var lineIndex = -1;
    String? activeLine;
    if (canPublishLine) {
      lineIndex = state.lyrics.activeIndex(state.position);
      if (lineIndex >= 0 && lineIndex < state.lyrics.lines.length) {
        activeLine = state.lyrics.lines[lineIndex].text;
      }
    }
    final fullLyric = state.lyricInfo?.lyric.trim();
    try {
      final lrc = _vivoLyricEncoder.encode(state.lyrics);
      final item = _bluetoothLyricMetadata.next(
        current: current,
        track: track,
        lineIndex: lineIndex,
        lineLyricEnabled: settings.bluetoothLyricEnabled,
        fullLyricEnabled: settings.bluetoothFullLyricEnabled,
        activeLine: activeLine,
        fullLyric: fullLyric,
        force: force || current.extras?[VivoMusicMetadata.lyricKey] != lrc,
      );
      if (item == null) return;
      _audioHandler.updateMediaMetadata(_withVivoLyrics(item));
    } catch (error) {
      _bluetoothLyricMetadata.reset();
      unawaited(
        AppLogger.write('player', 'bluetooth lyric metadata failed: $error'),
      );
    }
  }

  MediaItem _withVivoLyrics(MediaItem item) {
    final lrc = item.id == state.track?.id
        ? _vivoLyricEncoder.encode(state.lyrics)
        : '';
    if (item.extras?[VivoMusicMetadata.lyricKey] == lrc) return item;
    return preserveMediaItemArtHeaders(
      item,
      item.copyWith(extras: {...?item.extras, VivoMusicMetadata.lyricKey: lrc}),
    );
  }

  Uri? _networkArtworkUri(String? value) {
    final normalized = CoverImageSource.normalizeUrl(value, size: 500)?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    final candidate = normalized.startsWith('//')
        ? 'https:$normalized'
        : normalized;
    final uri = Uri.tryParse(candidate);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return uri;
  }

  void _publishPlaybackMode() {
    _audioHandler.updatePlaybackModes(
      repeatMode: state.playbackMode == PlayerPlaybackMode.repeatOne
          ? AudioServiceRepeatMode.one
          : AudioServiceRepeatMode.all,
      shuffleMode: state.playbackMode == PlayerPlaybackMode.shuffle
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none,
    );
  }

  Future<void> _handleSystemRepeatMode(
    AudioServiceRepeatMode repeatMode,
  ) async {
    final next = repeatMode == AudioServiceRepeatMode.one
        ? PlayerPlaybackMode.repeatOne
        : state.playbackMode == PlayerPlaybackMode.shuffle
        ? PlayerPlaybackMode.shuffle
        : PlayerPlaybackMode.sequence;
    setPlaybackMode(next);
    _publishPlaybackMode();
  }

  Future<void> _handleSystemShuffleMode(
    AudioServiceShuffleMode shuffleMode,
  ) async {
    final next = shuffleMode == AudioServiceShuffleMode.none
        ? state.playbackMode == PlayerPlaybackMode.shuffle
              ? PlayerPlaybackMode.sequence
              : state.playbackMode
        : PlayerPlaybackMode.shuffle;
    setPlaybackMode(next);
    _publishPlaybackMode();
  }

  Future<void> _handleVivoLoopMode(int mode) async {
    final next = VivoMusicMetadata.playbackModeFor(mode);
    if (next == null) return;
    setPlaybackMode(next);
    _publishPlaybackMode();
  }

}
