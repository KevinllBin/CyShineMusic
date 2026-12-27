import '../../core/models/enums.dart';
import '../../core/services/ios_paths.dart';

enum PlaybackHistoryType {
  song('song', '歌曲'),
  album('album', '专辑'),
  playlist('playlist', '歌单'),
  leaderboard('leaderboard', '榜单'),
  artist('artist', '歌手');

  const PlaybackHistoryType(this.code, this.label);

  final String code;
  final String label;

  static PlaybackHistoryType fromCode(String? code) =>
      PlaybackHistoryType.values.firstWhere(
        (type) => type.code == code,
        orElse: () => PlaybackHistoryType.song,
      );
}

class PlaybackHistoryEntry {
  const PlaybackHistoryEntry({
    required this.id,
    required this.type,
    required this.itemId,
    required this.name,
    required this.sourceCode,
    required this.playedAt,
    this.artist = '',
    this.albumName = '',
    this.qualityCode,
    this.coverUrl,
    this.localPath,
    this.route,
    this.musicJson,
  });

  final String id;
  final PlaybackHistoryType type;
  final String itemId;
  final String name;
  final String artist;
  final String albumName;
  final String sourceCode;
  final DateTime playedAt;
  final String? qualityCode;
  final String? coverUrl;
  final String? localPath;
  final String? route;
  final Map<String, dynamic>? musicJson;

  MusicSource get source => MusicSource.fromCode(sourceCode);

  factory PlaybackHistoryEntry.fromJson(Map<String, dynamic> json) {
    return PlaybackHistoryEntry(
      id: json['id'] as String? ?? '',
      type: PlaybackHistoryType.fromCode(json['type'] as String?),
      itemId: json['itemId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      albumName: json['albumName'] as String? ?? '',
      sourceCode: json['source'] as String? ?? MusicSource.all.code,
      playedAt:
          DateTime.tryParse(json['playedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      qualityCode: json['quality'] as String?,
      coverUrl: json['coverUrl'] as String?,
      localPath: IosPaths.restore(json['localPath'] as String?),
      route: json['route'] as String?,
      musicJson: _mapOrNull(json['musicInfo']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.code,
    'itemId': itemId,
    'name': name,
    'artist': artist,
    'albumName': albumName,
    'source': sourceCode,
    'playedAt': playedAt.toIso8601String(),
    if (qualityCode != null) 'quality': qualityCode,
    if (coverUrl != null) 'coverUrl': coverUrl,
    if (localPath != null) 'localPath': localPath,
    if (route != null) 'route': route,
    if (musicJson != null) 'musicInfo': musicJson,
  };
}

Map<String, dynamic>? _mapOrNull(Object? value) {
  if (value is Map<String, dynamic>) return Map<String, dynamic>.from(value);
  if (value is Map) {
    try {
      return Map<String, dynamic>.from(value);
    } catch (_) {
      return null;
    }
  }
  return null;
}
