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

enum AppleMusicStorefront {
  hk('hk', '中国香港'),
  cn('cn', '中国大陆'),
  tw('tw', '中国台湾'),
  us('us', '美国'),
  jp('jp', '日本');

  const AppleMusicStorefront(this.code, this.label);
  final String code;
  final String label;

  static AppleMusicStorefront fromCode(String? code) {
    final normalized = code?.trim().toLowerCase();
    for (final value in values) {
      if (value.code == normalized) return value;
    }
    return hk;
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

/// Cross-platform playback preference.
///
/// The first option keeps source and song capability negotiation automatic.
/// The remaining options are common quality tiers shared by the built-in
/// platforms and custom sources. Format-specific lossless variants such as
/// WAV and APE remain represented by [Quality], but are intentionally not
/// global preferences because they are not consistently available everywhere.
enum OnlinePlaybackQuality {
  highest('highest', '最高可用', '自动选择音源和歌曲提供的最高档位', null),
  master('master', '母带', '优先母带，不可用时向下兼容', Quality.master),
  atmosPlus('atmos_plus', 'Atmos+', '优先 Atmos+，不可用时向下兼容', Quality.atmosPlus),
  atmos('atmos', 'Atmos', '优先 Atmos，不可用时向下兼容', Quality.atmos),
  hires('hires', 'Hi-Res', '优先 Hi-Res，不可用时向下兼容', Quality.hires),
  lossless('flac', '无损', '优先无损音质，不可用时向下兼容', Quality.flac),
  high('320k', '高品质 320K', '优先 320K，不可用时向下兼容', Quality.k320),
  medium('192k', '较高品质 192K', '优先 192K，不可用时向下兼容', Quality.k192),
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

/// Global preferences shown in Playback and Downloads settings.
///
/// Hi-Res remains a supported per-song quality when a platform advertises it,
/// but it is excluded from the cross-platform default menu because QQ often
/// omits a usable Hi-Res size and then falls back to lossless FLAC.
const List<OnlinePlaybackQuality> kOnlinePlaybackQualityOptions = [
  OnlinePlaybackQuality.highest,
  OnlinePlaybackQuality.master,
  OnlinePlaybackQuality.atmosPlus,
  OnlinePlaybackQuality.atmos,
  OnlinePlaybackQuality.lossless,
  OnlinePlaybackQuality.high,
  OnlinePlaybackQuality.medium,
  OnlinePlaybackQuality.standard,
];

OnlinePlaybackQuality normalizeOnlinePlaybackQuality(
  OnlinePlaybackQuality quality,
) => quality == OnlinePlaybackQuality.hires
    ? OnlinePlaybackQuality.lossless
    : quality;
