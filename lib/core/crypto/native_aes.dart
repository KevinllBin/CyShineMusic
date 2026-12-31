import 'dart:ffi';
import 'dart:typed_data';

import 'package:boring/boring.dart' as ssl;

/// One native EVP call sequence per contiguous region, never per block.
/// Only the legacy SDK requests use padding. Media inputs are byte ranges.
abstract final class NativeAes {
  static Uint8List cbc(
    Uint8List input,
    Uint8List key,
    Uint8List iv, {
    required bool encrypt,
    required bool padding,
  }) => _run(
    input,
    key,
    iv,
    switch (key.length) {
      16 => ssl.EVP_aes_128_cbc(),
      24 => ssl.EVP_aes_192_cbc(),
      32 => ssl.EVP_aes_256_cbc(),
      _ => throw ArgumentError('Invalid AES key length'),
    },
    encrypt: encrypt,
    padding: padding,
  );

  static Uint8List ecbPkcs7(
    Uint8List input,
    Uint8List key, {
    required bool encrypt,
  }) => _run(
    input,
    key,
    null,
    switch (key.length) {
      16 => ssl.EVP_aes_128_ecb(),
      24 => ssl.EVP_aes_192_ecb(),
      32 => ssl.EVP_aes_256_ecb(),
      _ => throw ArgumentError('Invalid AES key length'),
    },
    encrypt: encrypt,
    padding: true,
  );

  static Uint8List ctr128(Uint8List input, Uint8List key, Uint8List counter) {
    if (key.length != 16) throw ArgumentError('Invalid AES-128 key length');
    return _run(
      input,
      key,
      counter,
      ssl.EVP_aes_128_ctr(),
      encrypt: true,
      padding: false,
    );
  }

  static Uint8List _run(
    Uint8List input,
    Uint8List key,
    Uint8List? iv,
    Pointer<ssl.EVP_CIPHER> cipher, {
    required bool encrypt,
    required bool padding,
  }) {
    if (iv != null && iv.length != 16) {
      throw ArgumentError('Invalid AES IV length');
    }
    return ssl.BoringArena.using((arena) {
      final ctx = arena.register(
        ssl.EVP_CIPHER_CTX_new(),
        ssl.EVP_CIPHER_CTX_free,
      );
      if (ctx == nullptr) throw const OutOfMemoryError();
      final capacity = input.length + 32;
      final out = arena<Uint8>(capacity);
      final count = arena<Size>();
      _check(
        ssl.EVP_CipherInit_ex(
          ctx,
          cipher,
          nullptr,
          arena.copyBytes(key),
          iv == null ? nullptr : arena.copyBytes(iv),
          encrypt ? 1 : 0,
        ),
      );
      if (!padding) _check(ssl.EVP_CIPHER_CTX_set_padding(ctx, 0));
      _check(
        ssl.EVP_CipherUpdate_ex(
          ctx,
          out,
          count,
          capacity,
          arena.copyBytes(input),
          input.length,
        ),
      );
      final written = count.value;
      _check(
        ssl.EVP_CipherFinal_ex2(ctx, out + written, count, capacity - written),
      );
      return Uint8List.fromList(out.asTypedList(written + count.value));
    });
  }

  static void _check(int result) {
    if (result == 1) return;
    ssl.ERR_clear_error();
    throw const FormatException('Invalid AES input');
  }
}
