import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _CreateUrl =
    Uint32 Function(
      Pointer<Utf16>,
      Uint32,
      Uint32,
      Pointer<Void>,
      Pointer<Void>,
    );

/// BASS blocks until it has identified the codec. The HTTP producer can be on
/// the UI isolate, so even a loopback open must happen on a different thread.
class WindowsNetworkStream {
  WindowsNetworkStream(this.libraryPath, DynamicLibrary lib)
    : _cancel = lib
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('BASS_StreamCancel'),
      _position = lib
          .lookupFunction<
            Uint64 Function(Uint32, Uint32),
            int Function(int, int)
          >('BASS_StreamGetFilePosition'),
      _device = lib.lookupFunction<Uint32 Function(), int Function()>(
        'BASS_GetDevice',
      );

  final String libraryPath;
  final int Function(Pointer<Void>) _cancel;
  final int Function(int, int) _position;
  final int Function() _device;
  void Function()? _abort;
  static int _serial = 0;

  Future<int> open(Uri source, Map<String, String> headers) async {
    final request = StringBuffer(source);
    for (final entry in headers.entries) {
      if (entry.key.contains(RegExp(r'[\r\n:]')) ||
          entry.value.contains(RegExp(r'[\r\n]'))) {
        throw const FormatException('Invalid audio header');
      }
      request.write('\r\n${entry.key}: ${entry.value}');
    }
    if (headers.isNotEmpty) request.write('\r\n');
    final token = ++_serial;
    Timer? retry;
    void abort() {
      // A switch can happen between isolate spawn and BASS registering the
      // request. Keep signalling just that token until the native call exits.
      if (_cancel(Pointer.fromAddress(token)) != 0) return;
      retry = Timer.periodic(const Duration(milliseconds: 25), (timer) {
        if (_cancel(Pointer.fromAddress(token)) != 0) timer.cancel();
      });
    }

    _abort = abort;
    try {
      // Coalesce a synchronous burst before spinning up any native opens.
      await Future<void>.delayed(Duration.zero);
      if (!identical(_abort, abort)) return 0;
      return await _openInBackground(
        libraryPath,
        _device(),
        request.toString(),
        token,
      );
    } finally {
      retry?.cancel();
      if (identical(_abort, abort)) _abort = null;
    }
  }

  void cancel() {
    _abort?.call();
    _abort = null;
  }

  Duration buffered(int handle, Duration? duration, Duration position) {
    if (duration == null) return position;
    final size = _position(handle, 2); // BASS_FILEPOS_END
    final received = _position(handle, 1); // BASS_FILEPOS_DOWNLOAD
    if (size <= 0 || received < 0) return position;
    final us = (duration.inMicroseconds * received.clamp(0, size)) ~/ size;
    final result = Duration(microseconds: us);
    return result > position ? result : position;
  }
}

// Isolate.run must not capture the backend's FFI bindings, sockets or timers.
Future<int> _openInBackground(
  String path,
  int device,
  String request,
  int token,
) => Isolate.run(() {
  final lib = DynamicLibrary.open(path);
  final url = request.toNativeUtf16();
  try {
    final setDevice = lib
        .lookupFunction<Int32 Function(Uint32), int Function(int)>(
          'BASS_SetDevice',
        );
    final configure = lib
        .lookupFunction<Int32 Function(Uint32, Uint32), int Function(int, int)>(
          'BASS_SetConfig',
        );
    final open = lib
        .lookupFunction<
          _CreateUrl,
          int Function(Pointer<Utf16>, int, int, Pointer<Void>, Pointer<Void>)
        >('BASS_StreamCreateURL');
    if (setDevice(device) == 0) return 0;
    const buffer = 12 | 0x40000000; // BASS_CONFIG_NET_BUFFER | THREAD
    configure(buffer, 2500);
    try {
      // Keep seekable history. No AUTOFREE: only the owning generation
      // releases the handle, including when a switch races the open.
      const flags = 0x80000000 | 256; // UNICODE | SAMPLE_FLOAT
      return open(url, 0, flags, nullptr, Pointer.fromAddress(token));
    } finally {
      configure(buffer, 0);
    }
  } finally {
    malloc.free(url);
    lib.close();
  }
}, debugName: 'bass-open');
