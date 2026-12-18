import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart';

import 'quickjs_music_source_worker.dart';

/// QuickJS host for LX-compatible custom music source scripts.
///
/// QuickJS is synchronous at its FFI boundary. Keeping it on the Flutter
/// isolate would block frames. Each instance owns a worker isolate and
/// forwards network I/O to the main isolate.
class QuickJsMusicSourceRuntime {
  late final void Function(String method, Map<String, dynamic> args) onEvent;

  Isolate? _isolate;
  ReceivePort? _receivePort;
  ReceivePort? _errorPort;
  SendPort? _workerPort;
  Future<void>? _startFuture;
  Future<String>? _preloadFuture;
  int _commandCounter = 0;
  final Map<int, Completer<dynamic>> _pendingCommands = {};

  Future<Map<String, dynamic>> load(Map<String, dynamic> arguments) async {
    await _ensureWorker();
    final result = await _sendCommand('load', arguments);
    if (result is! Map) {
      throw PlatformException(code: 'INIT_FAILED', message: '音源没有返回初始化信息');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> resolve(Map<String, dynamic> arguments) async {
    await _ensureWorker();
    final result = await _sendCommand('resolve', arguments);
    if (result is! Map) {
      throw PlatformException(code: 'RESOLVE_FAILED', message: '音源解析没有返回结果');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<void> httpResponse(Map<String, dynamic> arguments) async {
    if (_workerPort == null) return;
    await _sendCommand('httpResponse', arguments);
  }

  Future<void> dispose() async {
    final start = _startFuture;
    if (_workerPort == null && start != null) {
      try {
        await start;
      } catch (_) {
        return;
      }
    }
    if (_workerPort == null) return;
    try {
      await _sendCommand('dispose');
    } finally {
      _stopWorker();
    }
  }

  Future<void> _ensureWorker() {
    if (_workerPort != null) return Future<void>.value();
    final running = _startFuture;
    if (running != null) return running;
    late Future<void> start;
    start = _startWorker().whenComplete(() {
      if (identical(_startFuture, start)) _startFuture = null;
    });
    _startFuture = start;
    return start;
  }

  Future<void> _startWorker() async {
    final preload = await (_preloadFuture ??= rootBundle.loadString(
      'assets/music_source_preload.js',
    ));
    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final ready = Completer<SendPort>();
    _receivePort = receivePort;
    _errorPort = errorPort;

    receivePort.listen((message) {
      if (!ready.isCompleted && message is SendPort) {
        _workerPort = message;
        ready.complete(message);
        return;
      }
      _handleWorkerMessage(message);
    });
    errorPort.listen((message) {
      final error = StateError('音源运行时已停止：$message');
      if (!ready.isCompleted) ready.completeError(error);
      _failWorker(error);
    });

    try {
      final isolate = await Isolate.spawn(
        runQuickJsMusicSourceWorker,
        <String, dynamic>{'hostPort': receivePort.sendPort, 'preload': preload},
        onError: errorPort.sendPort,
        errorsAreFatal: true,
      );
      _isolate = isolate;
      await ready.future.timeout(const Duration(seconds: 5));
    } catch (_) {
      _stopWorker();
      rethrow;
    }
  }

  Future<dynamic> _sendCommand(
    String operation, [
    Map<String, dynamic> arguments = const <String, dynamic>{},
  ]) {
    final port = _workerPort;
    if (port == null) {
      return Future<dynamic>.error(
        PlatformException(code: 'DISPOSED', message: '音源运行时已关闭'),
      );
    }
    final id = ++_commandCounter;
    final completer = Completer<dynamic>();
    _pendingCommands[id] = completer;
    try {
      port.send(<String, dynamic>{
        'type': 'command',
        'id': id,
        'operation': operation,
        'arguments': arguments,
      });
    } catch (error, stackTrace) {
      _pendingCommands.remove(id);
      completer.completeError(error, stackTrace);
    }
    return completer.future;
  }

  void _handleWorkerMessage(dynamic raw) {
    if (raw is! Map) return;
    final message = Map<String, dynamic>.from(raw);
    if (message['type'] == 'event') {
      final args = message['args'];
      if (args is Map) {
        onEvent('${message['method'] ?? ''}', Map<String, dynamic>.from(args));
      }
      return;
    }
    if (message['type'] != 'response') return;
    final id = message['id'];
    if (id is! int) return;
    final completer = _pendingCommands.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (message['ok'] == true) {
      completer.complete(message['value']);
      return;
    }
    final error = message['error'];
    final code = error is Map
        ? '${error['code'] ?? 'RUNTIME_FAILED'}'
        : 'RUNTIME_FAILED';
    final text = error is Map ? '${error['message'] ?? '音源运行时失败'}' : '$error';
    completer.completeError(PlatformException(code: code, message: text));
  }

  void _failWorker(Object error) {
    final failure = PlatformException(
      code: 'WORKER_STOPPED',
      message: '$error',
    );
    final pending = List<Completer<dynamic>>.of(_pendingCommands.values);
    _pendingCommands.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(failure);
    }
    _stopWorker();
  }

  void _stopWorker() {
    final isolate = _isolate;
    final errorPort = _errorPort;
    _isolate = null;
    _workerPort = null;
    _receivePort?.close();
    _errorPort?.close();
    _receivePort = null;
    _errorPort = null;
    if (isolate != null) {
      if (errorPort != null) isolate.removeErrorListener(errorPort.sendPort);
      isolate.kill(priority: Isolate.immediate);
    }
  }
}
