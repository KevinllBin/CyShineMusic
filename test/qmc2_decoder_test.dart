import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:cy_shine_music/core/music_sources/qmc2_decoder.dart';

void main() {
  test('decrypts the reference ekey vector', () {
    final key = decryptQmcEkey('SWrWrTcGoWR6fQKH75hLAtcr3edazyOS');
    expect(
      key,
      orderedEquals(<int>[
        0x49,
        0x6a,
        0xd6,
        0xad,
        0x37,
        0x06,
        0xa1,
        0x64,
        0xe5,
      ]),
    );
  });

  test('MapL and RC4 decoders support random offsets', () {
    for (final rawKey in <Uint8List>[
      Uint8List.fromList(<int>[
        0x49,
        0x6a,
        0xd6,
        0xad,
        0x37,
        0x06,
        0xa1,
        0x64,
        0xe5,
      ]),
      Uint8List.fromList(
        List<int>.generate(301, (index) => (index * 17) & 0xff),
      ),
    ]) {
      final decoder = Qmc2Decoder(rawKey);
      final original = Uint8List.fromList(
        List<int>.generate(7000, (index) => index & 0xff),
      );
      final encrypted = Uint8List.fromList(original);
      decoder.decrypt(encrypted, 1234);
      decoder.decrypt(encrypted, 1234);
      expect(encrypted, orderedEquals(original));
    }
  });
}
