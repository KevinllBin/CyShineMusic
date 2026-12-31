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
import 'apple_cbcs_stream_server.dart';
import 'media_url_cache.dart';
import 'music_source_models.dart';
import 'music_url_resolver.dart';
import 'playback_cache.dart';
import 'temari_ffi_decryptor.dart';

const _logScope = 'music-source-apple';
const _ceruRetryTimeout = Duration(seconds: 10);

final ceruAppleCbcsServerProvider = Provider<AppleCbcsStreamServer>((ref) {
  final server = AppleCbcsStreamServer();
  ref.onDispose(() => unawaited(server.dispose()));
  return server;
});

final _ceruSource = MusicSourceRecord(
  id: 'builtin-ceru-apple-music',
  name: '聆澜 · Apple Music',
  description: 'Apple Music',
  author: '聆澜',
  homepage: '',
  version: '1',
  origin: 'builtin',
  importedAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  capabilities: const {MusicSource.am: kAppleMusicQualities},
);

Future<String> _playbackCard(Ref ref) async {
  final card = await ref.read(ceruAppleMusicCardProvider.future);
  if (card == null || card.isEmpty) {
    throw const AppleMusicException(appleMusicCardRequiredMessage);
  }
  return card;
}

Future<Quality> highestAppleMusicQuality(Ref ref, MusicInfo music) async {
  await _playbackCard(ref);
  return music.sortedQualities
          .map((q) => q.type)
          .where(kAppleMusicQualities.contains)
          .firstOrNull ??
      Quality.flac;
}

List<Quality> appleMusicQualityFallbacks(Quality quality) {
  final normalized = switch (quality) {
    Quality.master || Quality.hires || Quality.flac24bit => Quality.hires,
    Quality.flac || Quality.ape || Quality.wav => Quality.flac,
    _ => Quality.k320,
  };
  return kAppleMusicQualities.sublist(kAppleMusicQualities.indexOf(normalized));
}

Future<MusicSourceFallbackResult<T>> useAppleMusic<T>(
  Ref ref, {
  required MusicInfo music,
  required Quality quality,
  required MusicSourceUrlConsumer<T> use,
  PlaybackCache? playback,
  Set<String> excludedSourceIds = const {},
  bool Function()? isCancelled,
  bool Function(Object)? shouldFallbackOnConsumerError,
}) async {
  final card = await _playbackCard(ref);
  final ceru = ref.read(ceruAppleMusicClientProvider);
  final failures = <MusicSourceAttemptFailure>[];
  final songId = int.tryParse(music.meta.songId.toString()) ?? 'invalid';
  var retryingAfterTimeout = false;
  final candidates = appleMusicQualityFallbacks(quality);
  for (final candidate in candidates) {
    if (isCancelled?.call() ?? false) {
      throw const MusicSourceFallbackCancelledException();
    }
    if (candidate == candidates.first &&
        excludedSourceIds.contains(_ceruSource.id)) {
      continue;
    }
    final cacheKey = playbackKey(_ceruSource, music, candidate, card: card);
    MusicUrl? resolved;
    final attempt = 'service=ceru songId=$songId quality=${candidate.code}';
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
      Future<MusicUrl> load() async {
        final media =
            playback?.links.read<AppleMusicMedia>(cacheKey) ??
            await ceru.getMedia(card, music, candidate, timeout: timeout);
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
        final result = await _prepareCeruTrack(
          ref,
          media,
          candidate,
          card,
          isCancelled: isCancelled,
          onTimings: (timings) => preparationTimings = timings,
        );
        unawaited(
          AppLogger.write(
            _logScope,
            '${stage}_ok $attempt elapsedMs=${elapsed.elapsedMilliseconds}'
            '${_timingFields(preparationTimings)}',
          ),
        );
        playback?.links.put(cacheKey, media);
        return result;
      }

      resolved = await (playback?.open(cacheKey, candidate, load) ?? load());
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      stage = 'consumer';
      elapsed.reset();
      final value = await use(_ceruSource, resolved);
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      return MusicSourceFallbackResult(
        source: _ceruSource,
        value: value,
        attemptedSourceIds: [_ceruSource.id],
      );
    } catch (error) {
      final elapsedMs = elapsed.elapsedMilliseconds;
      await resolved?.release?.call();
      if (error is MusicSourceFallbackCancelledException ||
          (isCancelled?.call() ?? false)) {
        throw const MusicSourceFallbackCancelledException();
      }
      playback?.links.remove(cacheKey);
      await resolved?.invalidate?.call();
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
          source: _ceruSource,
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
    }
  }
  throw MusicSourceFallbackException(failures);
}

/// Each implementation owns the lifetime of its own server. The caller
/// receives a single releasable URL, including on the Dart fallback path.
Future<MusicUrl> _prepareCeruTrack(
  Ref ref,
  AppleMusicMedia media,
  Quality quality,
  String card, {
  required bool Function()? isCancelled,
  required void Function(Map<Object?, Object?>) onTimings,
}) async {
  final random = Random.secure();
  final id = List.generate(
    24,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  var closed = false;
  Future<void> release() async {
    if (closed) return;
    closed = true;
    try {
      await AppleMusicStream.release(id);
    } catch (_) {
      // The native engine may already have stopped.
    }
  }

  final cancelled = Completer<String>();
  final timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
    if ((isCancelled?.call() ?? false) && !cancelled.isCompleted) {
      cancelled.completeError(const MusicSourceFallbackCancelledException());
    }
  });
  try {
    final url = await Future.any([
      AppleMusicStream.prepare(
        id: id,
        url: media.url,
        adamId: media.adamId,
        keyEndpoint: media.keyEndpoint,
        card: card,
        codec: media.codec,
        onTimings: onTimings,
      ),
      cancelled.future,
    ]).timeout(const Duration(seconds: 95));
    return MusicUrl(
      url: url,
      type: quality,
      fileName: 'stream.m4a',
      release: release,
    );
  } on MissingPluginException {
    // The Dart implementation checks cancellation between network stages.
  } catch (_) {
    await release();
    rethrow;
  } finally {
    timer.cancel();
  }
  if (isCancelled?.call() ?? false) {
    throw const MusicSourceFallbackCancelledException();
  }
  final server = ref.read(ceruAppleCbcsServerProvider);
  final ceru = ref.read(ceruAppleMusicClientProvider);
  final url = await server.register(
    playlistUrl: media.url,
    codec: media.codec,
    isCancelled: isCancelled,
    fetchTemplate: (uri) async {
      final data = await ceru.getKeyTemplate(
        card,
        keyEndpoint: media.keyEndpoint,
        adamId: media.adamId,
        uri: uri,
      );
      return parseAppleTemplateDecryptor(data);
    },
  );
  final token = Uri.parse(url).pathSegments.first.split('.').first;
  return MusicUrl(
    url: url,
    type: quality,
    fileName: 'stream.m4a',
    release: () async {
      if (closed) return;
      closed = true;
      await server.release(token);
    },
  );
}

String _timingFields(Map<Object?, Object?>? timings) => [
  for (final stage in ['playlist', 'init', 'template', 'index'])
    for (final suffix in ['Ms', 'Error', 'Status'])
      if (timings?['$stage$suffix'] case final Object value)
        ' $stage$suffix=$value',
].join();
