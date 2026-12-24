import 'package:flutter/material.dart';

import '../models/enums.dart';

typedef QualityBadgeStyle = ({
  String label,
  Color background,
  Color foreground,
});

QualityBadgeStyle qualityBadgeStyle(
  ColorScheme scheme,
  String raw, {
  MusicSource? source,
}) {
  final normalized = raw.trim().toLowerCase();
  final label = qualityBadgeLabel(raw, source: source);
  if (normalized == 'atmos_plus' ||
      normalized == 'atmos+' ||
      normalized == 'atmosplus' ||
      normalized == 'atmos') {
    return (
      label: label,
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
    );
  }
  if (normalized == 'master' ||
      normalized.contains('hi') ||
      normalized.contains('hr') ||
      normalized.contains('24bit')) {
    return (
      label: label,
      background: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
    );
  }
  if (normalized == 'alac' ||
      normalized.contains('flac') ||
      normalized.contains('lossless') ||
      normalized == 'sq' ||
      normalized == 'wav' ||
      normalized == 'ape' ||
      normalized == 'aiff' ||
      normalized == 'aif' ||
      normalized == 'wv' ||
      normalized == 'dsf') {
    return (
      label: label,
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
    );
  }
  return (
    label: label,
    background: scheme.surfaceContainerHighest,
    foreground: scheme.onSurfaceVariant,
  );
}
