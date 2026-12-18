import 'package:prism_ui/icons/icons.dart';

/// Music glyphs on Prism's 24dp grid. Actions use rounded 1.8dp strokes;
/// navigation keeps fixed-width contours even under filled button themes.
abstract final class MusicActionGlyphs {
  /// 歌曲库导航：两层短线、圆角唱片套和上挑的单音符。
  /// 用填充路径绘制 1.6dp 细轮廓，避免导航的 fill=1 把线条加粗。
  static const musicLibrary = Glyph([
    GlyphPath(
      'M8.2 1.7H15.8A0.8 0.8 0 0 1 15.8 3.3H8.2A0.8 0.8 0 0 1 8.2 1.7Z'
      'M6.2 4.7H17.8A0.8 0.8 0 0 1 17.8 6.3H6.2A0.8 0.8 0 0 1 6.2 4.7Z',
      solid: true,
    ),
    GlyphPath(
      'M7 7.7H17C19.1 7.7 20.8 9.4 20.8 11.5V18.5'
      'C20.8 20.6 19.1 22.3 17 22.3H7C4.9 22.3 3.2 20.6 3.2 18.5V11.5'
      'C3.2 9.4 4.9 7.7 7 7.7Z'
      'M7 9.3C5.78 9.3 4.8 10.28 4.8 11.5V18.5'
      'C4.8 19.72 5.78 20.7 7 20.7H17C18.22 20.7 19.2 19.72 19.2 18.5V11.5'
      'C19.2 10.28 18.22 9.3 17 9.3H7Z',
      solid: true,
    ),
    GlyphPath(
      'M12.2 17V12.5C12.2 12.14 12.44 11.82 12.78 11.73L15.58 10.93'
      'C16.01 10.81 16.45 11.06 16.57 11.48C16.69 11.91 16.44 12.35 16.02 12.47'
      'L13.8 13.1V17C13.8 17.44 13.44 17.8 13 17.8C12.56 17.8 12.2 17.44 12.2 17Z',
      solid: true,
    ),
    GlyphPath(
      'M13.8 16.9C13.8 18.15 12.45 19.1 10.95 19.1'
      'C9.75 19.1 8.95 18.5 8.95 17.55'
      'C8.95 16.35 10.2 15.45 11.65 15.45C12.9 15.45 13.8 16 13.8 16.9Z',
      solid: true,
    ),
  ]);

  /// 添加到歌单.
  static const playlistAdd = Glyph([
    GlyphPath(
      'M3.5 5H14 M3.5 10.5H12 M3.5 16H9 M17.5 12.5V20.5 M13.5 16.5H21.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 下一首播放.
  static const playNext = Glyph([
    GlyphPath(
      'M3.5 5H19.5 M3.5 10.5H10 M3.5 16H10 M14 10.5L20 15L14 19.5Z M21.5 10.5V19.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 移出歌单.
  static const playlistRemove = Glyph([
    GlyphPath(
      'M3.5 5H19.5 M3.5 10.5H12 M3.5 16H9 M13.5 16.5H21.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 删除.
  static const trash = Glyph([
    GlyphPath(
      'M9 6V3.5H15V6 M4.5 6.5H19.5 M6.5 6.5L7.4 18.8C7.5 19.8 8.1 20.5 9.2 20.5H14.8C15.9 20.5 16.5 19.8 16.6 18.8L17.5 6.5 M10 10.5V16.5 M14 10.5V16.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 下载.
  static const download = Glyph([
    GlyphPath(
      'M12 3.5V14.5 M7.5 10L12 14.5L16.5 10 M4.5 15.5V18.5C4.5 19.6 5.4 20.5 6.5 20.5H17.5C18.6 20.5 19.5 19.6 19.5 18.5V15.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 已下载.
  static const downloaded = Glyph([
    GlyphPath(
      'M7.5 8.5L10.5 11.5L16.5 5 M4.5 15.5V18.5C4.5 19.6 5.4 20.5 6.5 20.5H17.5C18.6 20.5 19.5 19.6 19.5 18.5V15.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 播放音质.
  static const quality = Glyph([
    GlyphPath(
      'M5 7V17 M9.5 4V20 M14 8.5V15.5 M18.5 5.5V18.5',
      role: GlyphRole.line,
    ),
  ]);

  /// 迷你歌词.
  static const lyrics = Glyph([
    GlyphPath(
      'M6 4H18C19.1 4 20 4.9 20 6V18C20 19.1 19.1 20 18 20H6C4.9 20 4 19.1 4 18V6C4 4.9 4.9 4 6 4Z M8 8H16 M8 12H16 M8 16H12',
      role: GlyphRole.line,
    ),
  ]);

  /// 导航「歌曲」：唱片封套与音符（支持 AnimatedGlyph 填充与音符镂空）。
  static const sidebarSongs = Glyph([
    GlyphPolyline([
      GlyphVertex(7.5, 4.0),
      GlyphVertex(16.5, 4.0),
    ], role: GlyphRole.line),
    GlyphBox(3.5, 7.2, 20.5, 20.5, 3.2),
    GlyphCircle(10.3, 16.3, 1.65, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(11.9, 16.3),
      GlyphVertex(11.9, 11.2, 0.5),
      GlyphVertex(15.4, 10.3),
    ], role: GlyphRole.detail),
  ]);

  /// 桌面侧栏「发现」：支持 AnimatedGlyph 填充与指针镂空的罗盘图标。
  static const sidebarDiscover = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPath(
      'M15.8 8.2L13.5 13.5L8.2 15.8L10.5 10.5Z',
      role: GlyphRole.detail,
      solid: true,
    ),
  ]);

  /// 导航「搜索」：唱片微光镜。
  static const navSearch = Glyph([
    GlyphCircle(10.6, 10.6, 6.8),
    GlyphPath('M7.6 10.6A3 3 0 0 1 10.6 7.6', role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(15.7, 15.7),
      GlyphVertex(20.2, 20.2),
    ], role: GlyphRole.line),
  ]);

  /// 导航「下载管理」：托盘落箭（支持 AnimatedGlyph 托盘填充与进度条镂空）。
  static const navDownloads = Glyph([
    GlyphBox(3.5, 13.8, 20.5, 20.2, 2.6),
    GlyphPolyline([
      GlyphVertex(8.5, 17.0),
      GlyphVertex(15.5, 17.0),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(12.0, 3.8),
      GlyphVertex(12.0, 11.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.8, 8.2),
      GlyphVertex(12.0, 11.4, 0.4),
      GlyphVertex(15.2, 8.2),
    ], role: GlyphRole.line),
  ]);

  /// 导航「设置」：圆润六角齿。
  static const navSettings = Glyph([
    GlyphPath(
      'M10.2 3.6C11.3 3 12.7 3 13.8 3.6L18.3 6.2C19.4 6.8 20.1 8 20.1 9.3V14.7'
      'C20.1 16 19.4 17.2 18.3 17.8L13.8 20.4C12.7 21 11.3 21 10.2 20.4L5.7 17.8'
      'C4.6 17.2 3.9 16 3.9 14.7V9.3C3.9 8 4.6 6.8 5.7 6.2Z',
    ),
    GlyphCircle(12.0, 12.0, 2.9, role: GlyphRole.detail),
  ]);

  /// 导航「新建歌单」：唱片封套加号。
  static const navCreatePlaylist = Glyph([
    GlyphPolyline([
      GlyphVertex(7.6, 4.0),
      GlyphVertex(16.4, 4.0),
    ], role: GlyphRole.line),
    GlyphBox(3.8, 7.2, 20.2, 20.4, 3.2),
    GlyphPolyline([
      GlyphVertex(12.0, 10.8),
      GlyphVertex(12.0, 16.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9.0, 13.8),
      GlyphVertex(15.0, 13.8),
    ], role: GlyphRole.detail),
  ]);

  /// 导航「播放页」：律动声波匣。
  static const navNowPlaying = Glyph([
    GlyphBox(3.2, 4.4, 20.8, 19.6, 4.2),
    GlyphPolyline([
      GlyphVertex(7.8, 10.6),
      GlyphVertex(7.8, 13.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(10.6, 8.2),
      GlyphVertex(10.6, 15.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(13.4, 9.6),
      GlyphVertex(13.4, 14.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(16.2, 10.8),
      GlyphVertex(16.2, 13.4),
    ], role: GlyphRole.detail),
  ]);

  /// 桌面侧栏「歌单管理」：支持 AnimatedGlyph 填充音符头的列表图标。
  static const sidebarPlaylists = Glyph([
    GlyphPolyline([
      GlyphVertex(3.5, 6.0),
      GlyphVertex(19.5, 6.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3.5, 11.0),
      GlyphVertex(13.0, 11.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3.5, 16.0),
      GlyphVertex(10.5, 16.0),
    ], role: GlyphRole.line),
    GlyphCircle(15.2, 18.0, 2.3),
    GlyphPolyline([
      GlyphVertex(17.5, 18.0),
      GlyphVertex(17.5, 10.8, 0.6),
      GlyphVertex(20.5, 10.0),
    ], role: GlyphRole.line),
  ]);
}
