import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show IntPtr, sizeOf;
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_qjs_next/flutter_qjs.dart';
import 'package:pointycastle/asn1/asn1_parser.dart';
import 'package:pointycastle/asn1/primitives/asn1_bit_string.dart';
import 'package:pointycastle/asn1/primitives/asn1_integer.dart';
import 'package:pointycastle/asn1/primitives/asn1_sequence.dart';

import '../sdk/internal/crypto_util.dart';

/// Returns a QuickJS C-stack limit that stays safely below the worker thread's
/// OS stack so JS recursion throws a catchable `InternalError: stack overflow`
/// instead of hitting the thread guard page with `SIGSEGV`.
///
/// On Android and POSIX targets, Dart VM worker isolates (`DartWorker`) run on
/// `OSThread::GetMaxStackSize()` (`128 * kWordSize * KB`: 1 MiB on 64-bit,
/// 512 KiB on 32-bit), whereas `flutter_qjs_next` defaults to a 1 MiB JS stack
/// on non-Windows platforms — leaving no room for Dart/FFI frames or OS guard
/// pages. On Windows, `flutter_tester` also uses a 1 MiB stack while the app
/// runner (`windows/runner/CMakeLists.txt`) reserves an 8 MiB stack.
int quickJsWorkerStackSize() {
  const isFlutterTest = bool.fromEnvironment('FLUTTER_TEST');
  if (Platform.isWindows &&
      !isFlutterTest &&
      Platform.environment['FLUTTER_TEST'] != 'true') {
    return 4 * 1024 * 1024;
  }
  return sizeOf<IntPtr>() >= 8 ? 384 * 1024 : 192 * 1024;
}

void runQuickJsMusicSourceWorker(Map<String, dynamic> message) {
  final hostPort = message['hostPort'] as SendPort;
  final commands = ReceivePort();
  final preload = '${message['preload'] ?? ''}';
  final worker = _QuickJsMusicSourceWorker(
    preload: preload,
    sendEvent: (method, args) {
      try {
        hostPort.send(<String, dynamic>{
          'type': 'event',
          'method': method,
          'args': args,
        });
      } catch (_) {
        // The owner can close the port while a network request is finishing.
      }
    },
    sendResponse: (response) {
      try {
        hostPort.send(response);
      } catch (_) {
        // The owner can close the port while a command is finishing.
      }
    },
  );
  hostPort.send(commands.sendPort);

  Future<void> tail = Future<void>.value();
  commands.listen((raw) {
    if (raw is! Map) return;
    final command = Map<String, dynamic>.from(raw);
    // HTTP responses and disposal must be able to reach a pending resolve.
    // A resolve waits for its JS Promise, so putting these messages behind the
    // serialized command tail would deadlock the worker.
    final operation = '${command['operation'] ?? ''}';
    if (operation == 'httpResponse' || operation == 'dispose') {
      unawaited(worker.handle(command));
    } else {
      tail = tail.then((_) => worker.handle(command));
    }
  });
}

class _QuickJsMusicSourceWorker {
  _QuickJsMusicSourceWorker({
    required this.preload,
    required this.sendEvent,
    required this.sendResponse,
  });

  final String preload;
  final void Function(String method, Map<String, dynamic> args) sendEvent;
  final void Function(Map<String, dynamic> response) sendResponse;

  JavascriptRuntime? _js;
  JSInvokable? _handleFunction;
  final Map<int, Timer> _timers = {};
  final Map<String, Completer<Map<String, dynamic>>> _pendingResolves = {};
  Completer<Map<String, dynamic>>? _pendingLoad;
  int _requestCounter = 0;

  Future<void> handle(Map<String, dynamic> command) async {
    final id = command['id'];
    try {
      final operation = '${command['operation'] ?? ''}';
      final rawArguments = command['arguments'];
      final arguments = rawArguments is Map
          ? Map<String, dynamic>.from(rawArguments)
          : <String, dynamic>{};
      dynamic value;
      switch (operation) {
        case 'load':
          value = await load(arguments);
          break;
        case 'resolve':
          value = await resolve(arguments);
          break;
        case 'httpResponse':
          httpResponse(arguments);
          break;
        case 'dispose':
          await dispose();
          break;
        default:
          throw StateError('未知的音源运行时操作：$operation');
      }
      _sendResponse(id, value: value);
    } catch (error) {
      _sendResponse(id, error: _errorPayload(error));
    }
  }

  Future<Map<String, dynamic>> load(Map<String, dynamic> arguments) async {
    await dispose();
    final js = getJavascriptRuntime(
      stackSize: quickJsWorkerStackSize(),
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
      _pendingLoad = null;
      await dispose();
      throw PlatformException(code: 'INIT_FAILED', message: '$error');
    }

    return loadCompleter.future;
  }

  Future<Map<String, dynamic>> resolve(Map<String, dynamic> arguments) async {
    final handle = _handleFunction;
    if (_js == null || handle == null) {
      throw PlatformException(code: 'NO_SOURCE', message: '请先导入并启用音源');
    }
    final requestId =
        'qjs_${++_requestCounter}_${DateTime.now().microsecondsSinceEpoch}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingResolves[requestId] = completer;
    final payload = Map<String, dynamic>.from(arguments)
      ..['requestId'] = requestId;
    try {
      handle.invoke(['resolve', jsonEncode(payload)]);
      // JSInvokable.invoke does not drain Promise jobs itself. Resolve handlers
      // commonly return Promise.resolve(...) even when no network is needed.
      _js?.executePendingJobs();
    } catch (error) {
      _pendingResolves.remove(requestId);
      if (!completer.isCompleted) {
        completer.completeError(
          PlatformException(code: 'RESOLVE_FAILED', message: '$error'),
        );
      }
    }
    return completer.future;
  }

  void httpResponse(Map<String, dynamic> arguments) {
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
            sendEvent(actionName, payload);
          }
          return null;
        },
      ]);
      setter.invoke([
        '__music_source_md5__',
        (dynamic value) => CryptoUtil.md5Hex('$value'),
      ]);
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
          final timerId = (id as num).toInt();
          final milliseconds = (delay as num).toInt().clamp(0, 60000);
          _timers[timerId] = Timer(Duration(milliseconds: milliseconds), () {
            _timers.remove(timerId);
            _invokeHandle('timeout', timerId);
          });
          return null;
        },
      ]);
      setter.invoke([
        '__music_source_clear_timeout__',
        (dynamic id) => _timers.remove((id as num).toInt())?.cancel(),
      ]);
    } finally {
      setter.free();
    }
  }

  void _invokeHandle(String action, dynamic payload) {
    final handle = _handleFunction;
    if (handle == null) return;
    try {
      handle.invoke([
        action,
        payload is String ? payload : jsonEncode(payload),
      ]);
      _js?.executePendingJobs();
    } catch (error) {
      sendEvent('log', {'level': 'error', 'message': '[quickjs] $error'});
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
    // Initialization reports through lx.send. Don't marshal an arbitrary
    // script's final expression (possibly a function or Promise) into Dart.
    final result = js.evaluate('$code\n;void 0;', sourceUrl: sourceUrl);
    if (result.isError) throw StateError(result.stringResult);
  }

  JSInvokable _asFunction(JsEvalResult result) {
    if (result.isError || result.rawResult is! JSInvokable) {
      throw StateError(result.stringResult);
    }
    return result.rawResult as JSInvokable;
  }

  void _sendResponse(dynamic id, {dynamic value, Map<String, dynamic>? error}) {
    final response = <String, dynamic>{
      'type': 'response',
      'id': id,
      'ok': error == null,
    };
    if (error == null) {
      response['value'] = value;
    } else {
      response['error'] = error;
    }
    sendResponse(response);
  }

  Map<String, dynamic> _errorPayload(Object error) {
    if (error is PlatformException) {
      return {'code': error.code, 'message': error.message ?? error.toString()};
    }
    return {'code': 'RUNTIME_FAILED', 'message': '$error'};
  }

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

  static String _rsaEncrypt(
    String dataBase64,
    String publicKey,
    String padding,
  ) {
    if (!padding.toUpperCase().contains('NO')) {
      throw UnsupportedError('QuickJS RSA only supports no padding');
    }
    final normalized = publicKey
        .replaceAll('-----BEGIN PUBLIC KEY-----', '')
        .replaceAll('-----END PUBLIC KEY-----', '')
        .replaceAll(RegExp(r'\s'), '');
    final outer =
        ASN1Parser(Uint8List.fromList(base64Decode(normalized))).nextObject()
            as ASN1Sequence;
    final bitString = outer.elements!.last as ASN1BitString;
    // PointyCastle already removes the unused-bit count from the BIT STRING.
    final innerBytes = Uint8List.fromList(bitString.stringValues!);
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
