import 'package:flutter/services.dart';

class AppleMusicStream {
  const AppleMusicStream._();

  static const _channel = MethodChannel('cy_shine_music/apple_music_stream');

  static Future<String> prepare({
    required String id,
    required String url,
    required String adamId,
    required String keyEndpoint,
    required String card,
  }) async {
    final result = await _channel.invokeMethod<String>('prepare', {
      'id': id,
      'url': url,
      'adamId': adamId,
      'keyEndpoint': keyEndpoint,
      'card': card,
    });
    if (result == null || result.isEmpty) {
      throw PlatformException(code: 'APPLE_STREAM', message: 'Apple Music 音频准备失败');
    }
    return result;
  }

  static Future<void> release(String id) =>
      _channel.invokeMethod<void>('release', {'id': id});
}
