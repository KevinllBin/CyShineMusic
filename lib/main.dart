import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'app.dart';
import 'core/services/app_logger.dart';
import 'core/services/desktop_window_service.dart';
import 'core/services/ios_files.dart';
import 'core/debug/debug_paint_guard.dart';
import 'core/services/app_font_service.dart';
import 'core/storage/app_database.dart';
import 'core/storage/app_json_store.dart';
import 'core/storage/app_storage_keys.dart';
import 'core/storage/settings_store.dart';
import 'core/storage/windows_legacy_support_dir_migration.dart';
import 'features/player/player_audio_handler.dart';
import 'features/player/player_controller.dart';
import 'features/player/player_session_store.dart';
import 'features/playlists/playlist_store.dart';
import 'features/shell/desktop_volume_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.installErrorHandlers();
  try {
    await _startApp();
  } catch (error, stack) {
    await AppLogger.recordUnhandledError('startup', error, stack);
    rethrow;
  }
}

Future<void> _startApp() async {
  // Temporary one-time Windows migration (%APPDATA%\com.cyshine\CyShineMusic -> %APPDATA%\CyShineMusic).
  await migrateWindowsLegacySupportDirIfNeeded();
  final prefs = await SharedPreferences.getInstance();
  if (Platform.isIOS) await IosFiles.initialize(prefs);
  await AppFontSettingsNotifier.restoreBeforeRunApp(prefs);
  AppLogger.configureRecording(prefs);
  await AppLogger.logEnvironment();
  DebugPaintGuard.install();
  if (Platform.isAndroid) {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    // A widget or media service can start this engine without an Activity.
    // Android's platform channel then has no UI handler and never replies;
    // waiting here would prevent the player and widget controls from starting.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  hydrateNetworkAdapterPreference(prefs);
  // Start the first-interaction shader work while the startup screen is still
  // visible. The liquid-glass menu otherwise compiles on the first right click.
  final prismWarmup = _prewarmPrismUi();
  // SQLite is the canonical store. Legacy JSON/SharedPreferences data is
  // imported once by AppDatabase.open. The old files remain available for a
  // startup fallback while this migration settles.
  final storageReady = _openAppStorage(prefs);
  final sessionReady = Platform.isWindows
      ? PlayerSessionStore.openWindows(prefs)
      : null;
  final audioHandler = await initializePlayerAudioHandler(
    allowMixWithOthers: readAllowMixWithOthersPreference(prefs),
  );
  await prismWarmup;
  // Load BASS and its FLAC/ALAC decoders before the first visible track
  // switch. The first decoder initialization otherwise lands on the same
  // frame as the handoff animation on Windows.
  if (Platform.isWindows) {
    try {
      await audioHandler.initializeEngine();
    } catch (error) {
      // Keep startup usable when Windows has no audio device yet. The normal
      // load path will retry initialization when playback is requested.
      unawaited(
        AppLogger.write('player-engine', 'startup warmup failed: $error'),
      );
    }
  }
  if (DesktopWindowService.isSupported) {
    await DesktopWindowService.getMusicDirectory();
  }
  final storage = await storageReady;
  final playlists = Platform.isWindows
      ? await preloadDesktopPlaylists(storage)
      : null;
  final session = await sessionReady;
  final container = ProviderContainer(
    overrides: [
      ?playlists,
      if (session != null)
        playerSessionStoreProvider.overrideWithValue(session),
      appStorageProvider.overrideWithValue(storage),
      sharedPreferencesProvider.overrideWithValue(prefs),
      playerAudioHandlerProvider.overrideWithValue(audioHandler),
    ],
  );
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await container.read(desktopVolumeProvider.notifier).restore(prefs);
  }
  var launchedWithExternalAudio = false;
  if (Platform.isWindows || Platform.isIOS) {
    try {
      launchedWithExternalAudio =
          await const MethodChannel(
            'cy_shine_music/audio_intent',
          ).invokeMethod<bool>('hasPendingAudio') ??
          false;
    } catch (_) {
      launchedWithExternalAudio = false;
    }
  }
  // Create the desktop controller during the startup screen so session
  // restoration and its first queue publication are already underway before
  // the capsule can receive input. Skip eager initialization when launched
  // with an external audio file so a persisted session cannot race ahead.
  if (Platform.isWindows && !launchedWithExternalAudio) {
    container.read(playerControllerProvider.notifier);
  }
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: CyShineMusicApp(
        launchedWithExternalAudio: launchedWithExternalAudio,
      ),
    ),
  );
}

Future<AppRecordStore> _openAppStorage(SharedPreferences prefs) async {
  Object? lastError;
  StackTrace? lastStack;
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      return await AppDatabase.open(prefs);
    } catch (error, stack) {
      lastError = error;
      lastStack = stack;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
  }

  // A damaged or unavailable SQLite file must not prevent the player from
  // starting. Keep the previous file-backed implementation as a fallback.
  await AppLogger.recordUnhandledError(
    'app-database-open',
    lastError ?? StateError('SQLite failed to open'),
    lastStack ?? StackTrace.empty,
  );
  return AppJsonStore.open(prefs, keys: appStorageKeys);
}

Future<void> _prewarmPrismUi() async {
  try {
    await prism.prewarmPrismUi();
  } catch (error, stack) {
    // Shader work is a visual enhancement. A device that cannot compile one
    // should still reach the player and use Prism's non-shader fallback.
    await AppLogger.recordUnhandledError('prism-warmup', error, stack);
  }
}
