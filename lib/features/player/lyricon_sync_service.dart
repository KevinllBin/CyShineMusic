import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/lyricon_provider_bridge.dart';
import 'player_controller.dart';

/// Keeps Lyricon (词幕) in sync with the player. Enabled by default on Android
/// and independent of user settings: the provider bridge is cheap when Lyricon
/// is not installed and only reports the current track otherwise.
final lyriconSyncProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  final bridge = LyriconProviderBridge();
  ref.onDispose(bridge.dispose);
  unawaited(bridge.start());
  ref.listen<PlayerState>(
    playerControllerProvider,
    (_, state) => bridge.sync(state),
    fireImmediately: true,
  );
});
