import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/log_category.dart';
import '../../../theme/app_theme.dart';
import '../debug_log_entry.dart';

typedef DebugLogTone = ({Color background, Color foreground, Color accent});

DebugLogTone debugLogLevelTone(ColorScheme scheme, DebugLogLevel level) {
  final dark = scheme.brightness == Brightness.dark;
  return switch (level) {
    DebugLogLevel.error => (
      background: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
      accent: scheme.error,
    ),
    DebugLogLevel.warning => dark
        ? (
            background: const Color(0xFF3E2D12),
            foreground: const Color(0xFFFFD080),
            accent: const Color(0xFFFFB74D),
          )
        : (
            background: const Color(0xFFFFF1D6),
            foreground: const Color(0xFF8A5000),
            accent: const Color(0xFFD98200),
          ),
    DebugLogLevel.success => dark
        ? (
            background: const Color(0xFF13331F),
            foreground: const Color(0xFF8DE6A2),
            accent: const Color(0xFF5BD47A),
          )
        : (
            background: const Color(0xFFDCF5E4),
            foreground: const Color(0xFF146C34),
            accent: const Color(0xFF1F9D4E),
          ),
    DebugLogLevel.info => (
      background: scheme.surfaceContainerHigh,
      foreground: scheme.onSurfaceVariant,
      accent: scheme.outline,
    ),
  };
}

DebugLogTone debugLogScopeTone(ColorScheme scheme, DebugLogEntry entry) {
  if (entry.isCrash) return debugLogLevelTone(scheme, DebugLogLevel.error);
  final dark = scheme.brightness == Brightness.dark;
  return switch (entry.category) {
    AppLogCategory.playback => (
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
      accent: scheme.primary,
    ),
    AppLogCategory.smartTransition => (
      background: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
      accent: scheme.tertiary,
    ),
    AppLogCategory.musicSource => (
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
      accent: scheme.secondary,
    ),
    AppLogCategory.download => dark
        ? (
            background: const Color(0xFF3A2814),
            foreground: const Color(0xFFFFCC80),
            accent: const Color(0xFFFFB74D),
          )
        : (
            background: const Color(0xFFFFEFE0),
            foreground: const Color(0xFF8E4B00),
            accent: const Color(0xFFD47600),
          ),
    AppLogCategory.search => dark
        ? (
            background: const Color(0xFF162C47),
            foreground: const Color(0xFF9AC5FF),
            accent: const Color(0xFF64B5F6),
          )
        : (
            background: const Color(0xFFE1EEFF),
            foreground: const Color(0xFF1452A3),
            accent: const Color(0xFF1E6CE0),
          ),
    AppLogCategory.application => (
      background: scheme.surfaceContainerHigh,
      foreground: scheme.onSurfaceVariant,
      accent: scheme.outline,
    ),
  };
}

class DebugLogItemRow extends StatelessWidget {
  const DebugLogItemRow({
    super.key,
    required this.entry,
    required this.position,
    required this.queryTokens,
    required this.onTap,
    required this.onLongPress,
  });

  final DebugLogEntry entry;
  final prism.ItemPosition position;
  final List<String> queryTokens;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prismScheme = prism.Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final baseFill = prism.SurfaceLevel.card.colorOf(prismScheme);
    final levelTone = debugLogLevelTone(scheme, entry.level);
    final scopeTone = debugLogScopeTone(scheme, entry);

    final rowFill = switch (entry.level) {
      DebugLogLevel.error => Color.alphaBlend(
        scheme.error.withValues(alpha: dark ? 0.13 : 0.065),
        baseFill,
      ),
      DebugLogLevel.warning => Color.alphaBlend(
        levelTone.accent.withValues(alpha: dark ? 0.09 : 0.05),
        baseFill,
      ),
      _ => baseFill,
    };

    final radius = prism.listItemRadiusOf(position);
    final showDivider =
        position != prism.ItemPosition.end &&
        position != prism.ItemPosition.startAndEnd;
    final messageStyle = TextStyle(
      color: entry.level == DebugLogLevel.error
          ? (dark ? const Color(0xFFFFCFC9) : scheme.onSurface)
          : scheme.onSurface,
      fontFamily: 'monospace',
      fontFamilyFallback: AppTheme.fontFallback,
      fontSize: 12.5,
      height: 1.44,
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: onLongPress,
      child: prism.PressSurface(
        fill: rowFill,
        shape: prism.AppShape.of(radius),
        onPressed: onTap,
        clipsChild: true,
        child: Stack(
          children: [
            if (entry.level == DebugLogLevel.error ||
                entry.level == DebugLogLevel.warning)
              Positioned(
                left: 0,
                top: 10,
                bottom: 10,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: levelTone.accent,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(3),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: entry.level == DebugLogLevel.info
                                    ? scopeTone.accent.withValues(alpha: 0.72)
                                    : levelTone.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: prism.TonalChip(
                                label: entry.scope,
                                color: scopeTone.background,
                                foregroundColor: scopeTone.foreground,
                              ),
                            ),
                            if (entry.level == DebugLogLevel.error &&
                                !entry.isCrash) ...[
                              const SizedBox(width: 6),
                              prism.TonalChip(
                                label: '错误',
                                color: levelTone.background,
                                foregroundColor: levelTone.foreground,
                              ),
                            ] else if (entry.level ==
                                DebugLogLevel.warning) ...[
                              const SizedBox(width: 6),
                              prism.TonalChip(
                                label: '警告',
                                color: levelTone.background,
                                foregroundColor: levelTone.foreground,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (entry.timeLabel.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            entry.timeLabel,
                            style: prism.AppTextStyle.caption2
                                .of(context)
                                .copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text.rich(
                    _highlightedMessage(
                      entry.message,
                      queryTokens,
                      baseStyle: messageStyle,
                      highlightBackground: scheme.primaryContainer,
                      highlightForeground: scheme.onPrimaryContainer,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (showDivider)
              Positioned(
                left: 14,
                right: 14,
                bottom: 0,
                child: ColoredBox(
                  color: scheme.outlineVariant.withValues(
                    alpha: dark ? 0.34 : 0.45,
                  ),
                  child: const SizedBox(height: 0.75),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

TextSpan _highlightedMessage(
  String text,
  List<String> tokens, {
  required TextStyle baseStyle,
  required Color highlightBackground,
  required Color highlightForeground,
}) {
  if (tokens.isEmpty) return TextSpan(text: text, style: baseStyle);
  final pattern = RegExp(
    tokens.map(RegExp.escape).join('|'),
    caseSensitive: false,
  );
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }
    spans.add(
      TextSpan(
        text: text.substring(match.start, match.end),
        style: baseStyle.copyWith(
          backgroundColor: highlightBackground,
          color: highlightForeground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  return TextSpan(style: baseStyle, children: spans);
}
