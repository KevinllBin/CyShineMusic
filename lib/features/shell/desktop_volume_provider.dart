import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/storage/settings_store.dart';
import '../player/player_controller.dart';

const _kDesktopVolumeKey = 'desktop_volume';
const _kDesktopMutedKey = 'desktop_volume_muted';
const _kDesktopLastNonZeroVolumeKey = 'desktop_volume_last_non_zero';

class DesktopVolumeState {
  const DesktopVolumeState({
    this.volume = 1.0,
    this.muted = false,
    this.lastNonZeroVolume = 1.0,
  });

  factory DesktopVolumeState.fromPreferences(SharedPreferences prefs) {
    final rawVolume = prefs.getDouble(_kDesktopVolumeKey);
    final volume = rawVolume != null && rawVolume.isFinite
        ? rawVolume.clamp(0.0, 1.0).toDouble()
        : 1.0;
    final muted =
        (prefs.getBool(_kDesktopMutedKey) ?? false) || volume <= 0.001;
    final rawLast = prefs.getDouble(_kDesktopLastNonZeroVolumeKey);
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

  Timer? _persistTimer;
  DesktopVolumeState? _pendingPersist;
  double? _pendingNativeVolume;
  bool _nativeVolumePumpRunning = false;
  SharedPreferences? _prefs;

  SharedPreferences? _readPrefs() {
    final cached = _prefs;
    if (cached != null) return cached;
    try {
      return _prefs = ref.read(sharedPreferencesProvider);
    } catch (_) {
      return null;
    }
  }

  @override
  DesktopVolumeState build() {
    ref.onDispose(commitPersistence);
    final prefs = _readPrefs();
    final initial = prefs == null
        ? const DesktopVolumeState()
        : DesktopVolumeState.fromPreferences(prefs);
    if (initial.effectiveVolume < 1.0) {
      Future<void>.microtask(() {
        try {
          unawaited(
            ref
                .read(playerControllerProvider.notifier)
                .setVolume(initial.effectiveVolume),
          );
        } catch (_) {}
      });
    }
    return initial;
  }

  void _persist(DesktopVolumeState next) {
    _pendingPersist = next;
    _persistTimer?.cancel();
    _persistTimer = Timer(_persistDelay, () {
      _persistTimer = null;
      final pending = _pendingPersist;
      _pendingPersist = null;
      if (pending != null) _writePreferences(pending);
    });
  }

  void commitPersistence() {
    _persistTimer?.cancel();
    _persistTimer = null;
    final pending = _pendingPersist;
    _pendingPersist = null;
    if (pending != null) {
      _writePreferences(pending);
    }
  }

  void _writePreferences(DesktopVolumeState next) {
    final prefs = _readPrefs();
    if (prefs == null) return;
    unawaited(_writePreferencesAsync(prefs, next));
  }

  Future<void> _writePreferencesAsync(
    SharedPreferences prefs,
    DesktopVolumeState next,
  ) async {
    try {
      await Future.wait([
        prefs.setDouble(_kDesktopVolumeKey, next.volume),
        prefs.setBool(_kDesktopMutedKey, next.muted),
        prefs.setDouble(_kDesktopLastNonZeroVolumeKey, next.lastNonZeroVolume),
      ]);
    } catch (_) {}
  }

  void _applyNativeVolume(double volume) {
    _pendingNativeVolume = volume;
    if (_nativeVolumePumpRunning) return;
    _nativeVolumePumpRunning = true;
    unawaited(_drainNativeVolume());
  }

  Future<void> _drainNativeVolume() async {
    try {
      while (_pendingNativeVolume != null) {
        final volume = _pendingNativeVolume!;
        _pendingNativeVolume = null;
        try {
          await ref.read(playerControllerProvider.notifier).setVolume(volume);
        } catch (_) {
          // A transient player teardown must not break subsequent adjustments.
        }
      }
    } finally {
      _nativeVolumePumpRunning = false;
      if (_pendingNativeVolume != null) {
        _applyNativeVolume(_pendingNativeVolume!);
      }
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
    state = next;
    _persist(next);
    _applyNativeVolume(clamped);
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
      state = next;
      _persist(next);
      _applyNativeVolume(restored);
    } else {
      final next = state.copyWith(muted: true, lastNonZeroVolume: state.volume);
      state = next;
      _persist(next);
      _applyNativeVolume(0.0);
    }
  }
}

final desktopVolumeProvider =
    NotifierProvider<DesktopVolumeNotifier, DesktopVolumeState>(
      DesktopVolumeNotifier.new,
    );
