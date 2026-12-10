import 'dart:io';

import 'package:flutter/services.dart';

/// Thin MethodChannel wrapper for native Windows frameless window controls.
///
/// Safe no-op on non-Windows platforms.
class DesktopWindowService {
  DesktopWindowService._();

  static const _channel = MethodChannel('cy_shine_music/desktop_window');

  static bool get isSupported => Platform.isWindows;

  static Future<void> enableFrameless() async {
    if (!isSupported) return;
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
    try {
      return await _channel.invokeMethod<bool>('maximizeOrRestore') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isMaximized() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isMaximized') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> close() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('close');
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
}
