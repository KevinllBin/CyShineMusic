import 'dart:async';

import 'package:cy_shine_music/core/music_sources/quickjs_music_source_runtime.dart';

/// Substitute the JS isolate in tests of the resolver, import and update logic.
class FakeMusicSourceEngine extends QuickJsMusicSourceRuntime {
  FutureOr<void> Function(Map<String, dynamic>)? onLoad;
  FutureOr<Map<String, dynamic>> Function(Map<String, dynamic>)? onResolve;
  void Function(Map<String, dynamic>)? onResponse;
  void Function()? onDispose;

  @override
  Future<Map<String, dynamic>> load(Map<String, dynamic> arguments) async {
    await onLoad?.call(arguments);
    return const {
      'sources': {
        'kw': {
          'actions': ['musicUrl'],
          'qualitys': ['128k'],
        },
      },
    };
  }

  @override
  Future<Map<String, dynamic>> resolve(Map<String, dynamic> arguments) async =>
      onResolve!(arguments);

  @override
  Future<void> httpResponse(Map<String, dynamic> arguments) async {
    onResponse?.call(arguments);
  }

  @override
  Future<void> dispose() async {
    onDispose?.call();
  }
}
