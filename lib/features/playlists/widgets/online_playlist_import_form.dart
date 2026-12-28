import 'package:flutter/material.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../search/widgets/platform_identity.dart';

class OnlinePlaylistImportForm extends StatelessWidget {
  const OnlinePlaylistImportForm({
    super.key,
    required this.controller,
    required this.source,
    required this.loading,
    required this.saving,
    required this.onSourceChanged,
    required this.onInputChanged,
    required this.onPaste,
    required this.onClear,
    required this.onParse,
  });

  final TextEditingController controller;
  final MusicSource source;
  final bool loading;
  final bool saving;
  final ValueChanged<MusicSource> onSourceChanged;
  final ValueChanged<String> onInputChanged;
  final VoidCallback onPaste;
  final VoidCallback onClear;
  final VoidCallback onParse;

  @override
  Widget build(BuildContext context) {
    final enabled = !loading && !saving;
    final sourceMenu = _ImportSourceMenu(
      source: source,
      onChanged: enabled ? onSourceChanged : null,
    );
    final input = prism.FilledInputTheme(
      borderRadius: prism.AppRadius.md,
      contentPadding: const EdgeInsets.symmetric(vertical: 10),
      child: Semantics(
        label: '歌单链接或 ID',
        child: prism.TextField(
          controller: controller,
          enabled: enabled,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          maxLines: 2,
          minLines: 1,
          style: prism.AppTextStyle.subheadline.of(context),
          decoration: prism.InputDecoration(
            hintText: source == MusicSource.all
                ? '歌单链接或 ID'
                : '${source.label}歌单链接或 ID',
            hintMaxLines: 2,
            prefixIcon: const GlyphIcon(AppGlyphs.link, size: 20),
            suffixIcon: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, value, _) => value.text.isEmpty
                  ? prism.IconButton(
                      tooltip: '粘贴',
                      onPressed: enabled ? onPaste : null,
                      icon: const Icon(Icons.content_paste_rounded, size: 19),
                    )
                  : prism.IconButton(
                      tooltip: '清空',
                      onPressed: enabled ? onClear : null,
                      icon: const GlyphIcon(Glyphs.clearField, size: 18),
                    ),
            ),
          ),
          onChanged: onInputChanged,
          onSubmitted: enabled ? (_) => onParse() : null,
        ),
      ),
    );
    final parse = prism.FilledButton(
      onPressed: enabled ? onParse : null,
      style: const prism.ButtonStyle(
        shape: prism.AppShape.md,
        minimumSize: Size(112, 48),
        visualDensity: prism.VisualDensity.standard,
        padding: EdgeInsets.symmetric(horizontal: 16),
      ),
      child: Text(loading ? '解析中' : '解析歌单'),
    );

    return prism.Card(
      inert: true,
      shape: prism.AppShape.xl,
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final labelWidth = MediaQuery.textScalerOf(context).scale(15) * 4;
          final width = constraints.maxWidth;
          if (width >= 440 + labelWidth * 2) {
            return Row(
              spacing: 10,
              children: [
                sourceMenu,
                Expanded(child: input),
                parse,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              input,
              if (width >= 146 + labelWidth * 2)
                Row(
                  spacing: 10,
                  children: [
                    Expanded(child: sourceMenu),
                    Expanded(child: parse),
                  ],
                )
              else ...[
                sourceMenu,
                parse,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ImportSourceMenu extends StatelessWidget {
  const _ImportSourceMenu({required this.source, required this.onChanged});

  final MusicSource source;
  final ValueChanged<MusicSource>? onChanged;

  static const _sources = [
    MusicSource.all,
    MusicSource.kw,
    MusicSource.kg,
    MusicSource.tx,
    MusicSource.wy,
    MusicSource.mg,
    MusicSource.qs,
  ];

  Widget _icon(MusicSource source) => source == MusicSource.all
      ? const Icon(Icons.auto_awesome_rounded, size: 18)
      : MusicPlatformIcon(source: source);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return prism.PopupAnchor(
      placement: prism.PopupPlacement.overAnchorStart,
      targetBuilder: (open) => prism.TextButton(
        onPressed: onChanged == null ? null : open,
        style: prism.ButtonStyle.from(
          shape: prism.AppShape.md,
          minimumSize: const Size(0, 48),
          visualDensity: prism.VisualDensity.standard,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: scheme.onSurface,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            _icon(source),
            Flexible(
              child: Text(
                source == MusicSource.all ? '自动识别' : source.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            GlyphIcon(
              AppGlyphs.chevronDown,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
      popupBuilder: (_) => prism.PopupMenu(
        items: [
          for (final item in _sources)
            prism.PopupMenuItem(
              label: item == MusicSource.all ? '自动识别' : item.fullName,
              leading: _icon(item),
              checked: item == source,
              executeImmediately: true,
              onPressed: () {
                if (item != source) onChanged?.call(item);
              },
            ),
        ],
      ),
    );
  }
}
