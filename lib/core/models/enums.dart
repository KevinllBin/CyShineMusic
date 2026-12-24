enum MusicSource {
  all('all', '全部'),
  kw('kw', '酷我'),
  kg('kg', '酷狗'),
  tx('tx', 'QQ'),
  wy('wy', '网易云'),
  mg('mg', '咪咕'),
  qs('qs', '汽水'),
  am('am', 'Apple Music');

  const MusicSource(this.code, this.label);
  final String code;
  final String label;

  static MusicSource fromCode(String code) =>
      MusicSource.values.firstWhere((s) => s.code == code, orElse: () => all);

  static MusicSource? tryFromCode(String code) {
    for (final source in MusicSource.values) {
      if (source.code == code) return source;
    }
    return null;
  }
}

const List<MusicSource> kSearchSources = [
  MusicSource.all,
  ...kManageableSearchSources,
];
const List<MusicSource> kManageableSearchSources = [
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.tx,
  MusicSource.wy,
  MusicSource.mg,
  MusicSource.qs,
  MusicSource.am,
];
const Set<MusicSource> kDefaultEnabledSearchSources = {
  MusicSource.kw,
  MusicSource.kg,
  MusicSource.tx,
  MusicSource.wy,
  MusicSource.qs,
  MusicSource.am,
};

enum DownloadFileNameFormat {
  artistTitle('artist_title', '歌手 - 歌名'),
  titleArtist('title_artist', '歌名 - 歌手');

  const DownloadFileNameFormat(this.code, this.label);

  final String code;
  final String label;

  static DownloadFileNameFormat fromCode(String? code) {
    for (final format in values) {
      if (format.code == code) return format;
    }
    return artistTitle;
  }
}

enum Quality {
  master('master'),
  atmosPlus('atmos_plus'),
  atmos('atmos'),
  hires('hires'),
  flac24bit('flac24bit'),
  flac('flac'),
  wav('wav'),
  ape('ape'),
  k320('320k'),
  k192('192k'),
  k128('128k');

  const Quality(this.code);
  final String code;

  static Quality fromCode(String code) =>
      Quality.values.firstWhere((q) => q.code == code, orElse: () => k128);

  // Like fromCode but returns null for unrecognized codes instead of defaulting
  // to 128k. Used when parsing server-provided quality lists, where an unknown
  // code must be dropped rather than silently turned into 128k.
  static Quality? tryFromCode(String code) {
    for (final q in Quality.values) {
      if (q.code == code) return q;
    }
    return null;
  }

  String get extension {
    switch (this) {
      case flac:
      case flac24bit:
      case hires:
      case master:
      case atmos:
      case atmosPlus:
        return 'flac';
      case wav:
        return 'wav';
      case ape:
        return 'ape';
      case k320:
      case k192:
      case k128:
        return 'mp3';
    }
  }

  bool get isLossless {
    switch (this) {
      case flac:
      case flac24bit:
      case hires:
      case master:
      case atmos:
      case atmosPlus:
      case wav:
      case ape:
        return true;
      case k320:
      case k192:
      case k128:
        return false;
    }
  }
}

/// Compact labels used by song-list, history, queue, and desktop badges.
///
/// The quality picker deliberately keeps its more descriptive Chinese labels
/// in `qualityName`. These labels are short enough for dense list rows and
/// keep the same spelling across platforms.
String qualityBadgeLabel(String raw, {MusicSource? source}) {
  final value = raw.trim();
  final normalized = value.toLowerCase();
  if (normalized.isEmpty) return '标准';
  if (normalized == 'atmos_plus' ||
      normalized == 'atmos+' ||
      normalized == 'atmosplus') {
    return 'Atmos+';
  }
  if (normalized.contains('atmos')) return 'Atmos';
  if (normalized == 'master') return 'Master';
  if (normalized == 'alac' ||
      (source == MusicSource.am && normalized == 'flac')) {
    return 'ALAC';
  }
  if (normalized.contains('hi') ||
      normalized.contains('hr') ||
      normalized.contains('24bit')) {
    return 'Hi-Res';
  }
  if (normalized == 'flac' || normalized == 'sq') {
    return source == MusicSource.am ? 'ALAC' : '无损';
  }
  if (normalized.contains('lossless')) {
    return '无损';
  }
  if (normalized == '320k' || normalized == 'k320') {
    return source == MusicSource.am ? 'AAC' : '320K';
  }
  return value.toUpperCase();
}

// Server sort order (best first): master > atmos_plus > atmos > hires
//   > flac24bit > flac > 320k > 192k > 128k.
const List<Quality> kQualityRank = [
  Quality.master,
  Quality.atmosPlus,
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.wav,
  Quality.ape,
  Quality.k320,
  Quality.k192,
  Quality.k128,
];

const kAppleMusicQualities = [Quality.hires, Quality.flac, Quality.k320];

enum OnlinePlaybackQuality {
  highest('highest', '最高可用', '自动选择歌曲提供的最高音质', null),
  hires('hires', 'Hi-Res', '优先 Hi-Res，不可用时向下兼容', Quality.hires),
  lossless('flac', '无损 FLAC', '优先无损，不可用时向下兼容', Quality.flac),
  high('320k', '高品质 320K', '优先 320K，不可用时向下兼容', Quality.k320),
  standard('128k', '标准 128K', '节省流量，优先使用 128K', Quality.k128);

  const OnlinePlaybackQuality(
    this.code,
    this.label,
    this.description,
    this.preferredQuality,
  );

  final String code;
  final String label;
  final String description;
  final Quality? preferredQuality;

  static OnlinePlaybackQuality fromCode(String? code) {
    for (final preference in values) {
      if (preference.code == code) return preference;
    }
    return highest;
  }
}
