import 'package:dio/dio.dart';

import '../../models/apple_music_service.dart';
import '../../models/enums.dart';
import '../../models/lyric_info.dart';
import '../../models/music_info.dart';
import '../internal/apple_lyrics.dart';

class CeruRequestException extends AppleMusicException {
  const CeruRequestException(super.message, {this.type, this.status});

  const CeruRequestException.timeout()
    : this('聆澜服务请求超时，请稍后重试', type: DioExceptionType.receiveTimeout);

  final DioExceptionType? type;
  final int? status;

  bool get isReceiveTimeout => type == DioExceptionType.receiveTimeout;

  bool get stopsQualityFallback => switch (type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.connectionError ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.badCertificate => true,
    _ => status == 401 || status == 403 || status == 429,
  };
}

class CeruAppleMusicClient {
  CeruAppleMusicClient(this._dio);

  final Dio _dio;
  static final _origin = Uri.https('source.shiqianjiang.cn');
  static final _catalogId = RegExp(r'^\d+$');

  Future<void> validateCard(String card) async {
    // The public sources list also succeeds anonymously. Resolve a catalog song
    // to verify access to AM, without opening any media or templates.
    await _media(card, '535824738', Quality.k320);
  }

  Future<AppleMusicMedia> getMedia(
    String card,
    MusicInfo music,
    Quality quality, {
    Duration? timeout,
  }) => _media(card, music.meta.songId.toString(), quality, timeout: timeout);

  Future<AppleMusicMedia> _media(
    String card,
    String songId,
    Quality quality, {
    Duration? timeout,
  }) async {
    if (!_catalogId.hasMatch(songId)) {
      throw const AppleMusicException('Apple Music 歌曲 ID 无效');
    }
    final data = await _request(
      card,
      _origin.replace(
        path: '/api/music/url',
        queryParameters: {
          'source': 'am',
          'songId': songId,
          'quality': quality.code,
        },
      ),
      timeout: timeout,
    );
    final url = _text(data, [
      'url',
      'hlsPlaylistUrl',
      'hls_playlist_url',
      'm3u8',
    ]);
    final media = Uri.tryParse(url ?? '');
    if (media == null ||
        media.scheme != 'https' ||
        media.host.isEmpty ||
        media.userInfo.isNotEmpty) {
      throw const AppleMusicException('聆澜未返回有效的 Apple Music 播放清单');
    }

    final endpoint = Uri.tryParse(
      _text(data, ['keyEndpoint', 'key_endpoint']) ?? '/api/music/key',
    );
    final keyUri = endpoint == null ? null : _origin.resolveUri(endpoint);
    if (keyUri == null ||
        keyUri.scheme != _origin.scheme ||
        keyUri.host != _origin.host ||
        keyUri.port != _origin.port ||
        keyUri.userInfo.isNotEmpty) {
      throw const AppleMusicException('聆澜返回了无效的 Apple Music 模板接口');
    }

    final adamId = _text(data, ['adamId', 'adam_id']);
    return (
      url: media.toString(),
      adamId: adamId != null && _catalogId.hasMatch(adamId) ? adamId : songId,
      keyEndpoint: keyUri.toString(),
      codec:
          _text(data, ['codec']) ??
          (quality == Quality.k320 || quality == Quality.k128 ? 'aac' : 'alac'),
    );
  }

  Future<Map<String, dynamic>> getKeyTemplate(
    String card, {
    required String keyEndpoint,
    required String adamId,
    required String uri,
  }) async {
    if (!uri.startsWith('skd://')) {
      throw const AppleMusicException('Apple Music 分片缺少密钥标识');
    }
    final endpoint = Uri.tryParse(keyEndpoint);
    final keyUri = endpoint == null ? null : _origin.resolveUri(endpoint);
    if (keyUri == null ||
        keyUri.scheme != _origin.scheme ||
        keyUri.host != _origin.host ||
        keyUri.port != _origin.port ||
        keyUri.userInfo.isNotEmpty) {
      throw const AppleMusicException('聆澜返回了无效的 Apple Music 模板接口');
    }
    final targetMusicId = uri == 'skd://itunes.apple.com/P000000000/s1/e1'
        ? '0'
        : adamId;
    return _request(
      card,
      keyUri,
      body: {'source': 'am', 'musicId': targetMusicId, 'uri': uri},
    );
  }

  Future<LyricInfo> getLyric(String card, MusicInfo music) async {
    final data = await _request(
      card,
      _origin.replace(path: '/api/music/lyric'),
      body: {'source': 'am', 'musicId': music.meta.songId.toString()},
    );
    return convertAppleTtmlLyrics(_text(data, ['lyric', 'ttml']) ?? '');
  }

  Future<Map<String, dynamic>> _request(
    String card,
    Uri uri, {
    Map<String, String>? body,
    Duration? timeout,
  }) async {
    if (card.isEmpty) {
      throw const AppleMusicException('请先在设置中导入聆澜卡密');
    }
    try {
      final cancelToken = timeout == null ? null : CancelToken();
      final request = _dio.requestUri<Map<String, dynamic>>(
        uri,
        data: body,
        cancelToken: cancelToken,
        options: Options(
          method: body == null ? 'GET' : 'POST',
          contentType: body == null ? null : Headers.jsonContentType,
          headers: {'X-Api-Key': card, 'Accept': 'application/json'},
          followRedirects: false,
        ),
      );
      final response = timeout == null
          ? await request
          : await request.timeout(
              timeout,
              onTimeout: () {
                cancelToken!.cancel();
                throw const CeruRequestException.timeout();
              },
            );
      final envelope =
          response.data ?? (throw const AppleMusicException('聆澜返回了无效响应'));
      _checkStatus(int.tryParse(envelope['code']?.toString() ?? ''));
      final data = envelope['data'];
      return data is Map<String, dynamic> ? data : envelope;
    } on DioException catch (error) {
      _checkStatus(error.response?.statusCode);
      if (error.type == DioExceptionType.receiveTimeout) {
        throw const CeruRequestException.timeout();
      }
      throw CeruRequestException('无法连接聆澜服务，请稍后重试', type: error.type);
    }
  }

  static void _checkStatus(int? status) {
    if (status == 401 || status == 403) {
      throw CeruRequestException('聆澜卡密无效、已过期或未开通 Apple Music', status: status);
    }
    if (status == 404) {
      throw CeruRequestException('聆澜暂未提供该 Apple Music 内容', status: status);
    }
    if (status == 429) {
      throw CeruRequestException('聆澜请求过于频繁，请稍后重试', status: status);
    }
    if (status != null && status >= 400) {
      throw CeruRequestException('聆澜服务请求失败，请稍后重试', status: status);
    }
  }

  static String? _text(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];
      final text = switch (value) {
        String() => value.trim(),
        num() => value.toString(),
        _ => '',
      };
      if (text.isNotEmpty) return text;
    }
    return null;
  }
}
