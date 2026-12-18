import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import '../sdk/internal/builders.dart';
import '../services/app_logger.dart';
import 'music_source_metadata_parser.dart';
import 'music_source_models.dart';
import 'music_source_updates.dart';
import 'quickjs_music_source_runtime.dart';

// Keep the existing mobile and desktop timeouts for source fallback.
final _musicSourceResolveTimeout = Duration(
  seconds: Platform.isWindows ? 8 : 6,
);

class MusicSourceRuntimeException implements Exception {
  const MusicSourceRuntimeException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MusicSourceRuntime {
  MusicSourceRuntime(
    this._dio, {
    QuickJsMusicSourceRuntime? engine,
    void Function(MusicSourceUpdateNotice)? onUpdate,
  }) : _engine = engine ?? QuickJsMusicSourceRuntime(),
       _onUpdate = onUpdate {
    _engine.onEvent = _handleEvent;
  }

  final Dio _dio;
  final QuickJsMusicSourceRuntime _engine;
  final void Function(MusicSourceUpdateNotice)? _onUpdate;
  final Map<String, CancelToken> _httpRequests = {};
  Future<void> _operationTail = Future<void>.value();
  String? _loadedSourceKey;
  Completer<void>? _updateCheckIdle;
  Timer? _updateCheckIdleTimer;

  Future<void> checkForUpdates(MusicSourceRecord record, String script) {
    return _runSerialized(() async {
      final idle = Completer<void>();
      _updateCheckIdle = idle;
      try {
        await _load(record, script);
        _scheduleUpdateCheckIdle();
        await idle.future.timeout(const Duration(seconds: 20));
      } on TimeoutException {
        throw const MusicSourceRuntimeException('音源更新检查超时，请稍后重试');
      } finally {
        _updateCheckIdleTimer?.cancel();
        _updateCheckIdleTimer = null;
        _updateCheckIdle = null;
        await _disposeRuntime();
      }
    });
  }

  void _scheduleUpdateCheckIdle() {
    final idle = _updateCheckIdle;
    if (idle == null || idle.isCompleted) return;
    _updateCheckIdleTimer?.cancel();
    if (_httpRequests.isNotEmpty) return;
    // An initialized script can still be awaiting its update HTTP response.
    // Give its Promise callbacks time to deliver updateAlert before disposal.
    _updateCheckIdleTimer = Timer(const Duration(milliseconds: 250), () {
      if (_httpRequests.isEmpty && !idle.isCompleted) idle.complete();
    });
  }

  Future<Map<MusicSource, List<Quality>>> load(
    MusicSourceRecord record,
    String script,
  ) {
    return _runSerialized(() => _load(record, script));
  }

  Future<MusicUrl> resolveWithSource({
    required MusicSourceRecord record,
    required String script,
    required MusicInfo music,
    required Quality quality,
  }) {
    return _runSerialized(() async {
      final sourceKey = _sourceKey(record);
      if (_loadedSourceKey != sourceKey) {
        await _load(record, script);
      }
      return _resolve(music: music, quality: quality);
    });
  }

  Future<Map<MusicSource, List<Quality>>> _load(
    MusicSourceRecord record,
    String script,
  ) async {
    if (script.isEmpty ||
        utf8.encode(script).length > kMaxMusicSourceScriptBytes) {
      throw const MusicSourceRuntimeException('音源脚本为空或超过 2 MB');
    }
    _cancelHttpRequests('music source switched');
    _loadedSourceKey = null;
    try {
      final loadPayload = {
        'id': record.id,
        'name': record.name,
        'description': record.description,
        'author': record.author,
        'homepage': record.homepage,
        'version': record.version,
        'sourceKey': record.runtimeKey,
        'script': script,
      };
      final result = await _engine
          .load(loadPayload)
          .timeout(const Duration(seconds: 12));
      final capabilities = MusicSourceRecord.parseRuntimeCapabilities(result);
      _loadedSourceKey = _sourceKey(record);
      return capabilities;
    } on TimeoutException {
      await _disposeRuntime();
      throw const MusicSourceRuntimeException('音源初始化超时');
    } on PlatformException catch (error) {
      _loadedSourceKey = null;
      throw MusicSourceRuntimeException(error.message ?? '音源初始化失败');
    }
  }

  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
  }) {
    return _runSerialized(() => _resolve(music: music, quality: quality));
  }

  Future<MusicUrl> _resolve({
    required MusicInfo music,
    required Quality quality,
  }) async {
    try {
      final resolvePayload = {
        'source': music.source.code,
        'quality': quality.code,
        'musicInfo': toOldMusicInfoJson(music, quality: quality),
      };
      final result = await _engine
          .resolve(resolvePayload)
          .timeout(_musicSourceResolveTimeout);
      if ((result['url'] as String? ?? '').trim().isEmpty) {
        throw const MusicSourceRuntimeException('音源没有返回播放地址');
      }
      return MusicUrl(
        url: (result['url'] as String).trim(),
        type: quality,
        fileName: normalizeResolvedFileName(result['fileName']),
      );
    } on TimeoutException {
      // The Dart timeout does not cancel the native QuickJS request by itself.
      // Dispose the runtime so a slow script cannot hold the next fallback
      // attempt behind its still-running HTTP request.
      await _disposeRuntime();
      throw const MusicSourceRuntimeException('音源解析超时');
    } on PlatformException catch (error) {
      throw MusicSourceRuntimeException(error.message ?? '音源解析失败');
    }
  }

  Future<void> disposeRuntime() {
    return _runSerialized(_disposeRuntime);
  }

  Future<void> _disposeRuntime() async {
    _cancelHttpRequests('music source runtime disposed');
    _loadedSourceKey = null;
    await _engine.dispose();
  }

  Future<T> _runSerialized<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    _operationTail = _operationTail.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  String _sourceKey(MusicSourceRecord record) => record.runtimeKey;

  void _cancelHttpRequests(String reason) {
    for (final token in _httpRequests.values) {
      token.cancel(reason);
    }
    _httpRequests.clear();
  }

  void _handleEvent(String type, Map<String, dynamic> event) {
    switch (type) {
      case 'httpRequest':
        unawaited(_handleHttpRequest(event));
        _scheduleUpdateCheckIdle();
      case 'httpCancel':
        _httpRequests.remove(event['requestId'])?.cancel('script canceled');
        _scheduleUpdateCheckIdle();
      case 'updateAlert':
        final notice = MusicSourceUpdateNotice.fromEvent(event);
        if (notice != null) _onUpdate?.call(notice);
        _scheduleUpdateCheckIdle();
      case 'log':
        final level = event['level']?.toString() ?? 'log';
        final message = event['message']?.toString() ?? '';
        unawaited(AppLogger.write('music-source', '[$level] $message'));
    }
  }

  Future<void> _handleHttpRequest(Map<String, dynamic> event) async {
    final requestId = event['requestId']?.toString() ?? '';
    final rawUrl = event['url']?.toString() ?? '';
    if (requestId.isEmpty) return;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      await _respondHttp(requestId, error: '仅允许 HTTP/HTTPS 请求');
      return;
    }
    final options = event['options'] is Map
        ? Map<String, dynamic>.from(event['options'] as Map)
        : <String, dynamic>{};
    final token = CancelToken();
    _httpRequests[requestId] = token;
    try {
      final binary = options['binary'] == true;
      final timeoutMs = _boundedTimeout(options['timeout']);
      final headers = _headers(options['headers']);
      if (options['form'] is Map && !_hasContentType(headers)) {
        headers['Content-Type'] = 'application/x-www-form-urlencoded';
      }
      final response = await _dio.request<dynamic>(
        rawUrl,
        data: _requestBody(options),
        cancelToken: token,
        options: Options(
          method: options['method']?.toString().toUpperCase() ?? 'GET',
          headers: headers,
          responseType: binary ? ResponseType.bytes : ResponseType.plain,
          sendTimeout: Duration(milliseconds: timeoutMs),
          receiveTimeout: Duration(milliseconds: timeoutMs),
          validateStatus: (_) => true,
        ),
      );
      if (token.isCancelled) return;
      final body = binary
          ? base64Encode(List<int>.from(response.data as List))
          : _decodeTextBody(response.data?.toString() ?? '');
      await _respondHttp(
        requestId,
        response: {
          'statusCode': response.statusCode ?? 0,
          'statusMessage': response.statusMessage ?? '',
          'headers': response.headers.map.map(
            (key, value) => MapEntry(key, value.join(', ')),
          ),
          'body': body,
          'binary': binary,
          'url': response.realUri.toString(),
          'ok':
              (response.statusCode ?? 0) >= 200 &&
              (response.statusCode ?? 0) < 300,
        },
      );
    } on DioException catch (error) {
      if (!token.isCancelled && !CancelToken.isCancel(error)) {
        await _respondHttp(requestId, error: error.message ?? '网络请求失败');
      }
    } catch (error) {
      if (!token.isCancelled) {
        await _respondHttp(requestId, error: error.toString());
      }
    } finally {
      // A newly loaded script starts numbering HTTP requests at 1 again.
      if (identical(_httpRequests[requestId], token)) {
        _httpRequests.remove(requestId);
        _scheduleUpdateCheckIdle();
      }
    }
  }

  Future<void> _respondHttp(
    String requestId, {
    Map<String, dynamic>? response,
    String? error,
  }) async {
    final payload = {
      'requestId': requestId,
      'response': response,
      'error': error,
    };
    await _engine.httpResponse(payload);
  }

  Object? _requestBody(Map<String, dynamic> options) {
    final bodyBase64 = options['bodyBase64'];
    if (bodyBase64 is String && bodyBase64.isNotEmpty) {
      return base64Decode(bodyBase64);
    }
    if (options['body'] != null) return options['body'];
    final form = options['form'];
    if (form is Map) {
      return form.entries
          .map(
            (entry) =>
                '${Uri.encodeQueryComponent(entry.key.toString())}='
                '${Uri.encodeQueryComponent(entry.value.toString())}',
          )
          .join('&');
    }
    final formData = options['formData'];
    if (formData is Map) {
      return FormData.fromMap(Map<String, dynamic>.from(formData));
    }
    return null;
  }

  Map<String, String> _headers(Object? raw) {
    final result = <String, String>{};
    if (raw is Map) {
      raw.forEach((key, value) => result[key.toString()] = value.toString());
    }
    return result;
  }

  bool _hasContentType(Map<String, String> headers) =>
      headers.keys.any((key) => key.toLowerCase() == 'content-type');

  int _boundedTimeout(Object? raw) {
    final value = raw is num ? raw.toInt() : 15000;
    return value.clamp(1000, 60000);
  }

  Object _decodeTextBody(String body) {
    if (body.length > 4 * 1024 * 1024) {
      throw const MusicSourceRuntimeException('音源网络响应超过 4 MB');
    }
    try {
      return jsonDecode(body) as Object;
    } catch (_) {
      return body;
    }
  }
}

MusicSourceRuntime _createMusicSourceRuntime(Ref ref) {
  final updates = ref.read(musicSourceUpdatesProvider.notifier);
  final runtime = MusicSourceRuntime(
    ref.watch(apiClientProvider),
    onUpdate: updates.receive,
  );
  ref.onDispose(() => unawaited(runtime.disposeRuntime()));
  return runtime;
}

// Update checks may load and dispose a different script while playback resolves.
final musicSourceRuntimeProvider = Provider<MusicSourceRuntime>(
  _createMusicSourceRuntime,
);
final musicSourceUpdateRuntimeProvider = Provider<MusicSourceRuntime>(
  _createMusicSourceRuntime,
);
