import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ikun_sdk/ikun_sdk.dart';

import '../app_info.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import '../services/app_logger.dart';
import '../services/m4a_frame_guard.dart';
import 'apple_cbcs_decoder.dart';
import 'apple_cbcs_stream_server.dart';
import 'cenc_stream_server.dart';
import 'media_url_cache.dart';
import 'music_source_models.dart';
import 'qmc2_stream_server.dart';
import 'temari_ffi_decryptor.dart';

export 'package:ikun_sdk/ikun_sdk.dart'
    show IkunDirectException, IkunOperation, IkunPost;

part 'playback_worker.dart';

@visibleForTesting
final ikunWorkerTestEventsProvider = Provider<SendPort>(
  (ref) => throw UnimplementedError(),
);

const kIkunDirectSourceId = 'builtin-ikun-direct';
const _ikunWyQualities = <Quality>[
  Quality.master,
  Quality.atmosPlus,
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunTxQualities = <Quality>[
  Quality.master,
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunKgQualities = <Quality>[
  Quality.master,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunQsQualities = <Quality>[
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunAmQualities = kAppleMusicQualities;

final ikunDirectSource = MusicSourceRecord(
  id: kIkunDirectSourceId,
  name: 'ikun · 直连',
  description: '直连取流',
  author: 'CyShineMusic',
  homepage: '',
  version: '1',
  origin: 'builtin',
  importedAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  capabilities: const {
    MusicSource.wy: _ikunWyQualities,
    MusicSource.tx: _ikunTxQualities,
    MusicSource.kg: _ikunKgQualities,
    MusicSource.kw: _ikunTxQualities,
    MusicSource.qs: _ikunQsQualities,
    MusicSource.am: _ikunAmQualities,
  },
);

final _ikunDioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

final _mediaReporter = Provider<void Function(String)>(
  (ref) => (message) {
    unawaited(AppLogger.write('player-load', message));
  },
);

final ikunDirectClientProvider = Provider<IkunDirectClient>((ref) {
  final host = ref.watch(_workerHostProvider);
  final qmcServer = Qmc2StreamServer();
  final cencServer = CencStreamServer();
  final appleCbcsServer = AppleCbcsStreamServer(
    validateOutput: true,
    onDiagnostic: ref.watch(_mediaReporter),
    acquire: host == null ? null : () => _requestRangeSlot(host),
  );
  ref.onDispose(() {
    unawaited(qmcServer.dispose());
    unawaited(cencServer.dispose());
    unawaited(appleCbcsServer.dispose());
  });
  return IkunDirectClient(
    dio: ref.watch(_ikunDioProvider),
    hostPost: host == null ? null : _requestFromHost(host),
    streamServer: qmcServer,
    cencServer: cencServer,
    appleCbcsServer: appleCbcsServer,
    onMediaInfo: ref.watch(_mediaReporter),
    appVersion: ref.watch(appVersionProvider),
  );
});

class IkunDirectClient {
  IkunDirectClient({
    required Dio dio,
    required Qmc2StreamServer streamServer,
    CencStreamServer? cencServer,
    AppleCbcsStreamServer? appleCbcsServer,
    this.onMediaInfo,
    required this.appVersion,
    IkunPost? hostPost,
  }) : _post = hostPost ?? IkunTransport(dio, appVersion).post,
       _urls = hostPost == null ? MediaUrlCache() : null,
       _streamServer = streamServer,
       _cencServer = cencServer ?? CencStreamServer(),
       _appleCbcsServer =
           appleCbcsServer ?? AppleCbcsStreamServer(validateOutput: true);

  final IkunPost _post;
  // Only the host keeps a cache. Workers send their requests to that host.
  final MediaUrlCache? _urls;
  final Qmc2StreamServer _streamServer;
  final CencStreamServer _cencServer;
  final AppleCbcsStreamServer _appleCbcsServer;
  final void Function(String message)? onMediaInfo;
  final String appVersion;

  void invalidate(MusicInfo music, Quality quality, String card) {
    _urls?.remove(
      mediaDigest([
        music.source.code,
        _musicId(music),
        _wireQuality(music.source, quality),
        card,
      ]),
    );
  }

  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
    required String card,
  }) async {
    if (!ikunDirectSource.supports(music.source)) {
      throw const IkunDirectException('直连不支持该平台');
    }
    final musicId = _musicId(music);
    if (musicId.isEmpty) throw const IkunDirectException('歌曲缺少直连 ID');
    final wireQuality = _wireQuality(music.source, quality);
    final body = await request(
      operation: IkunOperation.track,
      arguments: {
        'source': music.source.code,
        'id': musicId,
        'quality': wireQuality,
        'card': card,
      },
    );
    if ((body['code'] as num?)?.toInt() != 200) {
      throw _serviceError(body, '取流失败');
    }
    final rawUrl = body['url']?.toString().trim() ?? '';
    if (!RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(rawUrl)) {
      throw const IkunDirectException('没有返回有效播放地址');
    }
    final responseQuality =
        Quality.tryFromCode(body['quality']?.toString() ?? '') ?? quality;
    final ekey = body['ekey']?.toString().trim() ?? '';
    if (music.source == MusicSource.qs && ekey.isNotEmpty) {
      final registered = await _cencServer.register(
        upstreamUrl: rawUrl,
        cekHex: ekey,
        headers: const {'Referer': 'https://www.douyin.com/'},
      );
      final token = Uri.parse(
        registered.url,
      ).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: registered.url,
        type: responseQuality,
        fileName: 'stream.${registered.extension}',
        release: () async {
          if (released) return;
          released = true;
          await _cencServer.release(token);
        },
      );
    }
    if (music.source == MusicSource.am) {
      onMediaInfo?.call(_mediaSummary(body, wireQuality));
      final adamIdText = body['adamId']?.toString().trim() ?? '';
      final adamId = adamIdText.isEmpty ? musicId : adamIdText;
      final codec = body['codec']?.toString().trim();
      final localUrl = await _appleCbcsServer.register(
        playlistUrl: rawUrl,
        codec: codec,
        fetchTemplate: (uri) => _fetchAppleMusicTemplate(
          template: body['template'],
          adamId: adamId,
          uri: uri,
          card: card,
        ),
      );
      final token = Uri.parse(localUrl).pathSegments.first.split('.').first;
      final actualCodec = _appleCbcsServer.audioCodec(token);
      final amQuality = actualCodec == 'mp4a' ? Quality.k320 : responseQuality;
      var released = false;
      return MusicUrl(
        url: localUrl,
        type: amQuality,
        fileName: 'stream.m4a',
        playbackFailure: _appleCbcsServer.playbackFailure(token),
        release: () async {
          if (released) return;
          released = true;
          await _appleCbcsServer.release(token);
        },
      );
    }
    if (ekey.isNotEmpty &&
        (music.source == MusicSource.tx || music.source == MusicSource.kw)) {
      final extension = _streamExtension(
        body['format']?.toString() ?? '',
        rawUrl,
        quality,
      );
      final localUrl = await _streamServer.register(
        upstreamUrl: rawUrl,
        ekey: ekey,
        extension: extension,
      );
      final token = Uri.parse(localUrl).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: localUrl,
        type: responseQuality,
        fileName: 'stream.$extension',
        release: () async {
          if (released) return;
          released = true;
          await _streamServer.release(token);
        },
      );
    }
    return MusicUrl(
      url: rawUrl,
      type: responseQuality,
      fileName: _fileNameFromUrl(rawUrl),
    );
  }

  Future<Map<String, dynamic>> request({
    required IkunOperation operation,
    required Map<String, dynamic> arguments,
  }) async {
    final urls = _urls;
    if (urls == null || operation != IkunOperation.track) {
      return _post(operation: operation, arguments: arguments);
    }
    final key = mediaDigest([
      arguments['source'],
      arguments['id'],
      arguments['quality'],
      arguments['card'],
    ]);
    final hit = urls.read<Map<String, dynamic>>(key);
    if (hit != null) return hit;
    final data = await _post(operation: operation, arguments: arguments);
    final uri = Uri.tryParse('${data['url']}');
    if (data['code'] == 200 &&
        uri != null &&
        uri.host.isNotEmpty &&
        (uri.isScheme('http') || uri.isScheme('https'))) {
      urls.put(key, data, expire: data['expire']);
    }
    return data;
  }

  Future<AppleTemplateDecryptor> _fetchAppleMusicTemplate({
    required Object? template,
    required String adamId,
    required String uri,
    required String card,
  }) async {
    final targetMusicId = uri == 'skd://itunes.apple.com/P000000000/s1/e1'
        ? '0'
        : adamId;
    final body = await request(
      operation: IkunOperation.template,
      arguments: {
        'template': template,
        'id': targetMusicId,
        'uri': uri,
        'card': card,
      },
    );
    if ((body['code'] as num?)?.toInt() != 200) {
      throw _serviceError(body, '获取密钥失败');
    }
    final data = body['data'];
    if (data is! Map) {
      throw const IkunDirectException('密钥响应缺少 data');
    }
    return parseAppleTemplateDecryptor(Map<String, dynamic>.from(data));
  }

  // Only known media labels and numeric format fields may leave the worker.
  static String _mediaSummary(Map<String, dynamic> body, String requested) {
    String label(String name, Set<String> allowed) {
      final value = body[name]?.toString().trim().toLowerCase();
      if (value == null || value.isEmpty) return 'absent';
      return allowed.contains(value) ? value : 'other';
    }

    String number(String name) {
      final value = int.tryParse(body[name]?.toString() ?? '');
      return value != null && value > 0 && value <= 100000000
          ? '$value'
          : 'unknown';
    }

    final kind = label('kind', const {'apple-hls', 'hls', 'file'});
    final codec = label('codec', const {'alac', 'aac', 'mp4a', 'flac', 'ec-3'});
    final quality = label('quality', const {'hires', 'flac', '320k'});
    return 'am_response requested=$requested quality=$quality kind=$kind '
        'codec=$codec sampleRate=${number('sampleRate')} '
        'bitDepth=${number('bitDepth')} bitrate=${number('bitrate')}';
  }

  // Never forward a remote error message to playback logs or the UI.
  static IkunDirectException _serviceError(
    Map<String, dynamic> body,
    String fallback,
  ) => IkunDirectException(switch (body['code']) {
    401 || 403 => 'ikun 卡密无效或已过期，请在设置中重新导入',
    429 => '直连请求过于频繁，请稍后重试',
    _ => fallback,
  });

  static String _musicId(MusicInfo music) {
    final value = music.source == MusicSource.kg
        ? (music.meta.hash ?? music.meta.songId)
        : music.meta.songId;
    var id = value.toString().trim();
    if (music.source == MusicSource.kw) {
      id = id.replaceFirst(RegExp(r'^MUSIC_', caseSensitive: false), '');
    }
    return id;
  }

  static String _wireQuality(MusicSource source, Quality quality) {
    if (source == MusicSource.am) {
      return switch (quality) {
        Quality.master || Quality.hires || Quality.flac24bit => 'hires',
        Quality.flac || Quality.ape || Quality.wav => 'flac',
        _ => '320k',
      };
    }
    if (quality == Quality.flac24bit) return 'hires';
    return quality.code;
  }

  static String _streamExtension(String format, String url, Quality quality) {
    final value = format.toLowerCase();
    if (value.contains('mgg') || value.contains('ogg')) return 'ogg';
    if (value.contains('flac') || value.contains('mflac')) return 'flac';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mgg') || path.endsWith('.ogg')) return 'ogg';
    if (path.endsWith('.mflac') || path.endsWith('.flac')) return 'flac';
    return quality.extension == 'mp3' ? 'ogg' : quality.extension;
  }

  static String? _fileNameFromUrl(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    if (path.isEmpty) return null;
    final name = path.split('/').last.trim();
    return name.contains('.') ? name : null;
  }
}
