import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/player_audio_handler.dart';

const _kDesktopVolumeKey = 'desktop_volume';
const _kDesktopMutedKey = 'desktop_volume_muted';
const _kDesktopLastNonZeroVolumeKey = 'desktop_volume_last_non_zero';

class DesktopVolumeState {
  const DesktopVolumeState({
    this.volume = 1.0,
    this.muted = false,
    this.lastNonZeroVolume = 1.0,
  });

  factory DesktopVolumeState.fromPreferences(SharedPreferences prefs) =>
      DesktopVolumeState._restore(
        prefs.getDouble(_kDesktopVolumeKey),
        prefs.getBool(_kDesktopMutedKey),
        prefs.getDouble(_kDesktopLastNonZeroVolumeKey),
      );

  factory DesktopVolumeState._restore(
    double? rawVolume,
    bool? rawMuted,
    double? rawLast,
  ) {
    final volume = rawVolume != null && rawVolume.isFinite
        ? rawVolume.clamp(0.0, 1.0).toDouble()
        : 1.0;
    final muted = (rawMuted ?? false) || volume <= 0.001;
    final fallbackLast = volume > 0.001 ? volume : 1.0;
    final lastNonZeroVolume =
        rawLast != null && rawLast.isFinite && rawLast > 0.001
        ? rawLast.clamp(0.0, 1.0).toDouble()
        : fallbackLast;
    return DesktopVolumeState(
      volume: volume,
      muted: muted,
      lastNonZeroVolume: lastNonZeroVolume,
    );
  }

  final double volume;
  final bool muted;
  final double lastNonZeroVolume;

  double get effectiveVolume => muted ? 0.0 : volume;

  DesktopVolumeState copyWith({
    double? volume,
    bool? muted,
    double? lastNonZeroVolume,
  }) {
    return DesktopVolumeState(
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      lastNonZeroVolume: lastNonZeroVolume ?? this.lastNonZeroVolume,
    );
  }
}

class DesktopVolumeNotifier extends Notifier<DesktopVolumeState> {
  static const _persistDelay = Duration(milliseconds: 180);
  static const _nativeInterval = Duration(milliseconds: 32);

  File? _file;
  Future<void> _write = Future.value();
  Timer? _persistTimer;
  DesktopVolumeState? _pendingPersist;
  Timer? _nativeTimer;
  double? _pendingNativeVolume;
  bool _sendingVolume = false;

  @override
  DesktopVolumeState build() {
    ref.onDispose(() {
      _nativeTimer?.cancel();
      _pendingNativeVolume = null;
      unawaited(_savePending());
    });
    return const DesktopVolumeState();
  }

  /// Called before runApp so the first stream and the controls start at the
  /// same gain. Existing installs still have their volume in shared preferences.
  Future<void> restore(SharedPreferences prefs, {Directory? directory}) async {
    var saved = DesktopVolumeState.fromPreferences(prefs);
    try {
      final support = directory ?? await getApplicationSupportDirectory();
      final file = _file = File('${support.path}/desktop_volume.json');
      if (await file.exists()) {
        final data = jsonDecode(await file.readAsString());
        if (data case {
          'volume': final num volume,
          'muted': final bool muted,
          'lastNonZeroVolume': final num last,
        }) {
          saved = DesktopVolumeState._restore(
            volume.toDouble(),
            muted,
            last.toDouble(),
          );
        }
      }
    } on Exception {
      // A missing support directory or an unreadable file leaves the legacy value in effect.
    }
    state = saved;
    await ref.read(playerAudioHandlerProvider).setVolume(saved.effectiveVolume);
  }

  void _persist(DesktopVolumeState next) {
    _pendingPersist = next;
    _persistTimer?.cancel();
    _persistTimer = Timer(_persistDelay, _savePending);
  }

  /// A released slider should reach its final audible value immediately.
  Future<void> commitPersistence() {
    _flushNative();
    return _savePending();
  }

  Future<void> _savePending() {
    _persistTimer?.cancel();
    _persistTimer = null;
    final pending = _pendingPersist;
    _pendingPersist = null;
    final file = _file;
    if (pending == null || file == null) return _write;
    // The Windows shared_preferences backend synchronously rewrites the whole
    // preferences map for every key. Keep these three values in one small file.
    return _write = _write.then((_) async {
      try {
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(
          jsonEncode({
            'volume': pending.volume,
            'muted': pending.muted,
            'lastNonZeroVolume': pending.lastNonZeroVolume,
          }),
          flush: true,
        );
        await temporary.rename(file.path);
      } on FileSystemException {
        // Playback can continue with the in-memory volume.
      }
    });
  }

  void _flushNative() {
    _nativeTimer?.cancel();
    _nativeTimer = null;
    _pumpNative();
  }

  void _pumpNative() {
    final volume = _pendingNativeVolume;
    if (volume == null || _sendingVolume || _nativeTimer != null) return;
    _pendingNativeVolume = null;
    _nativeTimer = Timer(_nativeInterval, () {
      _nativeTimer = null;
      _pumpNative();
    });
    unawaited(_sendVolume(volume));
  }

  Future<void> _sendVolume(double volume) async {
    _sendingVolume = true;
    try {
      await ref.read(playerAudioHandlerProvider).setVolume(volume);
    } catch (_) {
      // A transient player teardown must not break subsequent adjustments.
    } finally {
      _sendingVolume = false;
      _pumpNative();
    }
  }

  void _update(DesktopVolumeState next, {bool immediate = false}) {
    state = next;
    _persist(next);
    _pendingNativeVolume = next.effectiveVolume;
    if (immediate) {
      _flushNative();
    } else {
      _pumpNative();
    }
  }

  void setVolume(double value) {
    if (!value.isFinite) return;
    final clamped = value.clamp(0.0, 1.0).toDouble();
    final muted = clamped <= 0.001;
    final next = state.copyWith(
      volume: clamped,
      muted: muted,
      lastNonZeroVolume: muted ? state.lastNonZeroVolume : clamped,
    );
    if (next.volume == state.volume &&
        next.muted == state.muted &&
        next.lastNonZeroVolume == state.lastNonZeroVolume) {
      return;
    }
    _update(next);
  }

  void adjustVolume(double delta) {
    final base = state.muted ? 0.0 : state.volume;
    setVolume(base + delta);
  }

  void toggleMute() {
    if (state.muted || state.volume <= 0.001) {
      final restored = state.lastNonZeroVolume > 0.05
          ? state.lastNonZeroVolume
          : 0.5;
      final next = state.copyWith(volume: restored, muted: false);
      _update(next, immediate: true);
    } else {
      final next = state.copyWith(muted: true, lastNonZeroVolume: state.volume);
      _update(next, immediate: true);
    }
  }
}

final desktopVolumeProvider =
    NotifierProvider<DesktopVolumeNotifier, DesktopVolumeState>(
      DesktopVolumeNotifier.new,
    );
