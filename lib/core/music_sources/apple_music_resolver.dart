import 'dart:async';
import 'dart:math';

import 'package:apple_music_stream/apple_music_stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import '../sdk/catalog/apple_music_catalog.dart';
import '../storage/apple_music_card_store.dart';
import 'music_source_models.dart';
import 'music_url_resolver.dart';

final _ikunSource = MusicSourceRecord(
  id: 'builtin-ikun-apple-music',
  name: 'ikun · Apple Music',
  description: 'Apple Music',
  author: 'ikunshare',
  homepage: '',
  version: '1',
  origin: 'builtin',
  importedAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  capabilities: const {MusicSource.am: kAppleMusicQualities},
);

Future<String> _card(Ref ref) async {
  final card = await ref.read(appleMusicCardProvider.future);
  if (card == null || card.isEmpty) {
    throw const AppleMusicException('请先在设置 → 音源与网络中导入 ikun 卡密');
  }
  return card;
}

Future<Quality> highestAppleMusicQuality(Ref ref, MusicInfo music) async {
  await _card(ref);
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
}) async {
  final card = await _card(ref);
  final normalized = switch (quality) {
    Quality.master || Quality.hires || Quality.flac24bit => Quality.hires,
    Quality.flac || Quality.ape || Quality.wav => Quality.flac,
    _ => Quality.k320,
  };
  final failures = <MusicSourceAttemptFailure>[];
  for (final candidate in kAppleMusicQualities.skip(
    kAppleMusicQualities.indexOf(normalized),
  )) {
    if (isCancelled?.call() ?? false) {
      throw const MusicSourceFallbackCancelledException();
    }
    if (candidate == normalized && excludedSourceIds.contains(_ikunSource.id)) {
      continue;
    }
    Future<void> Function()? release;
    Timer? cancellation;
    var consumerStarted = false;
    try {
      final media = await ref
          .read(appleMusicCatalogProvider)
          .getMedia(card, music, candidate);
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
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
        ),
        cancelled.future,
      ]).timeout(const Duration(seconds: 95));
      cancellation.cancel();
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      final resolved = MusicUrl(url: url, type: candidate, release: release);
      consumerStarted = true;
      final value = await use(_ikunSource, resolved);
      if (isCancelled?.call() ?? false) {
        throw const MusicSourceFallbackCancelledException();
      }
      return MusicSourceFallbackResult(
        source: _ikunSource,
        value: value,
        attemptedSourceIds: [_ikunSource.id],
      );
    } catch (error) {
      await release?.call();
      if (error is MusicSourceFallbackCancelledException) rethrow;
      if (consumerStarted &&
          shouldFallbackOnConsumerError != null &&
          !shouldFallbackOnConsumerError(error)) {
        rethrow;
      }
      final safeError = error is PlatformException
          ? AppleMusicException(error.message ?? 'Apple Music 音频准备失败')
          : error;
      failures.add(
        MusicSourceAttemptFailure(
          source: _ikunSource,
          quality: candidate,
          error: safeError,
        ),
      );
    } finally {
      cancellation?.cancel();
    }
  }
  throw MusicSourceFallbackException(failures);
}
