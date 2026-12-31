import 'enums.dart';

class MusicUrl {
  const MusicUrl({
    required this.url,
    this.type,
    this.fileName,
    this.release,
    this.playbackFailure,
    this.warmUp,
    this.invalidate,
  });

  final String url;
  final Quality? type;
  final String? fileName;

  /// Ephemeral stream resources; credentials and callbacks are never serialized.
  final Future<void> Function()? release;

  /// Optional, playback-only hooks. Neither one owns the current track.
  final Future<void> Function()? warmUp;
  final Future<void> Function()? invalidate;

  /// The local producer can reject later audio after the player has opened it.
  /// Completes with a value, never a thrown error, and is scoped to this URL.
  final Future<Exception>? playbackFailure;

  factory MusicUrl.fromJson(Map<String, dynamic> json) => MusicUrl(
    url: (json['url'] as String?) ?? '',
    type: json['type'] is String
        ? Quality.fromCode(json['type'] as String)
        : null,
    fileName: normalizeResolvedFileName(json['fileName']),
  );
}

String? normalizeResolvedFileName(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (lower == 'null' || lower == 'undefined') return null;
  return trimmed;
}
