import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../player/desktop_lyrics.dart';
import 'lyric_font_controls.dart';
import 'settings_action.dart';
import 'settings_menu.dart';

class DesktopLyricsSettings extends ConsumerWidget {
  const DesktopLyricsSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(desktopLyricsProvider);
    final notifier = ref.read(desktopLyricsProvider.notifier);
    return SettingsCard(
      title: '桌面歌词',
      children: [
        SettingsSwitchAction(
          icon: Icons.lyrics_rounded,
          title: '显示桌面歌词',
          subtitle: '悬停控制播放，拖动歌词移动窗口，拖动边缘调整大小',
          value: options.enabled,
          onChanged: (value) => notifier.update(enabled: value),
        ),
        if (options.enabled) ...[
          SettingsSwitchAction(
            icon: Icons.lock_outline_rounded,
            title: '锁定并穿透鼠标',
            subtitle: '悬停时只显示解锁按钮，也可以从托盘菜单解锁',
            value: options.locked,
            onChanged: (value) => notifier.update(locked: value),
          ),
          SettingsSwitchAction(
            icon: Icons.picture_in_picture_alt_rounded,
            title: '常显半透明底色',
            value: options.background,
            onChanged: (value) => notifier.update(background: value),
          ),
          SettingsMenuAction(
            menuId: 'desktop-lyrics-subtitle',
            icon: Icons.translate_rounded,
            title: '第二行',
            options: [
              for (final mode in DesktopLyricSubtitle.values)
                SettingsMenuOption(
                  id: mode.name,
                  label: mode.label,
                  selected: options.subtitle == mode,
                  onSelected: () => notifier.update(subtitle: mode),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text('高亮颜色 · ${options.color.label}')),
                    for (final color in DesktopLyricColor.values)
                      _ColorButton(
                        color: color,
                        selected: color == options.color,
                        onPressed: () => notifier.update(color: color),
                      ),
                  ],
                ),
                const Divider(height: 24),
                LyricStyleControl(
                  icon: Icons.format_size_rounded,
                  label: '桌面歌词字号',
                  value: options.fontSize.toDouble(),
                  min: DesktopLyricsOptions.minSize.toDouble(),
                  max: DesktopLyricsOptions.maxSize.toDouble(),
                  step: 1,
                  onChangeEnd: (v) => notifier.update(fontSize: v.round()),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ColorButton extends StatelessWidget {
  const _ColorButton({
    required this.color,
    required this.selected,
    required this.onPressed,
  });

  final DesktopLyricColor color;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: prism.IconButton(
      tooltip: color.label,
      onPressed: onPressed,
      icon: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.black12),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xff000000 | color.top),
              Color(0xff000000 | color.bottom),
            ],
          ),
        ),
        child: selected
            ? const Icon(
                Icons.check_rounded,
                size: 18,
                color: Color(0xff192234),
              )
            : null,
      ),
    ),
  );
}
