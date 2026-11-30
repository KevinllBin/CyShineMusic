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
    String service = 'ikun',
    String? codec,
    void Function(Map<Object?, Object?>)? onTimings,
  }) async {
    try {
      final result = await _channel.invokeMethod<Object>('prepare', {
        'id': id,
        'url': url,
        'adamId': adamId,
        'keyEndpoint': keyEndpoint,
        'card': card,
        'service': service,
        'codec': codec,
      });
      final address = result is Map ? result['url'] : result;
      if (result case {'timings': final Map<Object?, Object?> timings}) {
        onTimings?.call(timings);
      }
      if (address is! String || address.isEmpty) {
        throw PlatformException(
          code: 'APPLE_STREAM',
          message: 'Apple Music 音频准备失败',
        );
      }
      return address;
    } on PlatformException catch (error) {
      if (error.details case final Map<Object?, Object?> timings) {
        onTimings?.call(timings);
      }
      rethrow;
    }
  }

  static Future<void> release(String id) =>
      _channel.invokeMethod<void>('release', {'id': id});
}
