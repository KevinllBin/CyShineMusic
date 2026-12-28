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
import 'music_source_controller.dart';
import 'music_source_models.dart';
import 'music_source_runtime.dart';
import 'music_source_store.dart';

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
  const LocalMusicUrlResolver(this._ref);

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
    if (music.source == MusicSource.am) {
      final amService = _ref.read(settingsProvider).appleMusicService;
      if (amService == AppleMusicService.ceru) {
        return useAppleMusic(
          _ref,
          music: music,
          quality: quality,
          use: use,
          excludedSourceIds: excludedSourceIds,
          isCancelled: isCancelled,
          shouldFallbackOnConsumerError: shouldFallbackOnConsumerError,
        );
      }
      final ikunCard = await _readIkunCard();
      if (ikunCard == null) {
        throw const AppleMusicException(ikunCardRequiredMessage);
      }
      final normalized = switch (quality) {
        Quality.master || Quality.hires || Quality.flac24bit => Quality.hires,
        Quality.flac || Quality.ape || Quality.wav => Quality.flac,
        _ => Quality.k320,
      };
      final failures = <MusicSourceAttemptFailure>[];
      final attemptedSourceIds = <String>[];
      for (final candidate in kAppleMusicQualities.skip(
        kAppleMusicQualities.indexOf(normalized),
      )) {
        if (isCancelled?.call() ?? false) {
          throw const MusicSourceFallbackCancelledException();
        }
        if (candidate == normalized &&
            excludedSourceIds.contains(kIkunDirectSourceId)) {
          continue;
        }
        attemptedSourceIds.add(kIkunDirectSourceId);
        MusicUrl? resolved;
        var consumerStarted = false;
        try {
          resolved = await resolveIkunPlayback(
            ref: _ref,
            music: music,
            quality: candidate,
            card: ikunCard,
          );
          if (isCancelled?.call() ?? false) {
            await resolved.release?.call();
            throw const MusicSourceFallbackCancelledException();
          }
          consumerStarted = true;
          final value = await use(ikunDirectSource, resolved);
          if (isCancelled?.call() ?? false) {
            await resolved.release?.call();
            throw const MusicSourceFallbackCancelledException();
          }
          return MusicSourceFallbackResult(
            source: ikunDirectSource,
            value: value,
            attemptedSourceIds: List.unmodifiable(attemptedSourceIds),
          );
        } on MusicSourceFallbackCancelledException {
          rethrow;
        } catch (error, stackTrace) {
          if (!consumerStarted) {
            await resolved?.release?.call();
          } else {
            await resolved?.release?.call();
            if (shouldFallbackOnConsumerError != null &&
                !shouldFallbackOnConsumerError(error)) {
              rethrow;
            }
          }
          failures.add(
            MusicSourceAttemptFailure(
              source: ikunDirectSource,
              quality: candidate,
              error: error,
            ),
          );
          await AppLogger.write(
            'music-source',
            'fallback failed source=${ikunDirectSource.name} '
                'quality=${candidate.code} song=${music.name}: $error\n'
                '$stackTrace',
          );
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
        }
      }
      throw MusicSourceFallbackException(failures);
    }
    final sourceState = await _ref.read(musicSourceControllerProvider.future);
    final ikunCard = await _readIkunCard();
    final enabledRecords = [
      if (ikunCard != null) ikunDirectSource,
      ...sourceState.enabledRecords,
    ];
    if (enabledRecords.isEmpty) {
      throw const MusicSourceRuntimeException('请先在设置中导入并启用音源');
    }
    final supported = [
      for (final source in enabledRecords)
        if (source.supports(music.source)) source,
    ];
    if (supported.isEmpty) {
      throw MusicSourceRuntimeException('已启用的音源均不支持${music.source.label}');
    }
    final sources = supported;

    final failures = <MusicSourceAttemptFailure>[];
    final qualityCandidates = musicSourceQualityFallbacks(
      requested: quality,
      sourceQualities: sources.expand(
        (source) => source.qualitiesFor(music.source),
      ),
    );
    final scripts = <String, String>{};
    for (final resolvedQuality in qualityCandidates) {
      final attemptedSourceIds = <String>[];
      for (final source in sources) {
        // A late playback failure excludes this source only at the quality
        // that just failed. The same source must remain eligible after the
        // resolver downgrades to the next quality.
        if (resolvedQuality == quality &&
            excludedSourceIds.contains(source.id)) {
          continue;
        }
        final sourceQualities = source.qualitiesFor(music.source);
        final supportsQuality = sourceQualities.isEmpty
            ? resolvedQuality == quality
            : sourceQualities.contains(resolvedQuality);
        if (!supportsQuality) continue;
        if (isCancelled?.call() ?? false) {
          throw const MusicSourceFallbackCancelledException();
        }
        attemptedSourceIds.add(source.id);
        var consumerStarted = false;
        try {
          final MusicUrl url;
          if (source.id == kIkunDirectSourceId) {
            url = await _ref
                .read(ikunDirectClientProvider)
                .resolve(
                  music: music,
                  quality: resolvedQuality,
                  card: ikunCard!,
                );
          } else {
            var script = scripts[source.id];
            if (script == null) {
              script = await _ref
                  .read(musicSourceStoreProvider)
                  .readScript(source.id);
              scripts[source.id] = script;
            }
            url = await _ref
                .read(musicSourceRuntimeProvider)
                .resolveWithSource(
                  record: source,
                  script: script,
                  music: music,
                  quality: resolvedQuality,
                );
          }
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          consumerStarted = true;
          final value = await use(source, url);
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
          return MusicSourceFallbackResult(
            source: source,
            value: value,
            attemptedSourceIds: List.unmodifiable(attemptedSourceIds),
          );
        } on MusicSourceFallbackCancelledException {
          rethrow;
        } catch (error, stackTrace) {
          if (consumerStarted &&
              shouldFallbackOnConsumerError != null &&
              !shouldFallbackOnConsumerError(error)) {
            rethrow;
          }
          failures.add(
            MusicSourceAttemptFailure(
              source: source,
              quality: resolvedQuality,
              error: error,
            ),
          );
          await AppLogger.write(
            'music-source',
            'fallback failed source=${source.name} '
                'quality=${resolvedQuality.code} song=${music.name}: $error\n'
                '$stackTrace',
          );
          if (isCancelled?.call() ?? false) {
            throw const MusicSourceFallbackCancelledException();
          }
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
