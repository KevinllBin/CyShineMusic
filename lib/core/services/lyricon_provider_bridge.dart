import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../features/player/lyric_parser.dart';
import '../../features/player/player_models.dart';

/// Pushes the current player state to Lyricon (词幕) through the Android
/// provider bridge. It is always active on Android: Lyricon only shows lyrics
/// while a provider is registered, and the platform side degrades to a no-op
/// when the Lyricon module is not installed.
class LyriconProviderBridge {
  static const MethodChannel _channel = MethodChannel('cy_shine_music/lyricon');

  /// Minimum gap between plain position updates. Lyricon interpolates between
  /// samples, so one second keeps the status bar smooth without flooding
  /// MethodChannel/Binder with 2-3 calls per second.
  static const int _positionIntervalMs = 1000;

  /// A jump larger than this is treated as a seek instead of playback drift.
  static const int _seekThresholdMs = 1500;

  Object? _lastLyrics;
  String? _lastSongId;
  bool? _lastPlaying;
  int _lastPositionMs = -1;
  int _lastSentAtMs = 0;
  bool _started = false;

  Future<void> start() async {
    if (!Platform.isAndroid || _started) return;
    _started = true;
    await _invoke('init');
  }

  void sync(PlayerState state) {
    if (!Platform.isAndroid) return;
    if (!_started) unawaited(start());

    final track = state.track;
    if (track == null) {
      if (_lastSongId != null) {
        _lastSongId = null;
        _lastLyrics = null;
        _lastPlaying = null;
        _lastPositionMs = -1;
        unawaited(_invoke('clear'));
      }
      return;
    }

    final lyricsChanged = !identical(state.lyrics, _lastLyrics);
    if (track.id != _lastSongId || lyricsChanged) {
      _lastSongId = track.id;
      _lastLyrics = state.lyrics;
      _lastPositionMs = -1;
      unawaited(
        _invoke('setSong', <String, Object?>{
          'id': track.id,
          'name': track.title,
          'artist': track.artist,
          'duration': state.duration.inMilliseconds,
          'lyrics': _encodeLyrics(state.lyrics),
        }),
      );
    }

    if (state.playing != _lastPlaying) {
      _lastPlaying = state.playing;
      unawaited(_invoke('setPlaybackState', state.playing));
    }

    final positionMs = state.position.inMilliseconds;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastPositionMs < 0 || (positionMs - _lastPositionMs).abs() > _seekThresholdMs) {
      _lastPositionMs = positionMs;
      _lastSentAtMs = now;
      unawaited(_invoke('seekTo', positionMs));
      return;
    }
    if (positionMs == _lastPositionMs) return;
    if (!state.playing && now - _lastSentAtMs < 1000) return;
    if (now - _lastSentAtMs < _positionIntervalMs) return;
    _lastPositionMs = positionMs;
    _lastSentAtMs = now;
    unawaited(_invoke('setPosition', positionMs));
  }

  void dispose() {
    if (!Platform.isAndroid) return;
    unawaited(_invoke('clear'));
  }

  List<Map<String, Object?>> _encodeLyrics(KaraokeLyrics lyrics) {
    return [
      for (final line in lyrics.lines)
        <String, Object?>{
          'begin': line.startMs,
          'end': line.endMs,
          'text': line.text,
          if (line.translation != null && line.translation!.isNotEmpty)
            'translation': line.translation,
          if (line.roman != null && line.roman!.isNotEmpty) 'roma': line.roman,
          if (line.words.isNotEmpty)
            'words': [
              for (final word in line.words)
                <String, Object?>{
                  'begin': word.startMs,
                  'end': word.endMs,
                  'text': word.text,
                },
            ],
        },
    ];
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // Lyricon absent or its center service not running: keep the player
      // silent rather than surfacing an error to the user.
    } on MissingPluginException {
      // Non-Android host or a stripped engine.
    }
  }
}
