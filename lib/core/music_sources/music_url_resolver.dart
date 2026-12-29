import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import '../services/app_logger.dart';
import '../storage/ikun_card_store.dart';
import '../storage/settings_store.dart';
import 'apple_music_resolver.dart';
import 'ikun_direct_source.dart';
import 'media_url_cache.dart';
import 'music_source_controller.dart';
import 'music_source_models.dart';
import 'music_source_runtime.dart';
import 'music_source_store.dart';
import 'playback_cache.dart';

typedef MusicSourceUrlConsumer<T> =
    Future<T> Function(MusicSourceRecord source, MusicUrl url);

abstract interface class MusicUrlResolver {
  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
  });

  Future<Quality> highestQualityFor(MusicInfo music);

  Future<MusicSourceFallbackResult<T>> useFirstAvailable<T>({
    required MusicInfo music,
    required Quality quality,
    required MusicSourceUrlConsumer<T> use,
    Set<String> excludedSourceIds = const <String>{},
    bool Function()? isCancelled,
    bool Function(Object error)? shouldFallbackOnConsumerError,
  });
}

class LocalMusicUrlResolver implements MusicUrlResolver {
  const LocalMusicUrlResolver(this._ref, {this.playback});
  final PlaybackCache? playback;

  final Ref _ref;

  @override
  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
  }) async {
    final result = await useFirstAvailable<MusicUrl>(
      music: music,
      quality: quality,
      use: (_, url) async => url,
    );
    return result.value;
  }

  @override
  Future<Quality> highestQualityFor(MusicInfo music) async {
    if (music.source == MusicSource.am) {
      final amService = _ref.read(settingsProvider).appleMusicService;
      if (amService == AppleMusicService.ceru) {
        return highestAppleMusicQuality(_ref, music);
      }
      final ikunCard = await _readIkunCard();
      if (ikunCard == null) {
        throw const AppleMusicException(ikunCardRequiredMessage);
      }
      return music.sortedQualities
              .map((q) => q.type)
              .where(kAppleMusicQualities.contains)
              .firstOrNull ??
          Quality.flac;
    }
    final sourceState = await _ref.read(musicSourceControllerProvider.future);
    final enabled = [
      if (await _hasIkunCard()) ikunDirectSource,
      ...sourceState.enabledRecords,
    ];
    if (enabled.isEmpty) {
      throw const MusicSourceRuntimeException('请先在设置中导入并启用音源');
    }
    final candidates = [
      for (final source in enabled)
        if (source.supports(music.source)) source,
    ];
    if (candidates.isEmpty) {
      throw MusicSourceRuntimeException('已启用的音源均不支持${music.source.label}');
    }
    return highestMusicSourceQuality(
      sourceQualities: candidates.expand(
        (source) => source.qualitiesFor(music.source),
      ),
      trackQualities: music.sortedQualities.map((item) => item.type),
    );
  }

  @override
  Future<MusicSourceFallbackResult<T>> useFirstAvailable<T>({
    required MusicInfo music,
    required Quality quality,
    required MusicSourceUrlConsumer<T> use,
    Set<String> excludedSourceIds = const <String>{},
    bool Function()? isCancelled,
    bool Function(Object error)? shouldFallbackOnConsumerError,
  }) async {
    final apple = music.source == MusicSource.am;
    if (apple &&
        _ref.read(settingsProvider).appleMusicService ==
            AppleMusicService.ceru) {
      return useAppleMusic(
        _ref,
        music: music,
        quality: quality,
        use: use,
        playback: playback,
        excludedSourceIds: excludedSourceIds,
        isCancelled: isCancelled,
        shouldFallbackOnConsumerError: shouldFallbackOnConsumerError,
      );
    }
    final card = await _readIkunCard();
    if (apple && card == null) {
      throw const AppleMusicException(ikunCardRequiredMessage);
    }
    final enabled = [
      if (card != null) ikunDirectSource,
      if (!apple)
        ...(await _ref.read(
          musicSourceControllerProvider.future,
        )).enabledRecords,
    ];
    if (enabled.isEmpty) {
      throw const MusicSourceRuntimeException('请先在设置中导入并启用音源');
    }
    final sources = enabled.where((s) => s.supports(music.source)).toList();
    if (sources.isEmpty) {
      throw MusicSourceRuntimeException('已启用的音源均不支持${music.source.label}');
    }
    final candidates = apple
        ? appleMusicQualityFallbacks(quality)
        : musicSourceQualityFallbacks(
            requested: quality,
            sourceQualities: sources.expand(
              (s) => s.qualitiesFor(music.source),
            ),
          );
    final failures = <MusicSourceAttemptFailure>[];
    final scripts = <String, String>{};
    for (final candidate in candidates) {
      final attempted = <String>[];
      for (final source in sources) {
        // Excluding the last failed source applies only to that quality.
        if (candidate == candidates.first &&
            excludedSourceIds.contains(source.id)) {
          continue;
        }
        final offered = source.qualitiesFor(music.source);
        if (offered.isEmpty
            ? candidate != quality
            : !offered.contains(candidate)) {
          continue;
        }
        if (isCancelled?.call() ?? false) {
          throw const MusicSourceFallbackCancelledException();
        }
        attempted.add(source.id);
        MusicUrl? resolved;
        final direct = source.id == kIkunDirectSourceId;
        String keyFor(Quality tier) =>
            playbackKey(source, music, tier, card: direct ? card : null);
        void forget() {
          if (direct) {
            _ref
                .read(ikunDirectClientProvider)
                .invalidate(music, candidate, card!);
          }
        }

        Future<MusicUrl> load() async {
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          if (direct) {
            return resolveIkunPlayback(
              ref: _ref,
              music: music,
              quality: candidate,
              card: card!,
              isCancelled: isCancelled,
            );
          }
          final script = scripts[source.id] ??= await _ref
              .read(musicSourceStoreProvider)
              .readScript(source.id);
          return _ref
              .read(musicSourceRuntimeProvider)
              .resolveWithSource(
                record: source,
                script: script,
                music: music,
                quality: candidate,
              );
        }

        try {
          final cached = playback?.open(
            keyFor(candidate),
            candidate,
            load,
            cacheLink: !direct,
            firstSegmentReady: apple,
            forgetLink: forget,
            keyForQuality: keyFor,
          );
          resolved = await (cached ?? load());
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          final value = await use(source, resolved);
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          return MusicSourceFallbackResult(
            source: source,
            value: value,
            attemptedSourceIds: List.unmodifiable(attempted),
          );
        } on MusicSourceFallbackCancelledException {
          await resolved?.release?.call();
          rethrow;
        } catch (error, stackTrace) {
          await resolved?.release?.call();
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          if (resolved != null &&
              shouldFallbackOnConsumerError != null &&
              !shouldFallbackOnConsumerError(error)) {
            rethrow;
          }
          if (resolved?.invalidate != null) {
            await resolved!.invalidate!();
          } else {
            forget();
          }
          failures.add(
            MusicSourceAttemptFailure(
              source: source,
              quality: candidate,
              error: error,
            ),
          );
          await AppLogger.write(
            'music-source',
            'fallback failed source=${source.name} '
                'quality=${candidate.code} song=${music.name}: $error\n'
                '$stackTrace',
          );
        }
      }
    }
    throw MusicSourceFallbackException(failures);
  }

  Future<String?> _readIkunCard() async {
    final card = await _ref.read(ikunCardProvider.future);
    final value = card?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<bool> _hasIkunCard() async => (await _readIkunCard()) != null;
}

class MusicSourceFallbackResult<T> {
  const MusicSourceFallbackResult({
    required this.source,
    required this.value,
    this.attemptedSourceIds = const [],
  });

  final MusicSourceRecord source;
  final T value;
  final List<String> attemptedSourceIds;
}

class MusicSourceAttemptFailure {
  const MusicSourceAttemptFailure({
    required this.source,
    required this.error,
    this.quality,
  });

  final MusicSourceRecord source;
  final Object error;
  final Quality? quality;
}

class MusicSourceFallbackException implements Exception {
  const MusicSourceFallbackException(this.failures);

  final List<MusicSourceAttemptFailure> failures;

  @override
  String toString() {
    if (failures.isEmpty) return '所有已启用音源均无法播放这首歌';
    final last = failures.last;
    final quality = last.quality;
    final suffix = quality == null ? '' : ' ${quality.code}';
    return '所有已启用音源均无法播放这首歌（已尝试 ${failures.length} 次）：'
        '${last.source.name}$suffix：${last.error}';
  }
}

class MusicSourceFallbackCancelledException implements Exception {
  const MusicSourceFallbackCancelledException();
}

Quality chooseMusicSourceQuality({
  required Quality requested,
  required Iterable<Quality> sourceQualities,
  required Iterable<Quality> trackQualities,
}) {
  final rankedSupported = rankMusicSourceQualities(sourceQualities);
  if (rankedSupported.isEmpty) return requested;
  final supported = rankedSupported.toSet();

  // The active source is the authority for requests it explicitly supports.
  // Search metadata is often incomplete and must not silently downgrade one.
  if (supported.contains(requested)) return requested;

  final available = trackQualities.toSet();
  final candidates = [
    for (final quality in rankedSupported)
      if (available.isEmpty || available.contains(quality)) quality,
  ];
  if (candidates.isEmpty) {
    throw const MusicSourceRuntimeException('歌曲与音源没有可用的共同音质');
  }
  final requestedRank = kQualityRank.indexOf(requested);
  for (final quality in candidates) {
    if (kQualityRank.indexOf(quality) >= requestedRank) return quality;
  }
  return candidates.first;
}

List<Quality> musicSourceQualityFallbacks({
  required Quality requested,
  required Iterable<Quality> sourceQualities,
}) {
  final supported = sourceQualities.toSet();
  final requestedRank = kQualityRank.indexOf(requested);
  return List<Quality>.unmodifiable([
    requested,
    for (var index = requestedRank + 1; index < kQualityRank.length; index++)
      if (supported.contains(kQualityRank[index])) kQualityRank[index],
  ]);
}

Quality highestMusicSourceQuality({
  required Iterable<Quality> sourceQualities,
  required Iterable<Quality> trackQualities,
}) {
  final rankedSource = rankMusicSourceQualities(sourceQualities);
  if (rankedSource.isNotEmpty) return rankedSource.first;

  final rankedTrack = rankMusicSourceQualities(trackQualities);
  return rankedTrack.isEmpty ? Quality.k128 : rankedTrack.first;
}

List<Quality> rankMusicSourceQualities(Iterable<Quality> qualities) {
  final values = qualities.toSet();
  return [
    for (final quality in kQualityRank)
      if (values.contains(quality)) quality,
  ];
}

final musicUrlResolverProvider = Provider<MusicUrlResolver>(
  LocalMusicUrlResolver.new,
);

/// Keep download consumers on the original URL and cache only playback reads.
final playerUrlResolverProvider = Provider<MusicUrlResolver>((ref) {
  final resolver = ref.watch(musicUrlResolverProvider);
  return resolver is LocalMusicUrlResolver
      ? LocalMusicUrlResolver(ref, playback: ref.watch(playbackCacheProvider))
      : resolver;
});
