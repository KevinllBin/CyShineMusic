import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_color_swatches.dart';
import 'package:prism_ui/prism_palette.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/widgets/app_confirmation_buttons.dart';
import '../../player/desktop_lyrics.dart';
import 'lyric_font_controls.dart';
import 'settings_action.dart';
import 'settings_menu.dart';
import 'settings_sheet.dart';

class DesktopLyricsSettings extends ConsumerWidget {
  const DesktopLyricsSettings({super.key});

  Future<void> _editColor(
    BuildContext context,
    WidgetRef ref, {
    int? replacing,
  }) async {
    final initial = replacing == null
        ? Color(ref.read(desktopLyricsProvider).selectedColor)
        : Color(replacing);
    ModalRoute<dynamic>? route;
    final result = await showSettingsSheet<int>(
      context: context,
      showDragHandle: true,
      heightFraction: 0.9,
      maxHeight: 720,
      detents: const [0.9],
      builder: (context) {
        route = ModalRoute.of(context);
        return _DesktopLyricColorEditor(initial: initial);
      },
    );
    if (route != null) await route!.completed;
    if (result == null || !context.mounted) return;
    ref
        .read(desktopLyricsProvider.notifier)
        .saveColor(Color(result), replacing: replacing);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(desktopLyricsProvider);
    final notifier = ref.read(desktopLyricsProvider.notifier);
    final alignmentIcon = switch (options.alignment) {
      DesktopLyricAlignment.left => Icons.format_align_left_rounded,
      DesktopLyricAlignment.center => Icons.format_align_center_rounded,
      DesktopLyricAlignment.right => Icons.format_align_right_rounded,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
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
                icon: Icons.border_color_rounded,
                title: '歌词描边',
                subtitle: '为歌词添加深色描边，提高在浅色背景上的可读性',
                value: options.stroke,
                onChanged: (value) => notifier.update(stroke: value),
              ),
              SettingsMenuAction(
                menuId: 'desktop-lyrics-alignment',
                icon: alignmentIcon,
                title: '对齐方式',
                options: [
                  for (final mode in DesktopLyricAlignment.values)
                    SettingsMenuOption(
                      id: mode.name,
                      label: mode.label,
                      selected: options.alignment == mode,
                      onSelected: () => notifier.update(alignment: mode),
                    ),
                ],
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
                child: LyricStyleControl(
                  icon: Icons.format_size_rounded,
                  label: '桌面歌词字号',
                  value: options.fontSize.toDouble(),
                  min: DesktopLyricsOptions.minSize.toDouble(),
                  max: DesktopLyricsOptions.maxSize.toDouble(),
                  step: 1,
                  onChangeEnd: (v) => notifier.update(fontSize: v.round()),
                ),
              ),
            ],
          ],
        ),
        if (options.enabled) ...[
          prism.InfoHeader(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            info: prism.Info(
              label: '歌词颜色 · ${options.colorLabel}',
              glyph: AppGlyphs.palette,
            ),
            actions: [
              if (!options.isDefaultColors)
                prism.TonalButtonTheme(
                  size: prism.TonalButtonSize.section,
                  child: prism.ElasticPress(
                    child: prism.IconButton(
                      tooltip: '恢复默认颜色',
                      onPressed: notifier.resetColors,
                      icon: const GlyphIcon(AppGlyphs.reset),
                    ),
                  ),
                ),
            ],
          ),
          PrismColorSwatches(
            colors: options.palette,
            selected: options.selectedColor,
            systemColor: Color(options.selectedColor),
            onSelect: (color) {
              if (color != null) notifier.selectColor(color);
            },
            onEdit: (color) => _editColor(context, ref, replacing: color),
            onDelete: notifier.deleteColor,
            onAdd: () => _editColor(context, ref),
          ),
        ],
      ],
    );
  }
}

class _DesktopLyricColorEditor extends StatefulWidget {
  const _DesktopLyricColorEditor({required this.initial});

  final Color initial;

  @override
  State<_DesktopLyricColorEditor> createState() =>
      _DesktopLyricColorEditorState();
}

class _DesktopLyricColorEditorState extends State<_DesktopLyricColorEditor> {
  late final _color = ValueNotifier(widget.initial);

  @override
  void dispose() {
    _color.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsSheetLayout(
    title: '自定义歌词颜色',
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      children: [
        ValueListenableBuilder(
          valueListenable: _color,
          builder: (_, color, _) => prism.Card(
            inert: true,
            shape: prism.AppShape.xl,
            padding: const EdgeInsets.all(12),
            child: Row(
              spacing: 16,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.black12),
                  ),
                ),
                Expanded(
                  child: HexColorField(
                    color: color,
                    onChanged: (value) => _color.value = value,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Palette(controller: _color),
      ],
    ),
    actions: [
      AppConfirmationButtons(
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: () => Navigator.of(context).pop(_color.value.toARGB32()),
        confirmChild: const Text('应用'),
      ),
    ],
  );
}
