import 'package:prism_ui/icons/icons.dart';

import 'music_settings_glyphs.dart';

/// Custom music-tuned Prism glyphs (24dp grid, 1.8dp stroke) for Player controls.
abstract final class MusicPlayerGlyphs {
  /// 顺序循环（1A）：圆角胶囊循环轨。
  static const modeRepeat = Glyph([
    GlyphPolyline([
      GlyphVertex(17.0, 4.5),
      GlyphVertex(19.8, 7.3, 0.4),
      GlyphVertex(17.0, 10.1),
    ], role: GlyphRole.line),
    GlyphPath('M4.2 11.2V9.5A2.2 2.2 0 0 1 6.4 7.3H19.6', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.0, 19.5),
      GlyphVertex(4.2, 16.7, 0.4),
      GlyphVertex(7.0, 13.9),
    ], role: GlyphRole.line),
    GlyphPath('M19.8 12.8V14.5A2.2 2.2 0 0 1 17.6 16.7H4.4', role: GlyphRole.line),
  ]);

  /// 单曲循环（1A）：圆角胶囊循环轨 + 居中 1。
  static const modeRepeatOne = Glyph([
    GlyphPolyline([
      GlyphVertex(17.0, 4.5),
      GlyphVertex(19.8, 7.3, 0.4),
      GlyphVertex(17.0, 10.1),
    ], role: GlyphRole.line),
    GlyphPath('M4.2 11.2V9.5A2.2 2.2 0 0 1 6.4 7.3H19.6', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.0, 19.5),
      GlyphVertex(4.2, 16.7, 0.4),
      GlyphVertex(7.0, 13.9),
    ], role: GlyphRole.line),
    GlyphPath('M19.8 12.8V14.5A2.2 2.2 0 0 1 17.6 16.7H4.4', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(11.3, 10.6),
      GlyphVertex(12.4, 9.9, 0.2),
      GlyphVertex(12.4, 14.2),
    ], role: GlyphRole.line),
  ]);

  /// 随机播放（1A）：圆角胶囊交织双轨。
  static const modeShuffle = Glyph([
    GlyphPolyline([
      GlyphVertex(16.8, 4.8),
      GlyphVertex(19.8, 7.6, 0.4),
      GlyphVertex(16.8, 10.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(16.8, 13.6),
      GlyphVertex(19.8, 16.4, 0.4),
      GlyphVertex(16.8, 19.2),
    ], role: GlyphRole.line),
    GlyphPath(
      'M4.2 7.6H7.4C9.6 7.6 10.6 16.4 13.8 16.4H19.6'
      'M4.2 16.4H7.4C8.5 16.4 9.3 15.5 10.0 14.2'
      'M12.8 9.2C13.4 8.2 14.2 7.6 15.3 7.6H19.6',
      role: GlyphRole.line,
    ),
  ]);

  static const _speakerBody = GlyphPath(
    'M4.5 9.8A1.5 1.5 0 0 1 6 8.3H8.2L12 5.2A1 1 0 0 1 13.6 6V18'
    'A1 1 0 0 1 12 18.8L8.2 15.7H6A1.5 1.5 0 0 1 4.5 14.2Z',
  );

  /// 静音（2A）：圆润声腔 + 静音叉。
  static const volumeOff = Glyph([
    _speakerBody,
    GlyphPolyline([
      GlyphVertex(16.8, 9.6),
      GlyphVertex(21.0, 14.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(21.0, 9.6),
      GlyphVertex(16.8, 14.4),
    ], role: GlyphRole.line),
  ]);

  /// 低音量（2A）：圆润声腔 + 单声弧。
  static const volumeDown = Glyph([
    _speakerBody,
    GlyphPath('M16.8 9.4A4.2 4.2 0 0 1 16.8 14.6', role: GlyphRole.line),
  ]);

  /// 高音量（2A）：圆润声腔 + 双声弧。
  static const volumeUp = Glyph([
    _speakerBody,
    GlyphPath('M16.5 9.4A4.2 4.2 0 0 1 16.5 14.6', role: GlyphRole.line),
    GlyphPath('M19.1 6.8A7.8 7.8 0 0 1 19.1 17.2', role: GlyphRole.line),
  ]);

  /// 重播（3A）：圆弧回转箭。
  static const replay = Glyph([
    GlyphPath('M5.2 9.5A7.5 7.5 0 1 1 6.4 17', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.0, 5.4),
      GlyphVertex(5.0, 9.7, 0.4),
      GlyphVertex(9.3, 9.7),
    ], role: GlyphRole.line),
  ]);

  /// 歌词翻译（4A）：极简文 / A。
  static const translate = Glyph([
    GlyphPath(
      'M4 7H12.2M8.1 4.5V7M10.4 7C9.6 10.2 7.4 12.6 4.4 13.8'
      'M6.2 9.2C7.4 11 9.2 12.4 11.4 13.4',
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(13.2, 19.5),
      GlyphVertex(16.4, 11.3, 0.3),
      GlyphVertex(19.6, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(14.4, 16.7),
      GlyphVertex(18.4, 16.7),
    ], role: GlyphRole.line),
  ]);

  /// 歌词开关（5A）：沿用设置页 5A 歌词气泡。
  static const lyrics = MusicSettingsGlyphs.lyricsBubble;

  /// 定时关闭（6B）：极简秒表。
  static const sleepTimer = Glyph([
    GlyphCircle(12.0, 13.2, 7.5, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.6, 3.5),
      GlyphVertex(14.4, 3.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 3.5),
      GlyphVertex(12.0, 5.7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 13.2),
      GlyphVertex(14.8, 10.6),
    ], role: GlyphRole.line),
  ]);

  /// 均衡器（7A）：三段竖推子。
  static const equalizer = Glyph([
    GlyphCircle(6.2, 11.8, 2.0),
    GlyphCircle(12.0, 16.3, 2.0),
    GlyphCircle(17.8, 8.3, 2.0),
    GlyphPolyline([
      GlyphVertex(6.2, 4.5),
      GlyphVertex(6.2, 9.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.2, 13.8),
      GlyphVertex(6.2, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 4.5),
      GlyphVertex(12.0, 14.3),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 18.3),
      GlyphVertex(12.0, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.8, 4.5),
      GlyphVertex(17.8, 6.3),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.8, 10.3),
      GlyphVertex(17.8, 19.5),
    ], role: GlyphRole.line),
  ]);

  /// 更多操作（8A）：均衡三圆点。
  static const more = Glyph([
    GlyphCircle(5.8, 12.0, 1.4, role: GlyphRole.line, solid: true),
    GlyphCircle(12.0, 12.0, 1.4, role: GlyphRole.line, solid: true),
    GlyphCircle(18.2, 12.0, 1.4, role: GlyphRole.line, solid: true),
  ]);
}
