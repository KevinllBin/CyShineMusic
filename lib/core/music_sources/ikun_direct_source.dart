import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ikun_sdk/ikun_sdk.dart';

import '../app_info.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import 'apple_cbcs_decoder.dart';
import 'apple_cbcs_stream_server.dart';
import 'cenc_stream_server.dart';
import 'music_source_models.dart';
import 'qmc2_stream_server.dart';
import 'temari_ffi_decryptor.dart';

export 'package:ikun_sdk/ikun_sdk.dart'
    show IkunDirectException, IkunOperation, IkunPost;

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

final ikunDirectClientProvider = Provider<IkunDirectClient>((ref) {
  final qmcServer = Qmc2StreamServer();
  final cencServer = CencStreamServer();
  final appleCbcsServer = AppleCbcsStreamServer();
  ref.onDispose(() {
    unawaited(qmcServer.dispose());
    unawaited(cencServer.dispose());
    unawaited(appleCbcsServer.dispose());
  });
  return IkunDirectClient(
    dio: ref.watch(_ikunDioProvider),
    streamServer: qmcServer,
    cencServer: cencServer,
    appleCbcsServer: appleCbcsServer,
    appVersion: ref.watch(appVersionProvider),
  );
});

class IkunDirectClient {
  IkunDirectClient({
    required Dio dio,
    required Qmc2StreamServer streamServer,
    CencStreamServer? cencServer,
    AppleCbcsStreamServer? appleCbcsServer,
    required this.appVersion,
  }) : _transport = IkunTransport(dio, appVersion),
       _streamServer = streamServer,
       _cencServer = cencServer ?? CencStreamServer(),
       _appleCbcsServer = appleCbcsServer ?? AppleCbcsStreamServer();

  final IkunTransport _transport;
  final Qmc2StreamServer _streamServer;
  final CencStreamServer _cencServer;
  final AppleCbcsStreamServer _appleCbcsServer;
  final String appVersion;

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
      final adamIdText = body['adamId']?.toString().trim() ?? '';
      final adamId = adamIdText.isEmpty ? musicId : adamIdText;
      final codec = body['codec']?.toString().trim();
      final template = body['template'];
      final localUrl = await _appleCbcsServer.register(
        playlistUrl: rawUrl,
        codec: codec,
        fetchTemplate: (uri) => _fetchAppleMusicTemplate(
          template: template,
          adamId: adamId,
          uri: uri,
          card: card,
        ),
      );
      final token = Uri.parse(localUrl).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: localUrl,
        type: responseQuality,
        fileName: 'stream.m4a',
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
  }) => _transport.post(operation: operation, arguments: arguments);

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
