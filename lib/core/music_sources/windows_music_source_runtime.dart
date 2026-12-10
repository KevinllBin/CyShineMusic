import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:flutter_qjs_next/flutter_qjs.dart';
import 'package:pointycastle/asn1/asn1_parser.dart';
import 'package:pointycastle/asn1/primitives/asn1_bit_string.dart';
import 'package:pointycastle/asn1/primitives/asn1_integer.dart';
import 'package:pointycastle/asn1/primitives/asn1_sequence.dart';

import '../sdk/internal/crypto_util.dart';

/// Windows JS runtime host for LX-compatible custom music source scripts.
///
/// Android runs the same preload in QuickJS through the native plugin. Windows
/// uses the embedded QuickJS FFI runtime so the app does not depend on Node.js
/// being installed on the user's machine.
class WindowsMusicSourceRuntime {
  WindowsMusicSourceRuntime({
    required Future<void> Function(String method, Map<String, dynamic> args)
    onEvent,
  }) : _onEvent = onEvent;

  final Future<void> Function(String method, Map<String, dynamic> args)
  _onEvent;

  JavascriptRuntime? _js;
  JSInvokable? _handleFunction;
  final Map<int, Timer> _timers = {};
  final Map<String, Completer<Map<String, dynamic>>> _pendingResolves = {};
  Completer<Map<String, dynamic>>? _pendingLoad;
  int _requestCounter = 0;

  Future<Map<String, dynamic>> load(Map<String, dynamic> arguments) async {
    await dispose();
    final preload = await rootBundle.loadString('assets/music_source_preload.js');
    final js = getJavascriptRuntime(
      // flutter_qjs_next defaults to 256 KiB on Windows, which is too small for
      // obfuscated music source scripts. Paired with /STACK:8388608 in
      // windows/runner/CMakeLists.txt so QuickJS still catches infinite
      // recursion before hitting an OS stack overflow.
      stackSize: 4 * 1024 * 1024,
      timeout: 15000,
      memoryLimit: 64 * 1024 * 1024,
    );
    _js = js;
    final loadCompleter = Completer<Map<String, dynamic>>();
    _pendingLoad = loadCompleter;

    try {
      _installNativeFunctions(js);
      _evaluate(js, preload, 'music_source_preload.js');

      final metadata = {
        'id': '${arguments['id'] ?? ''}',
        'name': '${arguments['name'] ?? ''}',
        'description': '${arguments['description'] ?? ''}',
        'author': '${arguments['author'] ?? ''}',
        'homepage': '${arguments['homepage'] ?? ''}',
        'version': '${arguments['version'] ?? ''}',
        'sourceKey': '${arguments['sourceKey'] ?? ''}',
        'rawScript': '${arguments['script'] ?? ''}',
      };
      _evaluate(
        js,
        'music_source_setup(${jsonEncode(jsonEncode(metadata))});',
        'music_source_setup',
      );
      _evaluate(js, '${arguments['script'] ?? ''}', 'music_source.js');
      _handleFunction = _asFunction(
        js.evaluate('globalThis.__music_source_handle__'),
      );
    } catch (error) {
      final pending = _pendingLoad;
      _pendingLoad = null;
      pending?.completeError(
        PlatformException(code: 'INIT_FAILED', message: '$error'),
      );
    }

    return loadCompleter.future;
  }

  Future<Map<String, dynamic>> resolve(Map<String, dynamic> arguments) async {
    final handle = _handleFunction;
    if (_js == null || handle == null) {
      throw PlatformException(
        code: 'NO_SOURCE',
        message: '请先导入并启用音源',
      );
    }
    final requestId =
        'win_${++_requestCounter}_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingResolves[requestId] = completer;
    final payload = Map<String, dynamic>.from(arguments)
      ..['requestId'] = requestId;
    try {
      handle.invoke(['resolve', jsonEncode(payload)]);
    } catch (error) {
      _pendingResolves.remove(requestId);
      completer.completeError(
        PlatformException(code: 'RESOLVE_FAILED', message: '$error'),
      );
    }
    return completer.future;
  }

  Future<void> httpResponse(Map<String, dynamic> arguments) async {
    _invokeHandle('httpResponse', arguments);
  }

  Future<void> dispose() async {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _handleFunction?.free();
    _handleFunction = null;
    final pendingLoad = _pendingLoad;
    _pendingLoad = null;
    if (pendingLoad != null && !pendingLoad.isCompleted) {
      pendingLoad.completeError(
        PlatformException(code: 'DISPOSED', message: '音源运行时已关闭'),
      );
    }
    final resolves = Map<String, Completer<Map<String, dynamic>>>.of(
      _pendingResolves,
    );
    _pendingResolves.clear();
    for (final completer in resolves.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          PlatformException(code: 'DISPOSED', message: '音源运行时已关闭'),
        );
      }
    }
    final js = _js;
    _js = null;
    js?.dispose();
  }

  void _installNativeFunctions(JavascriptRuntime js) {
    final setterResult = js.evaluate(
      '(key, value) => { globalThis[key] = value; }',
    );
    final setter = _asFunction(setterResult);
    try {
      setter.invoke([
        '__music_source_native_call__',
        (dynamic action, dynamic data) {
          final actionName = '$action';
          // Keep the callback synchronous so QuickJS can drain Promise jobs
          // after an HTTP response is delivered.
          Map<String, dynamic> payload;
          try {
            final decoded = jsonDecode('$data');
            payload = decoded is Map
                ? Map<String, dynamic>.from(decoded)
                : <String, dynamic>{};
          } catch (_) {
            payload = <String, dynamic>{};
          }
          if (actionName == 'init') {
            _completeLoad(payload);
          } else if (actionName == 'resolveResult') {
            _completeResolve(payload);
          } else {
            unawaited(_onEvent(actionName, payload));
          }
          return null;
        },
      ]);
      setter.invoke(['__music_source_md5__', (dynamic value) => _md5('$value')]);
      setter.invoke([
        '__music_source_bytes_to_b64__',
        (dynamic value) => _bytesToBase64('$value'),
      ]);
      setter.invoke([
        '__music_source_b64_to_bytes__',
        (dynamic value) => _base64ToBytes('$value'),
      ]);
      setter.invoke([
        '__music_source_aes_encrypt__',
        (dynamic data, dynamic key, dynamic iv, dynamic mode) =>
            _aesEncrypt('$data', '$key', '$iv', '$mode'),
      ]);
      setter.invoke([
        '__music_source_rsa_encrypt__',
        (dynamic data, dynamic key, dynamic padding) =>
            _rsaEncrypt('$data', '$key', '$padding'),
      ]);
      setter.invoke([
        '__music_source_set_timeout__',
        (dynamic id, dynamic delay) {
          final timerId = int.tryParse('$id') ?? 0;
          final milliseconds = max(0, min(int.tryParse('$delay') ?? 0, 60000));
          _timers[timerId] = Timer(
            Duration(milliseconds: milliseconds),
            () {
              _timers.remove(timerId);
              _invokeHandle('timeout', timerId);
            },
          );
          return null;
        },
      ]);
      setter.invoke([
        '__music_source_clear_timeout__',
        (dynamic id) => _timers.remove(int.tryParse('$id') ?? 0)?.cancel(),
      ]);
    } finally {
      setter.free();
    }
  }

  void _invokeHandle(String action, dynamic payload) {
    final handle = _handleFunction;
    if (handle == null) return;
    try {
      handle.invoke([action, payload is String ? payload : jsonEncode(payload)]);
      _js?.executePendingJobs();
    } catch (error) {
      unawaited(
        _onEvent('log', {
          'level': 'error',
          'message': '[windows-qjs] $error',
        }),
      );
    }
  }

  void _completeLoad(Map<String, dynamic> payload) {
    final completer = _pendingLoad;
    _pendingLoad = null;
    if (completer == null || completer.isCompleted) return;
    if (payload['status'] == true) {
      final info = payload['info'] is Map
          ? Map<String, dynamic>.from(payload['info'] as Map)
          : <String, dynamic>{};
      completer.complete(info);
    } else {
      completer.completeError(
        PlatformException(
          code: 'INIT_FAILED',
          message: '${payload['error'] ?? '音源初始化失败'}',
        ),
      );
    }
  }

  void _completeResolve(Map<String, dynamic> payload) {
    final requestId = '${payload['requestId'] ?? ''}';
    final completer = _pendingResolves.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    if (payload['status'] == true) {
      completer.complete({
        'url': payload['url'] ?? '',
        if (payload['fileName'] != null) 'fileName': payload['fileName'],
      });
    } else {
      completer.completeError(
        PlatformException(
          code: 'RESOLVE_FAILED',
          message: '${payload['error'] ?? '音源解析失败'}',
        ),
      );
    }
  }

  void _evaluate(JavascriptRuntime js, String code, String sourceUrl) {
    final result = js.evaluate(code, sourceUrl: sourceUrl);
    if (result.isError) throw StateError(result.stringResult);
  }

  JSInvokable _asFunction(JsEvalResult result) {
    if (result.isError || result.rawResult is! JSInvokable) {
      throw StateError(result.stringResult);
    }
    return result.rawResult as JSInvokable;
  }

  static String _md5(String value) =>
      crypto.md5.convert(utf8.encode(value)).toString();

  static String _bytesToBase64(String jsonBytes) {
    final values = jsonDecode(jsonBytes);
    if (values is! List) throw const FormatException('Invalid byte array');
    return base64Encode(
      values.map((value) => (value as num).toInt() & 0xff).toList(),
    );
  }

  static String _base64ToBytes(String value) =>
      jsonEncode(base64Decode(value).toList(growable: false));

  static String _aesEncrypt(
    String dataBase64,
    String keyBase64,
    String ivBase64,
    String mode,
  ) {
    final data = Uint8List.fromList(base64Decode(dataBase64));
    final key = Uint8List.fromList(base64Decode(keyBase64));
    final sourceIv = base64Decode(ivBase64);
    final iv = Uint8List(16);
    iv.setRange(0, min(sourceIv.length, iv.length), sourceIv);
    final encrypted = mode.toLowerCase().contains('cbc')
        ? CryptoUtil.aesEncryptCbcPkcs7(data, key, iv)
        : CryptoUtil.aesEncryptEcbPkcs7(data, key);
    return base64Encode(encrypted);
  }

  static String _rsaEncrypt(String dataBase64, String publicKey, String padding) {
    if (!padding.toUpperCase().contains('NO')) {
      throw UnsupportedError('Windows QuickJS RSA only supports no padding');
    }
    final normalized = publicKey
        .replaceAll('-----BEGIN PUBLIC KEY-----', '')
        .replaceAll('-----END PUBLIC KEY-----', '')
        .replaceAll(RegExp(r'\s'), '');
    final outer = ASN1Parser(Uint8List.fromList(base64Decode(normalized)))
        .nextObject() as ASN1Sequence;
    final bitString = outer.elements!.last as ASN1BitString;
    final innerBytes = Uint8List.fromList(bitString.stringValues!.sublist(1));
    final rsa = ASN1Parser(innerBytes).nextObject() as ASN1Sequence;
    final modulus = (rsa.elements![0] as ASN1Integer).integer!;
    final exponent = (rsa.elements![1] as ASN1Integer).integer!;
    final encrypted = CryptoUtil.rsaNoPadding(
      Uint8List.fromList(base64Decode(dataBase64)),
      modulus,
      exponent,
    );
    return base64Encode(encrypted);
  }
}
