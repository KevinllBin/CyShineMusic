import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/music_url.dart';
import '../../core/music_sources/music_source_controller.dart';
import '../../core/music_sources/music_url_resolver.dart';
import '../../core/services/local_audio_source.dart';
import '../../core/storage/apple_music_card_store.dart';
import '../../core/storage/ikun_card_store.dart';
import '../../core/storage/settings_store.dart';
import '../downloads/download_history_store.dart';

typedef _Ready = MusicSourceFallbackResult<MusicUrl>;

final nextTrackPreloaderProvider = Provider<NextTrackPreloader>((ref) {
  final slot = NextTrackPreloader();
  ref.onDispose(slot.clear);
  ref.listen(
    settingsProvider.select(
      (s) => (s.onlinePlaybackQuality, s.appleMusicService),
    ),
    (_, _) => slot.clear(),
  );
  void changed(AsyncValue<Object?>? before, AsyncValue<Object?> after) {
    if (before?.hasValue == true) slot.clear();
  }

  if (ref.read(playerUrlResolverProvider) is LocalMusicUrlResolver) {
    ref.listen(ikunCardProvider, changed);
    ref.listen(ceruAppleMusicCardProvider, changed);
    ref.listen(musicSourceControllerProvider, changed);
  }
  return slot;
});

Quality initialPlaybackQuality(
  MusicInfo music,
  OnlinePlaybackQuality preference,
) =>
    (music.meta.qualitys.isEmpty ? preference.preferredQuality : null) ??
    music.playbackQualityFor(preference);

/// One speculative item. A matching load takes ownership (even in flight).
/// All other paths release the stream, without touching playback or history.
class NextTrackPreloader {
  _Pending? _next;
  DownloadHistoryEntry? _considered;

  void prepare(
    DownloadHistoryEntry entry,
    MusicUrlResolver resolver,
    OnlinePlaybackQuality preference,
  ) {
    if (identical(_considered, entry)) return;
    clear();
    _considered = entry;
    final path = entry.savedPath;
    if (path != null && path.isNotEmpty && isLocalAudioSourceAvailable(path)) {
      return;
    }
    final music = entry.musicInfo;
    if (music == null) return;
    final next = _next = _Pending(music);
    next.ready = next.resolve(resolver, preference);
    next.expiry = Timer(const Duration(seconds: 45), clear);
  }

  void clear() {
    _considered = null;
    final next = _next;
    if (next == null) return;
    _next = null;
    next.expiry.cancel();
    next.cancelled = true;
    next.ready.then((result) => result?.value.release?.call()).ignore();
  }

  Future<MusicSourceFallbackResult<MusicUrl>> load(
    MusicUrlResolver resolver, {
    required MusicInfo music,
    required Quality quality,
    required Set<String> excludedSourceIds,
    required bool Function() isCancelled,
    required MusicSourceUrlConsumer<MusicUrl> use,
  }) async {
    final next = _next;
    if (next != null && next.matches(music) && excludedSourceIds.isEmpty) {
      _next = null;
      _considered = null;
      next.expiry.cancel();
      next.foregroundCancelled = isCancelled;
      final prepared = await next.ready;
      if (prepared != null) {
        final url = prepared.value;
        if (next.requested == quality && !isCancelled()) {
          try {
            await use(prepared.source, url);
            return prepared;
          } catch (_) {
            if (!isCancelled()) await url.invalidate?.call();
            // A speculative link may have expired. Resolve normally below.
          }
        }
        await url.release?.call();
      }
    } else {
      clear();
    }
    if (isCancelled()) throw const MusicSourceFallbackCancelledException();
    return resolver.useFirstAvailable(
      music: music,
      quality: quality,
      excludedSourceIds: excludedSourceIds,
      isCancelled: isCancelled,
      use: use,
    );
  }
}

class _Pending {
  _Pending(this.music);

  final MusicInfo music;
  late final Timer expiry;
  late final Future<_Ready?> ready;
  Quality? requested;
  bool cancelled = false;
  bool Function()? foregroundCancelled;

  bool matches(MusicInfo track) =>
      music.source == track.source &&
      music.id == track.id &&
      music.meta.songId == track.meta.songId &&
      music.meta.hash == track.meta.hash;

  Future<_Ready?> resolve(
    MusicUrlResolver resolver,
    OnlinePlaybackQuality preference,
  ) async {
    try {
      final quality = preference == OnlinePlaybackQuality.highest
          ? await resolver.highestQualityFor(music)
          : initialPlaybackQuality(music, preference);
      if (cancelled) return null;
      requested = quality;
      return await resolver.useFirstAvailable<MusicUrl>(
        music: music,
        quality: quality,
        isCancelled: () => cancelled || (foregroundCancelled?.call() ?? false),
        use: (_, url) async {
          // A speculative read must not delay the foreground load.
          unawaited(url.warmUp?.call().catchError((Object _) {}));
          return url;
        },
      );
    } catch (_) {
      // Never skip or downgrade the current song because the next one failed.
      return null;
    }
  }
}
