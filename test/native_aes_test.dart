import 'dart:typed_data';

import 'package:cy_shine_music/core/crypto/native_aes.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

void main() {
  final iv = Uint8List.fromList(List.generate(16, (i) => 255 - i));

  test('native AES preserves SDK padding for empty and aligned requests', () {
    for (final width in [16, 24, 32]) {
      final key = Uint8List.fromList(List.generate(width, (i) => i));
      for (final size in [0, 1, 15, 16, 17, 256]) {
        final data = Uint8List.fromList(List.generate(size, (i) => i));
        final pad = 16 - size % 16;
        final padded = Uint8List(size + pad)
          ..setAll(0, data)
          ..fillRange(size, size + pad, pad);
        final expected = ECBBlockCipher(AESEngine())
          ..init(true, KeyParameter(key));
        final cbc = CBCBlockCipher(AESEngine())
          ..init(true, ParametersWithIV(KeyParameter(key), iv));
        final a = Uint8List(padded.length), b = Uint8List(padded.length);
        for (int i = 0; i < padded.length; i += 16) {
          expected.processBlock(padded, i, a, i);
          cbc.processBlock(padded, i, b, i);
        }
        expect(NativeAes.ecbPkcs7(data, key, encrypt: true), a);
        expect(NativeAes.ecbPkcs7(a, key, encrypt: false), data);
        expect(NativeAes.cbc(data, key, iv, encrypt: true, padding: true), b);
        expect(NativeAes.cbc(b, key, iv, encrypt: false, padding: true), data);
      }
    }
  });

  test('rejects invalid keys, short IVs and incomplete media blocks', () {
    final input = Uint8List(17), key = Uint8List(16);
    expect(
      () => NativeAes.ctr128(input, Uint8List(15), iv),
      throwsArgumentError,
    );
    expect(
      () => NativeAes.ctr128(input, key, Uint8List(8)),
      throwsArgumentError,
    );
    expect(
      () => NativeAes.cbc(input, key, iv, encrypt: false, padding: false),
      throwsFormatException,
    );
    expect(NativeAes.ctr128(NativeAes.ctr128(input, key, iv), key, iv), input);
  });
}
