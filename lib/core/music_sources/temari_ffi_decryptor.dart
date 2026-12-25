import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'apple_cbcs_decoder.dart';

typedef _MallocNative = Pointer<Void> Function(IntPtr size);
typedef _MallocDart = Pointer<Void> Function(int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

typedef _TmplFromJsonNative =
    Pointer<Void> Function(Pointer<Uint8> ptr, IntPtr len);
typedef _TmplFromJsonDart =
    Pointer<Void> Function(Pointer<Uint8> ptr, int len);

typedef _DecryptSampleNative =
    IntPtr Function(
      Pointer<Void> tmpl,
      Pointer<Uint8> sample,
      IntPtr sampleLen,
      Pointer<Uint8> out,
    );
typedef _DecryptSampleDart =
    int Function(
      Pointer<Void> tmpl,
      Pointer<Uint8> sample,
      int sampleLen,
      Pointer<Uint8> out,
    );

typedef _DecryptSamplesParNative =
    IntPtr Function(
      Pointer<Void> tmpl,
      Pointer<Pointer<Uint8>> ptrs,
      Pointer<IntPtr> lens,
      IntPtr n,
      Pointer<Uint8> out,
    );
typedef _DecryptSamplesParDart =
    int Function(
      Pointer<Void> tmpl,
      Pointer<Pointer<Uint8>> ptrs,
      Pointer<IntPtr> lens,
      int n,
      Pointer<Uint8> out,
    );

typedef _TmplDestroyNative = Void Function(Pointer<Void> tmpl);
typedef _TmplDestroyDart = void Function(Pointer<Void> tmpl);

/// Parses either a plaintext `aes128cbc` template (pure Dart) or a 40020
/// whitebox Temari JSON template (`ctx` + `state`, handled via `temari.dll`).
AppleTemplateDecryptor parseAppleTemplateDecryptor(Map<String, dynamic> data) {
  final arch = (data['arch']?.toString() ?? '').trim().toLowerCase();
  if (arch == 'aes128cbc' ||
      (data['key'] is String && data['iv'] is String)) {
    return Aes128CbcTemplate.fromJson(data);
  }
  if (data['ctx'] is String && data['state'] is String) {
    return TemariFfiTemplate.fromJsonString(jsonEncode(data));
  }
  final keys = data.keys.join(',');
  throw AppleCbcsException('暂不支持该 Apple Music 密钥模板（arch=$arch，keys=$keys）');
}

/// Native FFI binding to the pinned Temari cdylib (`temari.dll` on Windows,
/// `libtemari.so` on Linux/Android) for 40020 whitebox JSON templates.
class TemariFfiTemplate implements AppleTemplateDecryptor {
  TemariFfiTemplate._(this._bindings, this._handle);

  factory TemariFfiTemplate.fromJsonString(String jsonText) {
    final bindings = _TemariBindings.load();
    final utf8Bytes = utf8.encode(jsonText);
    if (utf8Bytes.isEmpty) {
      throw const AppleCbcsException('Temari 密钥模板为空');
    }
    final inputPtr = bindings.allocBytes(utf8Bytes.length);
    try {
      inputPtr.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);
      final handle = bindings.tmplFromJson(inputPtr, utf8Bytes.length);
      if (handle == nullptr) {
        throw const AppleCbcsException('Temari 密钥模板无效');
      }
      return TemariFfiTemplate._(bindings, handle);
    } finally {
      bindings.free(inputPtr.cast());
    }
  }

  final _TemariBindings _bindings;
  Pointer<Void> _handle;

  @override
  Uint8List decryptFragmentSamples({
    required Uint8List data,
    required AppleFragmentInfo info,
    required int cryptBlocks,
    required int skipBlocks,
    Uint8List? constantIv,
  }) {
    if (_handle == nullptr) {
      throw const AppleCbcsException('Temari 模板已关闭');
    }
    var total = 0;
    var hasSubsamples = false;
    for (var i = 0; i < info.samples.length; i++) {
      final sample = info.samples[i];
      if (sample.size <= 0) {
        throw const AppleCbcsException('MP4 样本大小无效');
      }
      if (sample.offset < 0 ||
          sample.size > data.length ||
          sample.offset > data.length - sample.size) {
        throw const AppleCbcsException('MP4 样本越界');
      }
      total += sample.size;
      if (i < info.subsamples.length && info.subsamples[i].isNotEmpty) {
        hasSubsamples = true;
      }
    }
    if (total == 0) return Uint8List(0);

    if (!hasSubsamples) {
      return _decryptWholeSamplesParallel(data, info, total);
    }
    return _decryptWithSubsamples(data, info, total);
  }

  Uint8List _decryptWholeSamplesParallel(
    Uint8List data,
    AppleFragmentInfo info,
    int total,
  ) {
    final n = info.samples.length;
    final rawPtr = _bindings.allocBytes(data.length);
    final ptrs = _bindings.allocPointers(n);
    final lens = _bindings.allocIntPtrs(n);
    final outPtr = _bindings.allocBytes(total);
    try {
      rawPtr.asTypedList(data.length).setAll(0, data);
      for (var i = 0; i < n; i++) {
        final sample = info.samples[i];
        ptrs[i] = Pointer.fromAddress(rawPtr.address + sample.offset);
        lens[i] = sample.size;
      }
      final written = _bindings.decryptSamplesPar(
        _handle,
        ptrs,
        lens,
        n,
        outPtr,
      );
      if (written != total) {
        throw const AppleCbcsException('Temari 样本批量解密失败');
      }
      return Uint8List.fromList(outPtr.asTypedList(total));
    } finally {
      _bindings.free(rawPtr.cast());
      _bindings.free(ptrs.cast());
      _bindings.free(lens.cast());
      _bindings.free(outPtr.cast());
    }
  }

  Uint8List _decryptWithSubsamples(
    Uint8List data,
    AppleFragmentInfo info,
    int total,
  ) {
    final output = Uint8List(total);
    var at = 0;
    for (var i = 0; i < info.samples.length; i++) {
      final sample = info.samples[i];
      final patterns = i < info.subsamples.length
          ? info.subsamples[i]
          : const <AppleSubsample>[];
      final cipher = Uint8List.sublistView(
        data,
        sample.offset,
        sample.offset + sample.size,
      );
      if (patterns.isEmpty) {
        final plain = _decryptExact(cipher);
        output.setRange(at, at + plain.length, plain);
      } else {
        var cursor = 0;
        for (final pattern in patterns) {
          if (pattern.clearBytes < 0 || pattern.protectedBytes < 0) {
            throw const AppleCbcsException('子样本范围越界');
          }
          final clearEnd = cursor + pattern.clearBytes;
          final protectedEnd = clearEnd + pattern.protectedBytes;
          if (protectedEnd > cipher.length) {
            throw const AppleCbcsException('子样本范围越界');
          }
          if (clearEnd > cursor) {
            output.setRange(at + cursor, at + clearEnd, cipher, cursor);
          }
          if (protectedEnd > clearEnd) {
            final plain = _decryptExact(
              Uint8List.sublistView(cipher, clearEnd, protectedEnd),
            );
            output.setRange(at + clearEnd, at + protectedEnd, plain);
          }
          cursor = protectedEnd;
        }
        if (cursor < cipher.length) {
          output.setRange(at + cursor, at + cipher.length, cipher, cursor);
        }
      }
      at += sample.size;
    }
    return output;
  }

  Uint8List _decryptExact(Uint8List cipher) {
    if (cipher.isEmpty) return Uint8List(0);
    final inPtr = _bindings.allocBytes(cipher.length);
    final outPtr = _bindings.allocBytes(cipher.length);
    try {
      inPtr.asTypedList(cipher.length).setAll(0, cipher);
      final written = _bindings.decryptSample(
        _handle,
        inPtr,
        cipher.length,
        outPtr,
      );
      if (written != cipher.length) {
        throw const AppleCbcsException('Temari 样本解密长度不符');
      }
      return Uint8List.fromList(outPtr.asTypedList(cipher.length));
    } finally {
      _bindings.free(inPtr.cast());
      _bindings.free(outPtr.cast());
    }
  }

  @override
  void dispose() {
    if (_handle != nullptr) {
      _bindings.tmplDestroy(_handle);
      _handle = nullptr;
    }
  }
}

class _TemariBindings {
  _TemariBindings._({
    required this.malloc,
    required this.free,
    required this.tmplFromJson,
    required this.decryptSample,
    required this.decryptSamplesPar,
    required this.tmplDestroy,
  });

  static _TemariBindings? _cached;

  final _MallocDart malloc;
  final _FreeDart free;
  final _TmplFromJsonDart tmplFromJson;
  final _DecryptSampleDart decryptSample;
  final _DecryptSamplesParDart decryptSamplesPar;
  final _TmplDestroyDart tmplDestroy;

  Pointer<Uint8> allocBytes(int length) {
    final ptr = malloc(length < 1 ? 1 : length);
    if (ptr == nullptr) throw const AppleCbcsException('Temari 内存分配失败');
    return ptr.cast<Uint8>();
  }

  Pointer<Pointer<Uint8>> allocPointers(int count) {
    final ptr = malloc((count < 1 ? 1 : count) * sizeOf<Pointer<Uint8>>());
    if (ptr == nullptr) throw const AppleCbcsException('Temari 内存分配失败');
    return ptr.cast<Pointer<Uint8>>();
  }

  Pointer<IntPtr> allocIntPtrs(int count) {
    final ptr = malloc((count < 1 ? 1 : count) * sizeOf<IntPtr>());
    if (ptr == nullptr) throw const AppleCbcsException('Temari 内存分配失败');
    return ptr.cast<IntPtr>();
  }

  static _TemariBindings load() {
    final cached = _cached;
    if (cached != null) return cached;
    final lib = _openLibrary();
    final crt = Platform.isWindows
        ? DynamicLibrary.open('ucrtbase.dll')
        : DynamicLibrary.process();
    final loaded = _TemariBindings._(
      malloc: crt.lookupFunction<_MallocNative, _MallocDart>('malloc'),
      free: crt.lookupFunction<_FreeNative, _FreeDart>('free'),
      tmplFromJson: lib
          .lookupFunction<_TmplFromJsonNative, _TmplFromJsonDart>(
            'tmpl_from_json',
          ),
      decryptSample: lib
          .lookupFunction<_DecryptSampleNative, _DecryptSampleDart>(
            'decrypt_sample_ffi',
          ),
      decryptSamplesPar: lib
          .lookupFunction<_DecryptSamplesParNative, _DecryptSamplesParDart>(
            'decrypt_samples_par',
          ),
      tmplDestroy: lib.lookupFunction<_TmplDestroyNative, _TmplDestroyDart>(
        'tmpl_destroy',
      ),
    );
    _cached = loaded;
    return loaded;
  }

  static DynamicLibrary _openLibrary() {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = [
        p.join(exeDir, 'temari.dll'),
        p.join(Directory.current.path, 'windows', 'runner', 'temari', 'temari.dll'),
        'temari.dll',
      ];
      Object? lastError;
      for (final candidate in candidates) {
        if (candidate != 'temari.dll' && !File(candidate).existsSync()) {
          continue;
        }
        try {
          return DynamicLibrary.open(candidate);
        } catch (error) {
          lastError = error;
        }
      }
      throw AppleCbcsException('Temari 原生库加载失败：$lastError');
    }
    try {
      return DynamicLibrary.open('libtemari.so');
    } catch (error) {
      throw AppleCbcsException('Temari 原生库加载失败：$error');
    }
  }
}
