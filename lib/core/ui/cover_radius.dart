import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Platform-aware corner radii for song, playlist, and leaderboard artwork.
///
/// Desktop platforms (Windows/Linux/macOS) use crisp, subtle corners matching
/// desktop density, while mobile keeps Material 3's larger rounded thumbnails.
class CoverRadius {
  const CoverRadius._();

  static bool get isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Compact thumbnails (20–24dp), such as sidebar playlist/leaderboard icons
  /// and context submenu items.
  static const double desktopCompact = 3;

  /// Standard song / track row covers (42–52dp).
  static const double desktopTrack = 4;

  /// Medium list covers (e.g. 58dp search albums/playlists).
  static const double desktopMedium = 5;

  static double track({required double mobile}) =>
      isDesktop ? desktopTrack : mobile;

  static double medium({required double mobile}) =>
      isDesktop ? desktopMedium : mobile;
}
