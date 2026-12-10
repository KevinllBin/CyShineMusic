import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/player_controller.dart';

class DesktopVolumeState {
  const DesktopVolumeState({
    this.volume = 1.0,
    this.muted = false,
    this.lastNonZeroVolume = 1.0,
  });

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
  @override
  DesktopVolumeState build() => const DesktopVolumeState();

  void setVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    final muted = clamped <= 0.001;
    state = state.copyWith(
      volume: clamped,
      muted: muted,
      lastNonZeroVolume: muted ? state.lastNonZeroVolume : clamped,
    );
    unawaited(ref.read(playerControllerProvider.notifier).setVolume(clamped));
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
      state = state.copyWith(volume: restored, muted: false);
      unawaited(
        ref.read(playerControllerProvider.notifier).setVolume(restored),
      );
    } else {
      state = state.copyWith(muted: true, lastNonZeroVolume: state.volume);
      unawaited(ref.read(playerControllerProvider.notifier).setVolume(0.0));
    }
  }
}

final desktopVolumeProvider =
    NotifierProvider<DesktopVolumeNotifier, DesktopVolumeState>(
      DesktopVolumeNotifier.new,
    );
