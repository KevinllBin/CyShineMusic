import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'saf_storage.dart';
import 'storage_location.dart';
import '../../features/downloads/download_progress.dart';
import '../../features/downloads/download_history_store.dart';
import '../../features/playlists/playlist_store.dart';
import '../api/api_client.dart';
import '../api/music_api.dart';
import '../models/enums.dart';
import '../models/lyric_format.dart';
import '../models/music_info.dart';
import '../music_sources/music_url_resolver.dart';
import '../storage/settings_store.dart';
import '../ui/cover_image_source.dart';
import 'app_logger.dart';
import 'file_naming.dart';
import 'lyric_builder.dart';
import 'tagger.dart';
import 'local_audio_library_events.dart';
import 'media_library.dart';

class EmbedRequest {
  const EmbedRequest({
    this.embedCover = true,
    this.embedLyric = true,
    this.embedTranslatedLyric = true,
    this.embedRomanLyric = true,
    this.lyricFormat = EmbeddedLyricFormat.automatic,
  });

  const EmbedRequest.richest()
    : embedCover = true,
      embedLyric = true,
      embedTranslatedLyric = true,
      embedRomanLyric = true,
      lyricFormat = EmbeddedLyricFormat.automatic;

  final bool embedCover;
  final bool embedLyric;
  final bool embedTranslatedLyric;
  final bool embedRomanLyric;
  final EmbeddedLyricFormat lyricFormat;

  bool get needsMetadata =>
      embedCover || embedLyric || embedTranslatedLyric || embedRomanLyric;
}

class DownloadResult {
  const DownloadResult({required this.path});
  final String path;
}

class DownloadSourceFallbackException implements Exception {
  const DownloadSourceFallbackException(this.message);

  final String message;

  @override
  String toString() => message;
}

class BatchDownloadResult {
  const BatchDownloadResult({required this.music, this.result, this.error});

  final MusicInfo music;
  final DownloadResult? result;
  final Object? error;

  bool get success => result != null;
}

class DownloadService {
  DownloadService(this._ref);

  final Ref _ref;
  static const _mediaScanChannel = MethodChannel('cy_shine_music/media_scan');
  static const int batchConcurrency = 3;

  final Set<String> _batchDownloadKeys = {};
  final Set<String> _reservedTargetPaths = {};

  Future<List<BatchDownloadResult>> downloadMany({
    required List<MusicInfo> musics,
    EmbedRequest embed = const EmbedRequest.richest(),
    int concurrency = batchConcurrency,
    OnlinePlaybackQuality qualityPreference = OnlinePlaybackQuality.highest,
  }) async {
    if (musics.isEmpty) return const [];

    final busyMusicIds = {
      for (final task in _ref.read(downloadProgressProvider).tasks)
        if (task.isBusy && task.musicId.trim().isNotEmpty) task.musicId.trim(),
    };
    final seen = <String>{};
    final pending = <({String key, MusicInfo music})>[];
    for (final music in musics) {
      final key = _batchDownloadKey(music);
      final musicId = music.id.trim();
      if (!seen.add(key) ||
          (musicId.isNotEmpty && busyMusicIds.contains(musicId)) ||
          !_batchDownloadKeys.add(key)) {
        continue;
      }
      pending.add((key: key, music: music));
    }
    if (pending.isEmpty) return const [];

    final results = List<BatchDownloadResult?>.filled(pending.length, null);
    final workerCount = concurrency
        .clamp(1, batchConcurrency)
        .clamp(1, pending.length);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex;
        nextIndex += 1;
        if (index >= pending.length) return;
        final job = pending[index];
        try {
          final quality = _batchQualityFor(job.music, qualityPreference);
          final result = await downloadOne(
            music: job.music,
            quality: quality,
            embed: embed,
          );
          results[index] = BatchDownloadResult(
            music: job.music,
            result: result,
          );
        } catch (error) {
          results[index] = BatchDownloadResult(music: job.music, error: error);
        } finally {
          _batchDownloadKeys.remove(job.key);
        }
      }
    }

    try {
      await Future.wait(List.generate(workerCount, (_) => worker()));
    } finally {
      for (final job in pending) {
        _batchDownloadKeys.remove(job.key);
      }
    }
    return results.whereType<BatchDownloadResult>().toList(growable: false);
  }

  Quality? _batchQualityFor(MusicInfo music, OnlinePlaybackQuality preference) {
    if (preference.preferredQuality == null) return null;
    return music.playbackQualityFor(preference);
  }

  String _batchDownloadKey(MusicInfo music) {
    final source = music.source.code;
    final id = music.id.trim();
    if (id.isNotEmpty) return '$source\u0000$id';
    return '$source\u0000${music.name.trim().toLowerCase()}'
        '\u0000${music.singer.trim().toLowerCase()}';
  }

  Future<DownloadResult> downloadOne({
    required MusicInfo music,
    Quality? quality,
    required EmbedRequest embed,
    CancelToken? cancelToken,
    String? batchTaskId,
  }) async {
    final progress = _ref.read(downloadProgressProvider.notifier);
    final taskId = progress.start(music, batchTaskId: batchTaskId);

    final api = _ref.read(musicApiProvider);
    final resolver = _ref.read(musicUrlResolverProvider);
    final dio = _ref.read(apiClientProvider);
    final settings = _ref.read(settingsProvider);

    void log(String msg) {
      AppLogger.write('download', msg);
    }

    void ensureActive() {
      final cancellation = cancelToken?.cancelError;
      if (cancellation != null) throw cancellation;
    }

    Quality? selectedQuality = quality;
    Directory? taskCacheDir;
    try {
      ensureActive();
      final requestedQuality = selectedQuality ??= await resolver
          .highestQualityFor(music);
      ensureActive();
      log('==== NEW DOWNLOAD ====');
      log(
        'start ${music.source.code} "${music.name} - ${music.singer}" '
        'quality=${requestedQuality.code} '
        'qualityMode=${quality == null ? "source-highest" : "explicit"} '
        'lyricFormat=${embed.lyricFormat.code}',
      );

      // Resolve and transfer inside the same source attempt so a stale CDN
      // URL can fall through to the next enabled source.
      log('step1 resolve with enabled local music sources');
      final destDir = await _resolveDestinationDir(settings.downloadDir, log);
      final cacheRoot = await getTemporaryDirectory();
      taskCacheDir = await cacheRoot.createTemp('cyshine-download-');
      ensureActive();

      final MusicSourceFallbackResult<_DownloadedAudio> sourceResult;
      try {
        sourceResult = await resolver.useFirstAvailable<_DownloadedAudio>(
          music: music,
          quality: requestedQuality,
          isCancelled: cancelToken == null
              ? null
              : () => cancelToken.isCancelled,
          shouldFallbackOnConsumerError: _shouldFallbackAfterDownloadError,
          use: (source, musicUrl) async {
            ensureActive();
            if (musicUrl.url.trim().isEmpty) {
              throw Exception('音源未返回音频地址');
            }
            final resolvedQuality = musicUrl.type ?? requestedQuality;
            final resolvedFileExtension = _extensionFromFileName(
              musicUrl.fileName,
            );
            final extension = music.source == MusicSource.am
                ? 'm4a'
                : resolvedFileExtension ??
                      FileNaming.extensionFor(
                        requestedQuality,
                        resolvedQuality,
                      );
            final fileName = FileNaming.build(
              music,
              extension,
              format: settings.downloadFileNameFormat,
            );
            final candidateTmpPath = p.join(taskCacheDir!.path, fileName);

            progress.updateStage(
              taskId,
              DownloadStage.downloading,
              message: '正在尝试音源：${source.name}',
            );
            progress.updateBytes(taskId, 0, null);
            log(
              'step1 OK source=${source.name} url.len=${musicUrl.url.length} '
              'type=${musicUrl.type}',
            );
            log('step2 destDir=$destDir fileName=$fileName');
            log('step3 GET source=${source.name} ${_shortUrl(musicUrl.url)}');
            try {
              await dio.download(
                musicUrl.url,
                candidateTmpPath,
                cancelToken: cancelToken,
                options: Options(
                  headers: const {
                    'User-Agent':
                        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                        'AppleWebKit/537.36 (KHTML, like Gecko) '
                        'Chrome/120.0.0.0 Safari/537.36',
                  },
                  responseType: ResponseType.bytes,
                ),
                onReceiveProgress: (received, total) {
                  progress.updateBytes(
                    taskId,
                    received,
                    total > 0 ? total : null,
                  );
                },
              );
            } catch (error) {
              log('step3 FAIL source=${source.name}: $error');
              if (error is DioException) {
                log(
                  'step3 dio: type=${error.type} message=${error.message} '
                  'status=${error.response?.statusCode}',
                );
              }
              await _deleteTemporaryFile(candidateTmpPath);
              rethrow;
            } finally {
              await musicUrl.release?.call();
            }
            log('step3 OK source=${source.name} bytes downloaded to tmp');
            return _DownloadedAudio(
              tmpPath: candidateTmpPath,
              fileName: fileName,
              quality: resolvedQuality,
            );
          },
        );
      } on MusicSourceFallbackException catch (error) {
        throw _downloadFallbackException(error);
      } catch (e) {
        log('step1/3 FAIL: $e');
        if (e is DioException) {
          log(
            'step1/3 dio: type=${e.type} message=${e.message} '
            'status=${e.response?.statusCode} body=${e.response?.data}',
          );
        }
        rethrow;
      }
      final downloaded = sourceResult.value;
      final tmpPath = downloaded.tmpPath;
      final fileName = downloaded.fileName;
      final resolvedQuality = downloaded.quality;
      ensureActive();

      // 4. Embed core tags plus any cover/lyrics fetched on-device.
      Uint8List? coverBytes;
      String? finalLyric;
      if (embed.needsMetadata) {
        progress.updateStage(taskId, DownloadStage.fetchingMeta);
        if (embed.embedCover) {
          coverBytes = await _fetchCoverBytes(
            api,
            dio,
            music,
            log,
            cancelToken: cancelToken,
          );
          log('step4 cover bytes=${coverBytes?.length ?? 0}');
        }
        ensureActive();

        if (embed.embedLyric ||
            embed.embedTranslatedLyric ||
            embed.embedRomanLyric) {
          try {
            final lyricInfo = await api.getLyric(musicInfo: music);
            log(
              'step4 lyric parts lrc=${lyricInfo.lyric.length} '
              'word=${lyricInfo.lxlyric?.length ?? 0} '
              'tlrc=${lyricInfo.tlyric?.length ?? 0} '
              'rlrc=${lyricInfo.rlyric?.length ?? 0}',
            );
            finalLyric = LyricBuilder.build(
              lyricInfo,
              LyricEmbedOptions(
                embedLyric: embed.embedLyric,
                embedTranslatedLyric: embed.embedTranslatedLyric,
                embedRomanLyric: embed.embedRomanLyric,
                format: embed.lyricFormat,
                source: music.source,
              ),
            );
            if (finalLyric.isEmpty) finalLyric = null;
            log('step4 lyric length=${finalLyric?.length ?? 0}');
          } catch (e) {
            log('step4 lyric FAIL: $e');
            finalLyric = null;
          }
        }
      }

      // Title/artist/album are always written. A temporary lyric or cover
      // failure must not leave a downloaded audio file completely untagged.
      ensureActive();
      progress.updateStage(taskId, DownloadStage.tagging);
      log(
        'step4 tagging start cover=${coverBytes?.length ?? 0} '
        'lyric=${finalLyric?.length ?? 0}',
      );
      try {
        final verify = await Tagger.write(
          tmpPath,
          TaggingPayload(
            title: music.name,
            artist: music.singer,
            album: music.albumName,
            coverBytes: coverBytes,
            lyrics: finalLyric,
          ),
        );
        log(
          'step4 tagging OK verifyLyrics=${verify?.lyricsLength ?? -1} '
          'verifyCover=${verify?.artworkLength ?? -1}',
        );
        // Surface verify gaps to the UI so silent "no cover/lyric" bugs stop
        // being silent. A null result means the verify read itself failed.
        if (verify != null) {
          final wantedLyric = finalLyric != null && finalLyric.isNotEmpty;
          final wantedCover = coverBytes != null && coverBytes.isNotEmpty;
          final lyricBroken = wantedLyric && verify.lyricsLength == 0;
          final coverBroken = wantedCover && verify.artworkLength == 0;
          if (lyricBroken || coverBroken) {
            final parts = <String>[];
            if (lyricBroken) parts.add('歌词');
            if (coverBroken) parts.add('封面');
            progress.updateStage(
              taskId,
              DownloadStage.tagging,
              message: '${parts.join('、')}标签写入失败',
            );
          }
        }
      } catch (e, s) {
        log('step4 tagging FAIL, keep raw audio: $e');
        log('step4 stack: $s');
        progress.updateStage(
          taskId,
          DownloadStage.tagging,
          message: '标签写入失败：$e（音频本身正常）',
        );
      }

      // 5. Move to user-visible directory + trigger MediaScanner.
      // Once committing starts, finish recording this file even if paused.
      ensureActive();
      progress.updateStage(taskId, DownloadStage.finishing);
      final finalPath = await _moveToTarget(tmpPath, destDir, fileName);
      await _scanMedia(finalPath);
      await LocalAudioLibraryEvents.saved(
        finalPath,
        tags: EmbeddedAudioTags(
          title: music.name,
          artist: music.singer,
          album: music.albumName,
          artworkBytes: embed.embedCover ? coverBytes : null,
        ),
      );

      log('DONE $finalPath');
      progress.finish(taskId, finalPath);
      await _recordCompleted(music, resolvedQuality, finalPath, log);
      await _attachDownload(music, resolvedQuality, finalPath, log);
      return DownloadResult(path: finalPath);
    } catch (e, s) {
      if (cancelToken?.isCancelled ?? false) {
        log('CANCELLED: $e');
        progress.cancel(taskId);
        rethrow;
      }
      log('FAILED at outer catch: $e');
      log('stack: $s');
      progress.fail(taskId, _messageFor(e));
      await _recordFailed(
        music,
        selectedQuality ?? music.bestQuality,
        _messageFor(e),
        log,
      );
      rethrow;
    } finally {
      if (taskCacheDir != null) {
        try {
          if (taskCacheDir.existsSync()) {
            await taskCacheDir.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
  }

  String? _extensionFromFileName(String? fileName) {
    final value = fileName?.trim();
    if (value == null || value.isEmpty) return null;
    final dot = value.lastIndexOf('.');
    if (dot < 0 || dot == value.length - 1) return null;
    final extension = value.substring(dot + 1).toLowerCase();
    return const {
          'aac',
          'alac',
          'ape',
          'flac',
          'm4a',
          'mp3',
          'ogg',
          'opus',
          'wav',
        }.contains(extension)
        ? extension
        : null;
  }

  Future<Uint8List?> _fetchCoverBytes(
    MusicApi api,
    Dio dio,
    MusicInfo music,
    void Function(String) log, {
    CancelToken? cancelToken,
  }) async {
    String? picUrl;
    try {
      picUrl = await api.getPicUrl(musicInfo: music);
      log('step4 cover url from api=${_shortUrl(picUrl)}');
    } catch (e) {
      log('step4 cover api FAIL: $e');
      picUrl = music.meta.picUrl;
      log('step4 cover fallback meta=${_shortUrl(picUrl)}');
    }
    if (picUrl == null || picUrl.isEmpty) {
      log('step4 cover skip: empty url');
      return null;
    }
    picUrl = CoverImageSource.normalizeUrl(picUrl, size: 500);
    if (picUrl == null || picUrl.isEmpty) {
      log('step4 cover skip: normalized empty url');
      return null;
    }
    try {
      final headers = <String, String>{
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        ...?CoverImageSource.headersFor(picUrl),
      };
      final resp = await dio.get<List<int>>(
        picUrl,
        options: Options(responseType: ResponseType.bytes, headers: headers),
        cancelToken: cancelToken,
      );
      final bytes = Uint8List.fromList(resp.data ?? const []);
      final contentType = resp.headers.value('content-type') ?? '';
      log(
        'step4 cover GET OK status=${resp.statusCode} '
        'contentType=$contentType bytes=${bytes.length}',
      );
      if (bytes.isEmpty) return null;
      final detectedMimeType = imageMimeTypeFromBytes(bytes);
      if (detectedMimeType == null) {
        log('step4 cover rejected: response is not a supported image');
        return null;
      }
      log('step4 cover detectedMimeType=$detectedMimeType');
      return bytes;
    } catch (e) {
      log('step4 cover GET FAIL: $e');
      return null;
    }
  }

  String _shortUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    return url.length > 160 ? '${url.substring(0, 160)}...' : url;
  }

  bool _shouldFallbackAfterDownloadError(Object error) {
    if (error is DioException && CancelToken.isCancel(error)) return false;
    if (error is FileSystemException) return false;
    if (error is DioException && error.error is FileSystemException) {
      return false;
    }
    return true;
  }

  DownloadSourceFallbackException _downloadFallbackException(
    MusicSourceFallbackException error,
  ) {
    if (error.failures.isEmpty) {
      return const DownloadSourceFallbackException('没有更多可用的备用音源');
    }
    final last = error.failures.last;
    return DownloadSourceFallbackException(
      '所有已启用音源均无法下载这首歌（已尝试 ${error.failures.length} 个）：'
      '${last.source.name}：${_messageFor(last.error)}',
    );
  }

  Future<void> _deleteTemporaryFile(String path) async {
    try {
      final file = File(path);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  Future<String> _resolveDestinationDir(
    String requested,
    void Function(String) log,
  ) async {
    if (isContentLocation(requested)) {
      await SafStorage.validateDirectory(requested, writable: true);
      return requested;
    }
    if (await MediaLibrary.canSave(requested)) return requested;
    final dir = Directory(requested);
    Directory? probeDir;
    try {
      if (!dir.existsSync()) {
        log('destDir does not exist, creating: ${dir.path}');
        await dir.create(recursive: true);
      }
      // Concurrent downloads must not write/delete each other's probe.
      probeDir = await dir.createTemp('.cyshine-probe-');
      final probe = File(p.join(probeDir.path, 'write-test'));
      await probe.writeAsString('ok');
      return dir.path;
    } catch (e) {
      log('destDir FAILED ${dir.path}: $e; falling back to app-private');
      final fallback = await getApplicationDocumentsDirectory();
      final fb = Directory(
        p.join(fallback.path, Platform.isIOS ? 'Music' : 'CyShineMusic'),
      );
      if (!fb.existsSync()) fb.createSync(recursive: true);
      return fb.path;
    } finally {
      if (probeDir != null) {
        try {
          await probeDir.delete(recursive: true);
        } catch (e) {
          // Cleanup failure does not mean the destination is unwritable.
          log('destDir probe cleanup FAIL: $e');
        }
      }
    }
  }

  Future<String> _moveToTarget(
    String tmpPath,
    String destination,
    String fileName,
  ) async {
    if (isContentLocation(destination)) {
      return SafStorage.saveFile(destination, tmpPath, fileName);
    }
    if (await MediaLibrary.canSave(destination)) {
      return MediaLibrary.save(destination, tmpPath, fileName);
    }
    final destDir = Directory(destination);
    final destPath = p.join(destDir.path, _dedupedName(destDir, fileName));
    // Reserve synchronously before rename/copy yields to another download.
    _reservedTargetPaths.add(destPath);
    final tmp = File(tmpPath);
    try {
      return (await tmp.rename(destPath)).path;
    } on FileSystemException {
      // rename fails across fs boundaries (sdcard → emulated); copy instead.
      await tmp.copy(destPath);
      await tmp.delete();
      return destPath;
    } finally {
      _reservedTargetPaths.remove(destPath);
    }
  }

  String _dedupedName(Directory dir, String fileName) {
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var attempt = fileName;
    var i = 1;
    while (File(p.join(dir.path, attempt)).existsSync() ||
        _reservedTargetPaths.contains(p.join(dir.path, attempt))) {
      attempt = '$base ($i)$ext';
      i += 1;
    }
    return attempt;
  }

  Future<void> _scanMedia(String path) async {
    if (!Platform.isAndroid || isContentLocation(path)) return;
    try {
      await _mediaScanChannel.invokeMethod('scan', {'path': path});
    } catch (_) {
      // Best-effort: media library will reindex eventually.
    }
  }

  Future<void> _recordCompleted(
    MusicInfo music,
    Quality quality,
    String savedPath,
    void Function(String) log,
  ) async {
    try {
      final sizeBytes = await SafStorage.size(savedPath).catchError((_) => 0);
      await _ref
          .read(downloadHistoryProvider.notifier)
          .addCompleted(
            music: music,
            quality: quality,
            savedPath: savedPath,
            sizeBytes: sizeBytes > 0 ? sizeBytes : null,
          );
    } catch (e) {
      log('history complete record FAIL: $e');
    }
  }

  Future<void> _recordFailed(
    MusicInfo music,
    Quality quality,
    String message,
    void Function(String) log,
  ) async {
    try {
      await _ref
          .read(downloadHistoryProvider.notifier)
          .addFailed(music: music, quality: quality, message: message);
    } catch (e) {
      log('history failed record FAIL: $e');
    }
  }

  Future<void> _attachDownload(
    MusicInfo music,
    Quality quality,
    String savedPath,
    void Function(String) log,
  ) async {
    try {
      final attached = await _ref
          .read(localPlaylistsProvider.notifier)
          .attachDownload(music: music, quality: quality, localPath: savedPath);
      if (attached > 0) {
        log('playlist path attached to $attached track(s)');
      }
    } catch (e) {
      log('playlist path attach FAIL: $e');
    }
  }

  String _messageFor(Object error) {
    if (error is DioException) return describeDioError(error);
    return error.toString();
  }
}

class _DownloadedAudio {
  const _DownloadedAudio({
    required this.tmpPath,
    required this.fileName,
    required this.quality,
  });

  final String tmpPath;
  final String fileName;
  final Quality quality;
}

final downloadServiceProvider = Provider<DownloadService>(
  (ref) => DownloadService(ref),
);
