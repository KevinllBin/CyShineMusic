import 'package:flutter/material.dart';

import '../../../core/models/enums.dart';
import '../../../core/services/local_audio_source.dart';
import '../../downloads/download_history_entry.dart';
import '../playback_history_entry.dart';

enum HistoryTab { songs, collections }

enum HistoryRecencyBucket {
  today('今天'),
  yesterday('昨天'),
  last7Days('近 7 天'),
  earlier('更早');

  const HistoryRecencyBucket(this.label);

  final String label;
}

@immutable
class HistoryDateGroup {
  const HistoryDateGroup({required this.bucket, required this.entries});

  final HistoryRecencyBucket bucket;
  final List<PlaybackHistoryEntry> entries;
}

List<HistoryDateGroup> groupHistoryByDate(
  List<PlaybackHistoryEntry> entries, {
  DateTime? now,
}) {
  if (entries.isEmpty) return const [];
  final reference = (now ?? DateTime.now()).toLocal();
  final todayStart = DateTime(reference.year, reference.month, reference.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final last7DaysStart = todayStart.subtract(const Duration(days: 6));

  final buckets = <HistoryRecencyBucket, List<PlaybackHistoryEntry>>{};
  for (final entry in entries) {
    final local = entry.playedAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final HistoryRecencyBucket bucket;
    if (!day.isBefore(todayStart)) {
      bucket = HistoryRecencyBucket.today;
    } else if (!day.isBefore(yesterdayStart)) {
      bucket = HistoryRecencyBucket.yesterday;
    } else if (!day.isBefore(last7DaysStart)) {
      bucket = HistoryRecencyBucket.last7Days;
    } else {
      bucket = HistoryRecencyBucket.earlier;
    }
    buckets.putIfAbsent(bucket, () => <PlaybackHistoryEntry>[]).add(entry);
  }

  return [
    for (final bucket in HistoryRecencyBucket.values)
      if (buckets[bucket] case final group? when group.isNotEmpty)
        HistoryDateGroup(
          bucket: bucket,
          entries: List<PlaybackHistoryEntry>.unmodifiable(group),
        ),
  ];
}

String formatHistoryTime(
  DateTime date, {
  DateTime? now,
  bool compact = true,
}) {
  final local = date.toLocal();
  final reference = (now ?? DateTime.now()).toLocal();
  final todayStart = DateTime(reference.year, reference.month, reference.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final day = DateTime(local.year, local.month, local.day);

  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  final time = '$hh:$mm';

  if (!day.isBefore(todayStart)) return time;
  if (!day.isBefore(yesterdayStart)) {
    return compact ? time : '昨天 $time';
  }
  if (local.year == reference.year) {
    final month = local.month.toString().padLeft(2, '0');
    final dayNum = local.day.toString().padLeft(2, '0');
    return '$month-$dayNum $time';
  }
  final month = local.month.toString().padLeft(2, '0');
  final dayNum = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$dayNum';
}

bool matchesHistoryQuery(PlaybackHistoryEntry entry, String lowerQuery) {
  if (lowerQuery.isEmpty) return true;
  if (entry.name.toLowerCase().contains(lowerQuery)) return true;
  if (entry.artist.toLowerCase().contains(lowerQuery)) return true;
  if (entry.albumName.toLowerCase().contains(lowerQuery)) return true;
  if (entry.type.label.toLowerCase().contains(lowerQuery)) return true;
  final sourceLabel = entry.source == MusicSource.all ? '本地' : entry.source.label;
  return sourceLabel.toLowerCase().contains(lowerQuery);
}

bool isHistorySongPlayable(PlaybackHistoryEntry entry) {
  final path = entry.localPath?.trim();
  if (path != null && path.isNotEmpty && isLocalAudioSourceAvailable(path)) {
    return true;
  }
  return entry.musicJson != null;
}

DownloadHistoryEntry historyEntryToDownloadEntry(PlaybackHistoryEntry entry) {
  return DownloadHistoryEntry(
    id: entry.id,
    musicId: entry.itemId,
    name: entry.name,
    singer: entry.artist,
    albumName: entry.albumName,
    sourceCode: entry.sourceCode,
    qualityCode: entry.qualityCode ?? Quality.k128.code,
    status: DownloadHistoryStatus.completed,
    createdAt: entry.playedAt,
    savedPath: entry.localPath,
    picUrl: entry.coverUrl,
    musicJson: entry.musicJson,
  );
}

bool isHistorySongPlaying(
  PlaybackHistoryEntry entry, {
  String? playingTrackId,
  String? playingFilePath,
}) {
  final entryPath = entry.localPath?.trim();
  final currentPath = playingFilePath?.trim();
  if (entryPath != null &&
      entryPath.isNotEmpty &&
      currentPath != null &&
      currentPath.isNotEmpty &&
      entryPath == currentPath) {
    return true;
  }
  if (playingTrackId == null || playingTrackId.isEmpty) return false;
  if (playingTrackId == entry.itemId ||
      playingTrackId == entry.id ||
      playingTrackId == '${entry.id}:local' ||
      playingTrackId == '${entry.itemId}:remote') {
    return true;
  }
  final musicId = entry.musicJson?['id']?.toString().trim();
  if (musicId != null &&
      musicId.isNotEmpty &&
      playingTrackId == '${entry.sourceCode}:$musicId:remote') {
    return true;
  }
  return false;
}

({String label, Color background, Color foreground})? historyQualityStyle(
  ColorScheme scheme,
  String? qualityCode,
) {
  final raw = qualityCode?.trim() ?? '';
  if (raw.isEmpty) return null;
  final normalized = raw.toLowerCase();
  final isAtmosPlus =
      normalized == 'atmos_plus' ||
      normalized == 'atmos+' ||
      normalized == 'atmosplus';
  if (isAtmosPlus) {
    return (
      label: 'Atmos+',
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
    );
  }
  if (normalized.contains('atmos')) {
    return (
      label: 'Atmos',
      background: scheme.primaryContainer,
      foreground: scheme.onPrimaryContainer,
    );
  }
  if (normalized.contains('hi') ||
      normalized.contains('hr') ||
      normalized.contains('master') ||
      normalized.contains('24bit')) {
    return (
      label: 'Hi-Res',
      background: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
    );
  }
  if (normalized == 'alac') {
    return (
      label: 'ALAC',
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
    );
  }
  if (normalized.contains('flac') ||
      normalized.contains('lossless') ||
      normalized.contains('sq')) {
    return (
      label: '无损',
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
    );
  }
  if (normalized == 'wav' ||
      normalized == 'ape' ||
      normalized == 'aiff' ||
      normalized == 'aif' ||
      normalized == 'wv' ||
      normalized == 'dsf') {
    return (
      label: raw.toUpperCase(),
      background: scheme.secondaryContainer,
      foreground: scheme.onSecondaryContainer,
    );
  }
  return (
    label: raw.toUpperCase(),
    background: scheme.surfaceContainerHighest,
    foreground: scheme.onSurfaceVariant,
  );
}
