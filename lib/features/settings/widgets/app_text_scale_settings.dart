import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/app_font_service.dart';

/// App-wide text scaling control modeled after FlClash's `ThemeTextScaleItem`.
class AppTextScaleSettingsSection extends ConsumerStatefulWidget {
  const AppTextScaleSettingsSection({super.key});

  @override
  ConsumerState<AppTextScaleSettingsSection> createState() =>
      _AppTextScaleSettingsSectionState();
}

class _AppTextScaleSettingsSectionState
    extends ConsumerState<AppTextScaleSettingsSection> {
  double? _draft;

  Widget _buildPreviewRow(
    BuildContext context, {
    required double scale,
    required String percent,
    required prism.SurfaceLevel level,
  }) {
    final colorScheme = prism.Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topLeft,
            child: MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text('Aa', style: prism.AppTextStyle.title3.of(context)),
                  Text(
                    '预览应用文字缩放效果',
                    style: prism.AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: ShapeDecoration(
            color: level.next.colorOf(colorScheme),
            shape: prism.AppShape.full,
          ),
          child: Text(
            percent,
            style: prism.AppTextStyle.subheadline
                .of(context, emphasized: true)
                .copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildSliderRow(
    BuildContext context, {
    required AppTextScaleSettings textScale,
    required double scale,
    required String percent,
    required int divisions,
  }) {
    final colorScheme = prism.Theme.of(context).colorScheme;
    return MediaQuery.withNoTextScaling(
      child: Row(
        spacing: 12,
        children: [
          ExcludeSemantics(
            child: Text(
              'A',
              style: prism.AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: prism.Slider(
              key: const ValueKey('app-text-scale-slider'),
              min: kMinTextScale,
              max: kMaxTextScale,
              divisions: divisions,
              value: scale,
              label: percent,
              onChanged: textScale.enable
                  ? (value) => setState(() => _draft = value)
                  : null,
              onChangeEnd: (value) {
                setState(() => _draft = null);
                ref.read(appTextScaleProvider.notifier).setScale(value);
              },
            ),
          ),
          ExcludeSemantics(
            child: Text(
              'A',
              style: prism.AppTextStyle.title2
                  .of(context)
                  .copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = prism.Theme.of(context).colorScheme;
    final textScale = ref.watch(appTextScaleProvider);
    final systemScale = systemTextScaleOf(
      context,
    ).clamp(kMinTextScale, kMaxTextScale).toDouble();
    final scale = _draft ?? (textScale.enable ? textScale.scale : systemScale);
    final percent = '${(scale * 100).round()}%';
    const level = prism.SurfaceLevel.card;
    final divisions = ((kMaxTextScale - kMinTextScale) / kTextScaleStep)
        .round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        prism.InfoHeader(
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          info: const prism.Info(label: '文本缩放', glyph: AppGlyphs.textSize),
          actions: [
            if (textScale.enable && textScale.scale != 1.0)
              prism.TonalButtonTheme(
                size: prism.TonalButtonSize.section,
                child: prism.ElasticPress(
                  child: prism.IconButton(
                    key: const ValueKey('app-text-scale-reset'),
                    tooltip: '恢复默认缩放',
                    onPressed: () {
                      setState(() => _draft = null);
                      ref.read(appTextScaleProvider.notifier).resetScale();
                    },
                    icon: const GlyphIcon(AppGlyphs.reset),
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          // Bottom up, so the segmented control paints over the card.
          child: Column(
            verticalDirection: VerticalDirection.up,
            spacing: 8,
            children: [
              Container(
                padding: const EdgeInsets.all(16).copyWith(bottom: 12),
                decoration: ShapeDecoration(
                  color: level.colorOf(colorScheme),
                  shape: prism.AppShape.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildPreviewRow(
                      context,
                      scale: scale,
                      percent: percent,
                      level: level,
                    ),
                    const SizedBox(height: 8),
                    _buildSliderRow(
                      context,
                      textScale: textScale,
                      scale: scale,
                      percent: percent,
                      divisions: divisions,
                    ),
                  ],
                ),
              ),
              prism.SegmentedControl<bool>(
                key: const ValueKey('app-text-scale-mode'),
                segments: const [(false, '跟随系统'), (true, '自定义')],
                value: textScale.enable,
                onChanged: (value) {
                  setState(() => _draft = null);
                  ref.read(appTextScaleProvider.notifier).setEnabled(value);
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
