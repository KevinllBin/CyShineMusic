import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A single installed Windows font family returned by DirectWrite.
@immutable
class SystemFontFamily {
  const SystemFontFamily({required this.family, required this.displayName});

  /// Canonical DirectWrite family name (e.g. `Microsoft YaHei`) passed to
  /// Flutter's `TextStyle.fontFamily`.
  final String family;

  /// User-locale display name (e.g. `微软雅黑`), falling back to [family].
  final String displayName;
}

/// A single entry in the native Windows system tray context menu.
@immutable
class DesktopTrayMenuItem {
  const DesktopTrayMenuItem({
    required this.id,
    required this.label,
    this.enabled = true,
  }) : isSeparator = false;

  const DesktopTrayMenuItem.separator()
    : id = '',
      label = '',
      enabled = false,
      isSeparator = true;

  final String id;
  final String label;
  final bool enabled;
  final bool isSeparator;

  Map<String, Object> toMap() => {
    'id': id,
    'label': label,
    'enabled': enabled,
    'separator': isSeparator,
  };
}

/// Thin MethodChannel wrapper for native Windows frameless window controls,
/// close-to-tray behavior, and system tray integration.
///
/// Safe no-op on non-Windows platforms.
class DesktopWindowService {
  DesktopWindowService._();

  static const _channel = MethodChannel('cy_shine_music/desktop_window');
  static final ValueNotifier<bool> _maximizedNotifier = ValueNotifier<bool>(
    false,
  );
  static final ValueNotifier<bool> _fullscreenNotifier = ValueNotifier<bool>(
    false,
  );
  static final ValueNotifier<bool> _windowVisibleNotifier = ValueNotifier<bool>(
    true,
  );
  static final List<ValueChanged<String>> _trayActionListeners = [];
  static final List<ValueChanged<String>> _taskbarActionListeners = [];
  static ValueChanged<int>? onHotKey;
  static ValueChanged<String>? onMediaKey;
  static ValueChanged<int>? onMediaSeek;
  static ValueChanged<String>? onLyricsAction;
  static bool _handlerRegistered = false;
  static String? _cachedMusicDirectory;

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Cached Windows Music library path (`FOLDERID_Music`) once resolved.
  static String? get cachedMusicDirectory => _cachedMusicDirectory;

  @visibleForTesting
  static void setCachedMusicDirectoryForTesting(String? path) {
    _cachedMusicDirectory = path;
  }

  /// Reactive maximized state updated from native `WM_SIZE` transitions
  /// (including startup restore, Aero Snap, and keyboard shortcuts).
  static ValueListenable<bool> get maximizedListenable {
    _ensureHandlerRegistered();
    return _maximizedNotifier;
  }

  /// Reactive immersive fullscreen state for the Windows desktop window.
  ///
  /// This is separate from maximized state. Fullscreen uses the monitor bounds
  /// (`rcMonitor`) so it can cover the taskbar, while maximize uses the normal
  /// Windows work area.
  static ValueListenable<bool> get fullscreenListenable {
    _ensureHandlerRegistered();
    return _fullscreenNotifier;
  }

  /// Whether the native desktop window is currently visible and un-minimized.
  ///
  /// Drops to `false` when hidden to the system tray (`SW_HIDE`) or minimized
  /// (`SIZE_MINIMIZED`) so the Dart UI can suspend animations and live
  /// position-driven repaints until the window is restored.
  static ValueListenable<bool> get windowVisibleListenable {
    _ensureHandlerRegistered();
    return _windowVisibleNotifier;
  }

  /// Current synchronous snapshot of [windowVisibleListenable].
  static bool get isWindowVisibleSync => _windowVisibleNotifier.value;

  @visibleForTesting
  static void setWindowVisibleForTesting(bool visible) {
    _windowVisibleNotifier.value = visible;
  }

  static void addTrayActionListener(ValueChanged<String> listener) {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    if (!_trayActionListeners.contains(listener)) {
      _trayActionListeners.add(listener);
    }
  }

  static void removeTrayActionListener(ValueChanged<String> listener) {
    _trayActionListeners.remove(listener);
  }

  static void addTaskbarActionListener(ValueChanged<String> listener) {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    if (!_taskbarActionListeners.contains(listener)) {
      _taskbarActionListeners.add(listener);
    }
  }

  static void removeTaskbarActionListener(ValueChanged<String> listener) {
    _taskbarActionListeners.remove(listener);
  }

  static void _ensureHandlerRegistered() {
    if (_handlerRegistered || !isSupported) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'maximizedChanged' && call.arguments is bool) {
        _maximizedNotifier.value = call.arguments as bool;
      } else if (call.method == 'fullscreenChanged' && call.arguments is bool) {
        _fullscreenNotifier.value = call.arguments as bool;
      } else if (call.method == 'windowVisibilityChanged' &&
          call.arguments is bool) {
        _windowVisibleNotifier.value = call.arguments as bool;
      } else if (call.method == 'hotKey' && call.arguments is int) {
        onHotKey?.call(call.arguments as int);
      } else if (call.method == 'mediaKey' && call.arguments is String) {
        onMediaKey?.call(call.arguments as String);
      } else if (call.method == 'mediaSeek' && call.arguments is int) {
        onMediaSeek?.call(call.arguments as int);
      } else if (call.method == 'lyricsAction' && call.arguments is String) {
        onLyricsAction?.call(call.arguments as String);
      } else if (call.method == 'trayAction' && call.arguments is String) {
        final action = call.arguments as String;
        for (final listener in List<ValueChanged<String>>.of(
          _trayActionListeners,
        )) {
          listener(action);
        }
      } else if (call.method == 'taskbarAction' && call.arguments is String) {
        final action = call.arguments as String;
        for (final listener in List<ValueChanged<String>>.of(
          _taskbarActionListeners,
        )) {
          listener(action);
        }
      }
    });
  }

  /// Null closes the overlay. The runner reports whether the current line
  /// needs position updates (karaoke or horizontal overflow).
  static Future<bool> updateDesktopLyrics(Map<String, Object>? data) async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    return await _channel.invokeMethod<bool>('desktopLyrics', data) ?? false;
  }

  static Future<void> setDesktopLyricsProgress(double progress) async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('desktopLyricsProgress', progress);
  }

  static Future<void> setDesktopLyricsCover(
    int width,
    int height,
    Uint8List rgba,
  ) async {
    if (!isSupported) return;
    await _channel.invokeMethod<void>('desktopLyricsCover', {
      'width': width,
      'height': height,
      'rgba': rgba,
    });
  }

  static Future<bool> registerHotKey(int code) async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      return await _channel.invokeMethod<bool>('registerHotKey', code) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> unregisterHotKey(int code) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('unregisterHotKey', code);
    } on MissingPluginException {
      // The window has already closed.
    }
  }

  static Future<void> enableFrameless() async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<bool>('enableFrameless');
    } catch (_) {}
  }

  /// Applies Windows 11 Mica or Windows 10 blur-behind material so the sidebar
  /// and title bar chrome can blend with the desktop, matching FlClash's
  /// Windows backdrop pipeline.
  ///
  /// Returns the recommended chrome surface tint opacity (e.g. `0.5`) when the
  /// native backdrop is active, or `null` when unavailable/disabled so callers
  /// fall back to an opaque `chromeSurface`.
  static Future<double?> setBackdrop({
    required bool enabled,
    required bool dark,
    required int tintArgb,
  }) async {
    if (!isSupported) return null;
    try {
      final result = await _channel.invokeMethod<num>('setBackdrop', {
        'enabled': enabled,
        'dark': dark,
        'tint': tintArgb,
      });
      return result?.toDouble();
    } catch (_) {
      return null;
    }
  }

  static Future<void> startDragging() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('startDragging');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<bool> maximizeOrRestore() async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      final maximized =
          await _channel.invokeMethod<bool>('maximizeOrRestore') ?? false;
      _maximizedNotifier.value = maximized;
      return maximized;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isMaximized() async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      final maximized =
          await _channel.invokeMethod<bool>('isMaximized') ?? false;
      _maximizedNotifier.value = maximized;
      return maximized;
    } catch (_) {
      return false;
    }
  }

  /// The native window reports the applied state via fullscreenChanged.
  static Future<void> setFullscreen(bool fullscreen) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('setFullscreen', fullscreen);
    } catch (_) {}
  }

  static Future<bool> isWindowVisible() async {
    if (!isSupported) return true;
    _ensureHandlerRegistered();
    try {
      final visible =
          await _channel.invokeMethod<bool>('isWindowVisible') ?? true;
      _windowVisibleNotifier.value = visible;
      return visible;
    } catch (_) {
      return _windowVisibleNotifier.value;
    }
  }

  static Future<void> close() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  /// Syncs whether closing the window hides it to the system tray instead of
  /// terminating the application (matching FlClash's `minimizeOnExit`).
  static Future<void> setMinimizeOnExit(bool enabled) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('setMinimizeOnExit', enabled);
    } catch (_) {}
  }

  /// Registers or unregisters per-user (HKCU) audio file "Open with"
  /// associations in Windows Explorer.
  static Future<bool> setAudioFileAssociation(bool enabled) async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      return await _channel.invokeMethod<bool>(
            'setAudioFileAssociation',
            enabled,
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Returns whether Windows audio file associations currently point to this
  /// executable.
  static Future<bool> isAudioFileAssociationRegistered() async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      return await _channel.invokeMethod<bool>(
            'isAudioFileAssociationRegistered',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Creates or updates the native Windows system tray icon tooltip and
  /// right-click popup menu.
  static Future<void> updateTray({
    required String tooltip,
    required List<DesktopTrayMenuItem> items,
  }) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('updateTray', {
        'tooltip': tooltip,
        'items': [for (final item in items) item.toMap()],
      });
    } catch (_) {}
  }

  /// Updates the native Win32 window title shown in Alt+Tab, taskbar hover
  /// previews, and Task Manager.
  static Future<void> setWindowTitle(String title) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('setWindowTitle', title);
    } catch (_) {}
  }

  /// Syncs the Windows taskbar icon progress indicator (green while playing,
  /// yellow while paused, cleared when idle) and thumbnail toolbar playback
  /// controls (`上一首` / `播放|暂停` / `下一首`).
  static Future<void> updateTaskbarPlayback({
    required bool hasTrack,
    required bool playing,
    required bool canPlayPrevious,
    required bool canPlayNext,
    required int positionMs,
    required int durationMs,
  }) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('updateTaskbarPlayback', {
        'hasTrack': hasTrack,
        'playing': playing,
        'canPlayPrevious': canPlayPrevious,
        'canPlayNext': canPlayNext,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  /// Updates Windows System Media Transport Controls (SMTC) playback state,
  /// enabled buttons, and track metadata.
  static Future<bool> updateSystemMediaControls({
    required bool hasTrack,
    required bool playing,
    required bool loading,
    required bool completed,
    required bool canPlayPrevious,
    required bool canPlayNext,
    required bool clearCover,
    required String title,
    required String artist,
    required String album,
  }) async {
    if (!isSupported) return false;
    _ensureHandlerRegistered();
    try {
      return await _channel.invokeMethod<bool>('updateSystemMediaControls', {
            'hasTrack': hasTrack,
            'playing': playing,
            'loading': loading,
            'completed': completed,
            'canPlayPrevious': canPlayPrevious,
            'canPlayNext': canPlayNext,
            'clearCover': clearCover,
            'title': title,
            'artist': artist,
            'album': album,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Updates the Windows SMTC cover artwork from PNG-encoded bytes. Pass null
  /// or empty bytes to clear the thumbnail.
  static Future<void> setSystemMediaThumbnail(Uint8List? pngBytes) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('setSystemMediaThumbnail', pngBytes);
    } on MissingPluginException {
      // SMTC unavailable or window closed.
    } on PlatformException {
      // Ignore transient shell update errors.
    }
  }

  /// Updates the Windows SMTC playback timeline position and duration.
  static Future<void> updateSystemMediaTimeline({
    required int positionMs,
    required int durationMs,
  }) async {
    if (!isSupported) return;
    _ensureHandlerRegistered();
    try {
      await _channel.invokeMethod<void>('updateSystemMediaTimeline', {
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } on MissingPluginException {
      // SMTC unavailable or window closed.
    } on PlatformException {
      // Ignore transient shell update errors.
    }
  }

  /// Restores and brings the main window to the foreground (e.g. from tray).
  static Future<void> showWindow() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('show');
    } catch (_) {}
  }

  /// Hides the main window into the system tray without terminating the app.
  static Future<void> hideToTray() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('hideToTray');
    } catch (_) {}
  }

  /// Removes the system tray icon and exits the application cleanly, bypassing
  /// `minimizeOnExit`.
  static Future<void> exitApp() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('exitApp');
    } catch (_) {}
  }

  /// Moves a local Windows file to the Recycle Bin using native Shell APIs.
  ///
  /// Returns `true` when the native handler succeeded, `null` when the native
  /// channel is unavailable (e.g. non-Windows or widget/unit tests), and throws
  /// [PlatformException] if the native Shell operation failed.
  static Future<bool?> moveToTrash(String path) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<bool>('moveToTrash', {'path': path});
    } on MissingPluginException {
      return null;
    }
  }

  /// Opens the containing folder in File Explorer and selects [path].
  static Future<bool> showInExplorer(String path) async {
    if (!isSupported || path.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('showInExplorer', {
            'path': path,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Resolves the user's Windows Music library folder (`FOLDERID_Music`) via
  /// `SHGetKnownFolderPath`, honoring any user-relocated Music folder.
  static Future<String?> getMusicDirectory() async {
    if (!isSupported) return null;
    final cached = _cachedMusicDirectory;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      final path = (await _channel.invokeMethod<String>(
        'getMusicDirectory',
      ))?.trim();
      if (path != null && path.isNotEmpty) {
        _cachedMusicDirectory = path;
        return path;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Enumerates installed Windows font families via DirectWrite
  /// (`IDWriteFactory::GetSystemFontCollection`).
  static Future<List<SystemFontFamily>> getSystemFonts() async {
    if (!isSupported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('getSystemFonts');
      if (raw == null || raw.isEmpty) return const [];
      final fonts = <SystemFontFamily>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final family = (item['family'] as String?)?.trim() ?? '';
        if (family.isEmpty) continue;
        final displayName = (item['displayName'] as String?)?.trim();
        fonts.add(
          SystemFontFamily(
            family: family,
            displayName:
                (displayName == null || displayName.isEmpty) ? family : displayName,
          ),
        );
      }
      fonts.sort(
        (a, b) => a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        ),
      );
      return fonts;
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }
}
