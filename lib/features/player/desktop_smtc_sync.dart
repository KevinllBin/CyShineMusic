import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../core/services/desktop_window_service.dart';
import 'player_models.dart';

/// Synchronizes [PlayerState] and resolved artwork to Windows System Media
/// Transport Controls (SMTC) via [DesktopWindowService].
class DesktopSmtcSync {
  DesktopSmtcSync({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const int timelineDriftThresholdMs = 1500;

  final DateTime Function() _now;
  Object? _lastStateSignature;
  ImageProvider? _artwork;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  int _coverRevision = 0;

  String? _lastTimelineTrackId;
  int _lastTimelineDurationMs = -1;
  int _lastTimelinePositionMs = 0;
  bool _lastTimelinePlaying = false;
  bool _lastTimelineLoading = false;
  bool _lastTimelineCompleted = false;
  DateTime? _lastTimelineAt;

  void sync(PlayerState player, {ImageProvider? artwork}) {
    final hasTrack = player.hasTrack;
    final track = player.track;
    final completed = player.processingState == PlayerProcessingState.completed;
    final title = hasTrack ? track!.title.trim() : '';
    final artist = hasTrack ? track!.artist.trim() : '';
    final album = hasTrack ? track!.album.trim() : '';

    final signature = (
      hasTrack,
      player.playing,
      player.loading,
      completed,
      player.canPlayPrevious,
      player.canPlayNext,
      track?.id,
      title,
      artist,
      album,
    );
    final nextArtwork = hasTrack ? artwork : null;
    final coverChanged = hasTrack ? (artwork != _artwork) : (_artwork != null);

    if (_lastStateSignature != signature || coverChanged) {
      _lastStateSignature = signature;
      unawaited(
        DesktopWindowService.updateSystemMediaControls(
          hasTrack: hasTrack,
          playing: hasTrack && player.playing,
          loading: hasTrack && player.loading,
          completed: hasTrack && completed,
          canPlayPrevious: hasTrack && player.canPlayPrevious,
          canPlayNext: hasTrack && player.canPlayNext,
          clearCover: coverChanged,
          title: title,
          artist: artist,
          album: album,
        ),
      );
      if (coverChanged) {
        _setArtwork(nextArtwork);
      }
    }

    _syncTimeline(
      hasTrack: hasTrack,
      trackId: track?.id,
      playing: player.playing,
      loading: player.loading,
      completed: completed,
      positionMs: player.position.inMilliseconds,
      durationMs: player.duration.inMilliseconds,
    );
  }

  void _syncTimeline({
    required bool hasTrack,
    required String? trackId,
    required bool playing,
    required bool loading,
    required bool completed,
    required int positionMs,
    required int durationMs,
  }) {
    if (!hasTrack || durationMs <= 0) {
      final hadTimeline = _lastTimelineDurationMs > 0;
      _lastTimelineTrackId = null;
      _lastTimelineDurationMs = -1;
      _lastTimelinePositionMs = 0;
      _lastTimelinePlaying = false;
      _lastTimelineLoading = false;
      _lastTimelineCompleted = false;
      _lastTimelineAt = null;
      if (hadTimeline) {
        unawaited(
          DesktopWindowService.updateSystemMediaTimeline(
            positionMs: 0,
            durationMs: 0,
          ),
        );
      }
      return;
    }

    final clampedPos = positionMs.clamp(0, durationMs);
    final now = _now();
    final stateChanged =
        trackId != _lastTimelineTrackId ||
        durationMs != _lastTimelineDurationMs ||
        playing != _lastTimelinePlaying ||
        loading != _lastTimelineLoading ||
        completed != _lastTimelineCompleted ||
        _lastTimelineAt == null;

    var shouldSend = stateChanged;
    if (!shouldSend) {
      final elapsedMs = now
          .difference(_lastTimelineAt!)
          .inMilliseconds
          .clamp(0, 1 << 30);
      final expectedPos = _lastTimelinePlaying
          ? _lastTimelinePositionMs + elapsedMs
          : _lastTimelinePositionMs;
      if ((clampedPos - expectedPos).abs() >= timelineDriftThresholdMs) {
        shouldSend = true;
      }
    }

    if (!shouldSend) return;
    _lastTimelineTrackId = trackId;
    _lastTimelineDurationMs = durationMs;
    _lastTimelinePositionMs = clampedPos;
    _lastTimelinePlaying = playing;
    _lastTimelineLoading = loading;
    _lastTimelineCompleted = completed;
    _lastTimelineAt = now;
    unawaited(
      DesktopWindowService.updateSystemMediaTimeline(
        positionMs: clampedPos,
        durationMs: durationMs,
      ),
    );
  }

  void _detachCover() {
    if (_listener != null) {
      _stream?.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  void _setArtwork(ImageProvider? artwork) {
    _detachCover();
    _artwork = artwork;
    final revision = ++_coverRevision;
    if (artwork == null) {
      unawaited(DesktopWindowService.setSystemMediaThumbnail(null));
      return;
    }
    final stream = _stream = artwork.resolve(ImageConfiguration.empty);
    final listener = _listener = ImageStreamListener(
      (info, _) async {
        try {
          if (revision != _coverRevision) return;
          _detachCover();
          final data = await info.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null || revision != _coverRevision) return;
          await DesktopWindowService.setSystemMediaThumbnail(
            Uint8List.sublistView(data),
          );
        } catch (_) {
          // Ignore unavailable artwork frames; text metadata remains visible.
        } finally {
          info.dispose();
        }
      },
      onError: (Object _, StackTrace? _) {
        if (revision == _coverRevision) {
          _detachCover();
        }
      },
    );
    stream.addListener(listener);
  }

  void dispose() {
    ++_coverRevision;
    _detachCover();
  }
}
