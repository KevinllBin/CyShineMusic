import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

enum SettingsSection {
  network(
    title: '音源与网络',
    subtitle: '音源管理、WebDAV 同步、网络适配与平台顺序',
    icon: Icons.cloud_outlined,
  ),
  playback(
    title: '搜索与播放',
    subtitle: '搜索源、默认搜索平台、播放音质、均衡器与蓝牙歌词',
    icon: Icons.play_circle_outline_rounded,
  ),
  downloads(
    title: '权限、下载与目录',
    subtitle: '存储授权、下载音质、文件命名、下载位置与音乐扫描文件夹',
    icon: Icons.folder_shared_outlined,
  ),
  appearance(
    title: '外观',
    subtitle: '主题、应用图标、导航、车机适配与播放界面',
    icon: Icons.palette_outlined,
  ),
  shortcuts(
    title: '键盘快捷键',
    subtitle: '应用内快捷键与全局快捷键',
    icon: Icons.keyboard_outlined,
  ),
  about(title: '关于', subtitle: '当前版本与检查更新', icon: Icons.info_outline_rounded),
  debug(title: '调试', subtitle: '调试模式与日志控制台', icon: Icons.bug_report_outlined);

  const SettingsSection({
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  final String title;
  final String subtitle;
  final IconData icon;

  String get displayTitle =>
      this == downloads &&
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.iOS)
      ? '下载与目录'
      : title;

  String get location => '/settings/$name';

  static Iterable<SettingsSection> get available => values.where(
    (section) =>
        section != shortcuts ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows),
  );

  static SettingsSection? fromLocation(String location) {
    for (final section in available) {
      if (section.location == location) return section;
    }
    return null;
  }
}

String? settingsParentLocation(String location) {
  if (SettingsSection.fromLocation(location) != null) return '/settings';
  return switch (location) {
    '/settings/sources' ||
    '/settings/webdav' => SettingsSection.network.location,
    '/settings/equalizer' => SettingsSection.playback.location,
    '/debug' => SettingsSection.debug.location,
    _ => null,
  };
}
