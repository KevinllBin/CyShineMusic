import 'package:prism_ui/icons/icons.dart';

/// Custom music-tuned Prism glyphs (24dp grid, 1.8dp stroke) for Settings rows.
abstract final class MusicSettingsGlyphs {
  /// 音源管理（S4）：代码括号与居中音符。
  static const audioSource = Glyph([
    GlyphPolyline([
      GlyphVertex(6.8, 8.2),
      GlyphVertex(3.2, 12.0, 0.5),
      GlyphVertex(6.8, 15.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.2, 8.2),
      GlyphVertex(20.8, 12.0, 0.5),
      GlyphVertex(17.2, 15.8),
    ], role: GlyphRole.line),
    GlyphCircle(10.8, 15.2, 1.5, role: GlyphRole.line, solid: true),
    GlyphPolyline([
      GlyphVertex(12.3, 15.2),
      GlyphVertex(12.3, 8.8, 0.5),
      GlyphVertex(15.2, 8.0),
    ], role: GlyphRole.line),
  ]);

  /// 播放 / 启动自动播放（2A）：唱片播放环。
  static const playback = Glyph([
    GlyphCircle(12.0, 12.0, 8.8),
    GlyphPolyline([
      GlyphVertex(10.2, 8.8, 0.6),
      GlyphVertex(16.0, 12.0, 0.6),
      GlyphVertex(10.2, 15.2, 0.6),
    ], closed: true, role: GlyphRole.detail),
  ]);

  /// 在线播放音质（H3）：圆环声纹。
  static const audioQuality = Glyph([
    GlyphCircle(12.0, 12.0, 8.8),
    GlyphPolyline([
      GlyphVertex(6.4, 12.0),
      GlyphVertex(8.2, 12.0, 0.3),
      GlyphVertex(9.7, 8.4, 0.4),
      GlyphVertex(11.9, 15.6, 0.4),
      GlyphVertex(14.0, 10.4, 0.4),
      GlyphVertex(15.4, 12.0, 0.3),
      GlyphVertex(17.6, 12.0),
    ], role: GlyphRole.detail),
  ]);

  /// 蓝牙歌词 / 蓝牙音频（4A）：蓝牙折线 + 双声弧。
  static const bluetoothAudio = Glyph([
    GlyphPolyline([
      GlyphVertex(7.0, 8.0),
      GlyphVertex(14.0, 16.0, 0.4),
      GlyphVertex(10.5, 19.5, 0.4),
      GlyphVertex(10.5, 4.5, 0.4),
      GlyphVertex(14.0, 8.0, 0.4),
      GlyphVertex(7.0, 16.0),
    ], role: GlyphRole.line),
    GlyphPath('M17 9.2A4.5 4.5 0 0 1 17 14.8', role: GlyphRole.line),
    GlyphPath('M19.5 7A7.8 7.8 0 0 1 19.5 17', role: GlyphRole.line),
  ]);

  /// 允许与其他 APP 共同播放：双轨共播。
  static const dualTrackAudio = Glyph([
    GlyphBox(3.5, 4.5, 20.5, 10.7, 2.5),
    GlyphBox(3.5, 13.3, 20.5, 19.5, 2.5),
    GlyphPolyline([
      GlyphVertex(7.5, 7.6),
      GlyphVertex(12.5, 7.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(7.5, 16.4),
      GlyphVertex(15.5, 16.4),
    ], role: GlyphRole.detail),
  ]);

  /// 歌词设置（5A）：圆角歌词气泡。
  static const lyricsBubble = Glyph([
    GlyphPath(
      'M4 6.5A3 3 0 0 1 7 3.5H17A3 3 0 0 1 20 6.5V13.5'
      'A3 3 0 0 1 17 16.5H11.5L7.5 20V16.5H7A3 3 0 0 1 4 13.5Z',
    ),
    GlyphPolyline([
      GlyphVertex(8.0, 8.5),
      GlyphVertex(16.0, 8.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.0, 12.0),
      GlyphVertex(13.0, 12.0),
    ], role: GlyphRole.detail),
  ]);

  /// 批量下载音质（6B）：圆形下载徽。
  static const batchDownload = Glyph([
    GlyphCircle(12.0, 12.0, 8.8),
    GlyphPolyline([
      GlyphVertex(12.0, 7.4),
      GlyphVertex(12.0, 13.8),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9.1, 11.1),
      GlyphVertex(12.0, 14.0, 0.4),
      GlyphVertex(14.9, 11.1),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.8, 16.7),
      GlyphVertex(15.2, 16.7),
    ], role: GlyphRole.detail),
  ]);

  /// 文件命名格式（7A）：标签画笔。
  static const fileRename = Glyph([
    GlyphPolyline([
      GlyphVertex(4.0, 17.5, 0.5),
      GlyphVertex(4.0, 20.0, 0.5),
      GlyphVertex(6.5, 20.0, 0.5),
      GlyphVertex(16.3, 10.2, 0.5),
      GlyphVertex(13.8, 7.7, 0.5),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(12.5, 9.0),
      GlyphVertex(15.0, 11.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(14.0, 20.0),
      GlyphVertex(20.0, 20.0),
    ], role: GlyphRole.line),
  ]);

  /// 添加扫描目录（8A）：圆润文件夹 + 加号。
  static const addFolder = Glyph([
    GlyphPath(
      'M3.5 7.5A2.5 2.5 0 0 1 6 5H9.6L11.6 7.2H18'
      'A2.5 2.5 0 0 1 20.5 9.7V17.5A2.5 2.5 0 0 1 18 20H6'
      'A2.5 2.5 0 0 1 3.5 17.5Z',
    ),
    GlyphPolyline([
      GlyphVertex(12.0, 11.0),
      GlyphVertex(12.0, 16.0),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9.5, 13.5),
      GlyphVertex(14.5, 13.5),
    ], role: GlyphRole.detail),
  ]);

  /// 导出配置（9A 上箭）：托盘上箭。
  static const exportConfig = Glyph([
    GlyphPath('M4 14.5V17.5A2.5 2.5 0 0 0 6.5 20H17.5A2.5 2.5 0 0 0 20 17.5V14.5', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 14.5),
      GlyphVertex(12.0, 4.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.5, 8.0),
      GlyphVertex(12.0, 4.5, 0.4),
      GlyphVertex(15.5, 8.0),
    ], role: GlyphRole.line),
  ]);

  /// 导入配置（9A 下箭）：托盘下箭。
  static const importConfig = Glyph([
    GlyphPath('M4 14.5V17.5A2.5 2.5 0 0 0 6.5 20H17.5A2.5 2.5 0 0 0 20 17.5V14.5', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.0, 4.5),
      GlyphVertex(12.0, 14.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.5, 11.0),
      GlyphVertex(12.0, 14.5, 0.4),
      GlyphVertex(15.5, 11.0),
    ], role: GlyphRole.line),
  ]);

  /// 跳过启动页（10B）：跃过卡片。
  static const skipSplash = Glyph([
    GlyphPath(
      'M12.5 19.5H6A2.5 2.5 0 0 1 3.5 17V7A2.5 2.5 0 0 1 6 4.5H12.5',
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(11.0, 12.0),
      GlyphVertex(20.5, 12.0),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.2, 8.7),
      GlyphVertex(20.5, 12.0, 0.4),
      GlyphVertex(17.2, 15.3),
    ], role: GlyphRole.line),
  ]);

  /// 方形专辑封面（11A）：方封唱片弧。
  static const squareCover = Glyph([
    GlyphBox(3.5, 3.5, 20.5, 20.5, 2.6),
    GlyphPath('M8.5 12A3.5 3.5 0 0 1 12 8.5', role: GlyphRole.detail),
    GlyphCircle(12.0, 12.0, 1.2, role: GlyphRole.detail, solid: true),
  ]);

  /// 底栏播放器模式（12B）：悬浮播放胶囊。
  static const bottomBarMode = Glyph([
    GlyphPath(
      'M4.5 11.5V6.5A2.5 2.5 0 0 1 7 4H17A2.5 2.5 0 0 1 19.5 6.5V11.5',
      role: GlyphRole.line,
    ),
    GlyphBox(3.5, 14.0, 20.5, 20.0, 3.0),
    GlyphCircle(7.2, 17.0, 1.1, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(10.5, 17.0),
      GlyphVertex(16.5, 17.0),
    ], role: GlyphRole.detail),
  ]);

  /// 快捷键（13A）：极简键盘。
  static const shortcuts = Glyph([
    GlyphBox(2.8, 5.5, 21.2, 18.5, 3.0),
    GlyphCircle(6.8, 9.8, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(10.3, 9.8, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(13.7, 9.8, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(17.2, 9.8, 0.9, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(8.2, 14.2),
      GlyphVertex(15.8, 14.2),
    ], role: GlyphRole.detail),
  ]);

  /// 歌词字重（14A）：粗细词行对比。
  static const lyricWeight = Glyph([
    GlyphPath(
      'M4.5 6.8H19.5A1.2 1.2 0 0 1 19.5 9.2H4.5A1.2 1.2 0 0 1 4.5 6.8Z',
      role: GlyphRole.line,
      solid: true,
    ),
    GlyphPolyline([
      GlyphVertex(4.5, 13.0),
      GlyphVertex(16.5, 13.0),
    ], role: GlyphRole.line),
    GlyphPath(
      'M4.5 17.2H13.5A0.6 0.6 0 0 1 13.5 18.4H4.5A0.6 0.6 0 0 1 4.5 17.2Z',
      role: GlyphRole.line,
      solid: true,
    ),
  ]);

  /// 沉浸式播放效果（15A）：全景流光框。
  static const immersivePlayer = Glyph([
    GlyphPath(
      'M3.5 6.5C9 8.3 15 8.3 20.5 6.5V17.5C15 15.7 9 15.7 3.5 17.5Z',
    ),
    GlyphCircle(12.0, 12.0, 1.4, role: GlyphRole.detail, solid: true),
  ]);

  /// 车机 / Pad 模式（16A）：极简座舱屏。
  static const carPadMode = Glyph([
    GlyphBox(2.8, 5.0, 21.2, 18.5, 3.2),
    GlyphPolyline([
      GlyphVertex(8.2, 5.4),
      GlyphVertex(8.2, 18.1),
    ], role: GlyphRole.detail),
    GlyphCircle(5.5, 9.5, 0.9, role: GlyphRole.detail, solid: true),
    GlyphCircle(5.5, 13.5, 0.9, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12.2, 10.5),
      GlyphVertex(12.2, 13.1),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(14.8, 9.0),
      GlyphVertex(14.8, 14.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(17.4, 10.2),
      GlyphVertex(17.4, 13.4),
    ], role: GlyphRole.detail),
  ]);
}
