import 'dart:async';
import 'dart:math';

import 'package:apple_music_stream/apple_music_stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/apple_music_service.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import '../sdk/catalog/ceru_apple_music_client.dart';
import '../services/app_logger.dart';
import '../storage/apple_music_card_store.dart';
import 'music_source_models.dart';
import 'music_url_resolver.dart';

final _ikunSource = _sourceRecord(AppleMusicService.ikun);
final _ceruSource = _sourceRecord(AppleMusicService.ceru);
const _logScope = 'music-source-apple';
const _ceruRetryTimeout = Duration(seconds: 10);

MusicSourceRecord _sourceRecord(AppleMusicService service) => MusicSourceRecord(
  id: 'builtin-${service.name}-apple-music',
  name: '${service.label} · Apple Music',
  description: 'Apple Music',
  author: service == AppleMusicService.ikun ? 'ikunshare' : service.label,
  homepage: '',
  version: '1',
  origin: 'builtin',
  importedAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  capabilities: const {MusicSource.am: kAppleMusicQualities},
);

Future<({AppleMusicService service, String card})> _playbackAccess(
  Ref ref,
  Future<AppleMusicService>? selection,
) async {
  final service =
      await (selection ?? ref.read(appleMusicServiceProvider.future));
  if (service == AppleMusicService.directory) {
    throw AppleMusicException(appleMusicCardRequiredMessage(service));
  }
  final card = await ref.read(appleMusicCardFor(service).future);
  if (card == null || card.isEmpty) {
    throw AppleMusicException(appleMusicCardRequiredMessage(service));
  }
  return (service: service, card: card);
}

Future<Quality> highestAppleMusicQuality(
  Ref ref,
  MusicInfo music, {
  Future<AppleMusicService>? selection,
}) async {
  await _playbackAccess(ref, selection);
  return music.sortedQualities
          .map((q) => q.type)
          .where(kAppleMusicQualities.contains)
          .firstOrNull ??
      Quality.flac;
}

Future<MusicSourceFallbackResult<T>> useAppleMusic<T>(
  Ref ref, {
  required MusicInfo music,
  required Quality quality,
  required MusicSourceUrlConsumer<T> use,
  Set<String> excludedSourceIds = const {},
  bool Function()? isCancelled,
  bool Function(Object)? shouldFallbackOnConsumerError,
  Future<AppleMusicService>? selection,
}) async {
  final (:service, :card) = await _playbackAccess(ref, selection);
  final source = service == AppleMusicService.ikun ? _ikunSource : _ceruSource;
  final ikun = service == AppleMusicService.ikun
      ? ref.read(ikunAppleMusicClientProvider)
      : null;
  final ceru = service == AppleMusicService.ceru
      ? ref.read(ceruAppleMusicClientProvider)
      : null;
  final normalized = switch (quality) {
    Quality.master || Quality.hires || Quality.flac24bit => Quality.hires,
    Quality.flac || Quality.ape || Quality.wav => Quality.flac,
    _ => Quality.k320,
  };
  final failures = <MusicSourceAttemptFailure>[];
  final songId = int.tryParse(music.meta.songId.toString()) ?? 'invalid';
  var retryingAfterTimeout = false;
  for (final candidate in kAppleMusicQualities.skip(
    kAppleMusicQualities.indexOf(normalized),
  )) {
    if (isCancelled?.call() ?? false) {
      throw const MusicSourceFallbackCancelledException();
    }
    if (candidate == normalized && excludedSourceIds.contains(source.id)) {
      continue;
    }
    Future<void> Function()? release;
    Timer? cancellation;
    final attempt =
        'service=${service.name} songId=$songId quality=${candidate.code}';
    final timeout = retryingAfterTimeout ? _ceruRetryTimeout : null;
    final elapsed = Stopwatch()..start();
    var stage = 'resolve_url';
    Map<Object?, Object?>? preparationTimings;
    unawaited(
      AppLogger.write(
        _logScope,
        '${stage}_start $attempt'
        '${timeout == null ? '' : ' timeoutMs=${timeout.inMilliseconds}'}',
      ),
    );
    try {
      final media = ikun != null
          ? await ikun.getMedia(card, music, candidate)
          : await ceru!.getMedia(card, music, candidate, timeout: timeout);
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      unawaited(
        AppLogger.write(
          _logScope,
          '${stage}_ok $attempt elapsedMs=${elapsed.elapsedMilliseconds}',
        ),
      );
      stage = 'prepare';
      elapsed.reset();
      unawaited(AppLogger.write(_logScope, '${stage}_start $attempt'));
      final random = Random.secure();
      final id = List.generate(
        24,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      var closed = false;
      release = () async {
        if (closed) return;
        closed = true;
        try {
          await AppleMusicStream.release(id);
        } catch (_) {
          // Best effort when the native engine is already shutting down.
        }
      };
      final cancelled = Completer<String>();
      cancellation = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if ((isCancelled?.call() ?? false) && !cancelled.isCompleted) {
          cancelled.completeError(
            const MusicSourceFallbackCancelledException(),
          );
          unawaited(release!());
        }
      });
      final url = await Future.any([
        AppleMusicStream.prepare(
          id: id,
          url: media.url,
          adamId: media.adamId,
          keyEndpoint: media.keyEndpoint,
          card: card,
          service: service.name,
          codec: media.codec,
          onTimings: (timings) => preparationTimings = timings,
        ),
        cancelled.future,
      ]).timeout(const Duration(seconds: 95));
      cancellation.cancel();
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      unawaited(
        AppLogger.write(
          _logScope,
          '${stage}_ok $attempt elapsedMs=${elapsed.elapsedMilliseconds}'
          '${_timingFields(preparationTimings)}',
        ),
      );
      final resolved = MusicUrl(url: url, type: candidate, release: release);
      stage = 'consumer';
      elapsed.reset();
      final value = await use(source, resolved);
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      return MusicSourceFallbackResult(
        source: source,
        value: value,
        attemptedSourceIds: [source.id],
      );
    } catch (error) {
      final elapsedMs = elapsed.elapsedMilliseconds;
      await release?.call();
      if (error is MusicSourceFallbackCancelledException ||
          (isCancelled?.call() ?? false)) {
        throw const MusicSourceFallbackCancelledException();
      }
      final reason = switch (error) {
        CeruRequestException(:final type, :final status) =>
          'type=${type?.name ?? 'response'}'
              '${status == null ? '' : ' status=$status'}',
        PlatformException(:final code) => 'code=$code',
        _ => 'type=${error.runtimeType}',
      };
      unawaited(
        AppLogger.write(
          _logScope,
          '${stage}_failed $attempt elapsedMs=$elapsedMs $reason'
          '${stage == 'prepare' ? _timingFields(preparationTimings) : ''}',
        ),
      );
      if (stage == 'consumer' &&
          shouldFallbackOnConsumerError != null &&
          !shouldFallbackOnConsumerError(error)) {
        rethrow;
      }
      final safeError = error is PlatformException
          ? AppleMusicException(error.message ?? 'Apple Music 音频准备失败')
          : error;
      failures.add(
        MusicSourceAttemptFailure(
          source: source,
          quality: candidate,
          error: safeError,
        ),
      );
      if (stage == 'resolve_url' && error is CeruRequestException) {
        if (error.stopsQualityFallback ||
            (retryingAfterTimeout && error.isReceiveTimeout)) {
          break;
        }
        if (error.isReceiveTimeout) retryingAfterTimeout = true;
      }
    } finally {
      cancellation?.cancel();
    }
  }
  throw MusicSourceFallbackException(failures);
}

String _timingFields(Map<Object?, Object?>? timings) => [
  for (final stage in ['playlist', 'init', 'template', 'index'])
    for (final suffix in ['Ms', 'Error', 'Status'])
      if (timings?['$stage$suffix'] case final Object value)
        ' $stage$suffix=$value',
].join();
