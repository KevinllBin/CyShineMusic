import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Errors raised while decoding a QQ/Kuwo QMC2 `ekey`.
class Qmc2Exception implements Exception {
  const Qmc2Exception(this.message);

  final String message;

  @override
  String toString() => message;
}

const _ekeyV2Prefix = 'UVFNdXNpYyBFbmNWMixLZXk:';
const _ekeyV2Key1 = <int>[
  0x33,
  0x38,
  0x36,
  0x5a,
  0x4a,
  0x59,
  0x21,
  0x40,
  0x23,
  0x2a,
  0x24,
  0x25,
  0x5e,
  0x26,
  0x29,
  0x28,
];
const _ekeyV2Key2 = <int>[
  0x2a,
  0x2a,
  0x23,
  0x21,
  0x28,
  0x23,
  0x24,
  0x25,
  0x26,
  0x5e,
  0x61,
  0x31,
  0x63,
  0x5a,
  0x2c,
  0x54,
];

const _teaMask = 0xffffffff;
const _teaDelta = 0x9e3779b9;

int _readU32Be(List<int> bytes, int offset) =>
    ((bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3]) &
    _teaMask;

void _writeU32Be(Uint8List bytes, int offset, int value) {
  bytes[offset] = (value >> 24) & 0xff;
  bytes[offset + 1] = (value >> 16) & 0xff;
  bytes[offset + 2] = (value >> 8) & 0xff;
  bytes[offset + 3] = value & 0xff;
}

int _teaRound(int value, int sum, int key1, int key2) {
  final left = (((value << 4) + key1) & _teaMask);
  final right = ((value >> 5) + key2) & _teaMask;
  final middle = (sum + value) & _teaMask;
  return (left ^ middle ^ right) & _teaMask;
}

void _decryptTeaBlock(List<int> yz, List<int> keys) {
  var y = yz[0];
  var z = yz[1];
  var sum = (_teaDelta * 16) & _teaMask;
  for (var i = 0; i < 16; i++) {
    z = (z - _teaRound(y, sum, keys[2], keys[3])) & _teaMask;
    y = (y - _teaRound(z, sum, keys[0], keys[1])) & _teaMask;
    sum = (sum - _teaDelta) & _teaMask;
  }
  yz[0] = y;
  yz[1] = z;
}

Uint8List? _teaDecrypt(List<int> cipher, List<int> key16) {
  if (cipher.length < 10 || cipher.length % 8 != 0 || key16.length != 16) {
    return null;
  }
  final keys = <int>[
    _readU32Be(key16, 0),
    _readU32Be(key16, 4),
    _readU32Be(key16, 8),
    _readU32Be(key16, 12),
  ];
  final plain = Uint8List(cipher.length);
  var iv1Hi = 0;
  var iv1Lo = 0;
  var iv2Hi = 0;
  var iv2Lo = 0;
  for (var offset = 0; offset < cipher.length; offset += 8) {
    final cHi = _readU32Be(cipher, offset);
    final cLo = _readU32Be(cipher, offset + 4);
    final block = <int>[(cHi ^ iv2Hi) & _teaMask, (cLo ^ iv2Lo) & _teaMask];
    _decryptTeaBlock(block, keys);
    _writeU32Be(plain, offset, block[0] ^ iv1Hi);
    _writeU32Be(plain, offset + 4, block[1] ^ iv1Lo);
    iv1Hi = cHi;
    iv1Lo = cLo;
    iv2Hi = block[0];
    iv2Lo = block[1];
  }

  final padding = plain[0] & 0x07;
  final start = 1 + padding + 2;
  final end = plain.length - 7;
  if (end <= start || plain.sublist(end).any((byte) => byte != 0)) {
    return null;
  }
  return Uint8List.fromList(plain.sublist(start, end));
}

Uint8List _base64DecodeLoose(String input) {
  var accumulator = 0;
  var bits = 0;
  final output = BytesBuilder(copy: false);
  for (final codeUnit in input.codeUnits) {
    final value = switch (codeUnit) {
      >= 0x41 && <= 0x5a => codeUnit - 0x41,
      >= 0x61 && <= 0x7a => codeUnit - 0x61 + 26,
      >= 0x30 && <= 0x39 => codeUnit - 0x30 + 52,
      0x2b => 62,
      0x2f => 63,
      _ => -1,
    };
    if (value < 0) continue;
    accumulator = (accumulator << 6) | value;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      output.addByte((accumulator >> bits) & 0xff);
    }
  }
  return output.takeBytes();
}

List<int> _simpleKey(int length) => [
  for (var index = 0; index < length; index++)
    ((math.tan(106.0 + index * 0.1).abs() * 100).floor() & 0xff),
];

Uint8List? _decryptEkeyV1(Uint8List bytes) {
  final decoded = _base64DecodeLoose(ascii.decode(bytes, allowInvalid: true));
  if (decoded.length < 12) return null;
  final simpleKey = _simpleKey(8);
  final teaKey = Uint8List(16);
  for (var index = 0; index < 8; index++) {
    teaKey[index * 2] = simpleKey[index];
    teaKey[index * 2 + 1] = decoded[index];
  }
  final recovered = _teaDecrypt(decoded.sublist(8), teaKey);
  if (recovered == null) return null;
  return Uint8List.fromList([...decoded.sublist(0, 8), ...recovered]);
}

Uint8List? _decryptEkeyV2(Uint8List bytes) {
  final prefix = utf8.encode(_ekeyV2Prefix);
  final payload = _startsWith(bytes, prefix)
      ? bytes.sublist(prefix.length)
      : bytes;
  var data = _base64DecodeLoose(ascii.decode(payload, allowInvalid: true));
  if (data.isEmpty) return null;
  final first = _teaDecrypt(data, _ekeyV2Key1);
  if (first == null) return null;
  final second = _teaDecrypt(first, _ekeyV2Key2);
  if (second == null) return null;
  data = second;
  var end = data.length;
  while (end > 0 && data[end - 1] == 0) {
    end--;
  }
  return _decryptEkeyV1(data.sublist(0, end));
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var index = 0; index < prefix.length; index++) {
    if (bytes[index] != prefix[index]) return false;
  }
  return true;
}

/// Decodes a QMC `ekey` into the raw MapL/RC4 key used by the media stream.
Uint8List? decryptQmcEkey(String input) {
  final value = input.trim();
  if (value.isEmpty || value.length > 16384) return null;
  final bytes = Uint8List.fromList(utf8.encode(value));
  final decoded = value.startsWith(_ekeyV2Prefix)
      ? _decryptEkeyV2(bytes)
      : _decryptEkeyV1(bytes);
  if (decoded != null && decoded.isNotEmpty) return decoded;
  if (value.length > 704) {
    final tail = value.substring(value.length - 704);
    final tailDecoded = _decryptEkeyV1(Uint8List.fromList(utf8.encode(tail)));
    if (tailDecoded != null && tailDecoded.isNotEmpty) return tailDecoded;
  }
  return null;
}

const _firstSegmentSize = 0x80;
const _otherSegmentSize = 0x1400;
const _rc4StreamCacheSize = _otherSegmentSize + 512;
const _v1KeySize = 128;
const _v1OffsetBoundary = 0x7fff;
const _indexOffset = 71214;

class _Rc4 {
  _Rc4(List<int> key) {
    _state = [for (var index = 0; index < key.length; index++) index & 0xff];
    var j = 0;
    for (var index = 0; index < _state.length; index++) {
      j = (j + _state[index] + key[index % key.length]) % _state.length;
      final temp = _state[index];
      _state[index] = _state[j];
      _state[j] = temp;
    }
  }

  late final List<int> _state;
  var _i = 0;
  var _j = 0;

  int next() {
    _i = (_i + 1) % _state.length;
    _j = (_j + _state[_i]) % _state.length;
    final temp = _state[_i];
    _state[_i] = _state[_j];
    _state[_j] = temp;
    return _state[(_state[_i] + _state[_j]) % _state.length];
  }
}

int _qmcHash(List<int> key) {
  var hash = 1;
  for (final value in key) {
    if (value == 0) continue;
    final next = (hash * value) & 0xffffffff;
    if (next == 0 || next <= hash) break;
    hash = next;
  }
  return hash;
}

int _segmentKey(int id, int seed, int hash) {
  if (seed == 0) return 0;
  final denominator = (id + 1) * seed;
  return ((hash / denominator) * 100).floor();
}

Uint8List _compressQmcKey(List<int> key) {
  final result = Uint8List(_v1KeySize);
  for (var index = 0; index < _v1KeySize; index++) {
    final sourceIndex = (index * index + _indexOffset) % key.length;
    final value = key[sourceIndex];
    final shift = (sourceIndex + 4) % 8;
    result[index] = (((value << shift) | (value >> shift)) & 0xff);
  }
  return result;
}

/// Random-access QMC2 decoder. A request can start at any byte offset, which
/// lets the local HTTP proxy preserve HTTP Range playback and seeking.
class Qmc2Decoder {
  Qmc2Decoder(Uint8List rawKey)
    : _mode = rawKey.length <= 300 ? _QmcMode.mapL : _QmcMode.rc4,
      _key = rawKey,
      _compressedKey = rawKey.isEmpty ? Uint8List(0) : _compressQmcKey(rawKey),
      _hash = rawKey.isEmpty ? 0 : _qmcHash(rawKey) {
    if (_mode == _QmcMode.rc4) {
      final rc4 = _Rc4(rawKey);
      _keyStream = Uint8List(_rc4StreamCacheSize);
      for (var index = 0; index < _keyStream.length; index++) {
        _keyStream[index] = rc4.next();
      }
    } else {
      _keyStream = Uint8List(0);
    }
  }

  final _QmcMode _mode;
  final Uint8List _key;
  final Uint8List _compressedKey;
  final int _hash;
  late final Uint8List _keyStream;

  void decrypt(Uint8List bytes, int offset) {
    if (bytes.isEmpty) return;
    if (_mode == _QmcMode.mapL) {
      for (var index = 0; index < bytes.length; index++) {
        var current = offset + index;
        if (current > _v1OffsetBoundary) current %= _v1OffsetBoundary;
        bytes[index] ^= _compressedKey[current % _v1KeySize];
      }
      return;
    }
    _decryptRc4(bytes, offset);
  }

  void _decryptRc4(Uint8List bytes, int startOffset) {
    final length = _key.length;
    var offset = startOffset;
    var position = 0;

    void processFirst(int count, int at) {
      for (var index = 0; index < count; index++) {
        final current = at + index;
        final seed = _key[current % length];
        var indexInKey = _segmentKey(current, seed, _hash) % length;
        if (indexInKey < 0) indexInKey += length;
        bytes[position + index] ^= _key[indexInKey];
      }
    }

    void processOther(int count, int at) {
      final segmentId = at ~/ _otherSegmentSize;
      final blockOffset = at % _otherSegmentSize;
      final seed = _key[segmentId % length];
      final skip = _segmentKey(segmentId, seed, _hash) & 0x1ff;
      for (var index = 0; index < count; index++) {
        final streamIndex = skip + blockOffset + index;
        if (streamIndex < _keyStream.length) {
          bytes[position + index] ^= _keyStream[streamIndex];
        }
      }
    }

    if (offset < _firstSegmentSize) {
      final count = math.min(_firstSegmentSize - offset, bytes.length);
      processFirst(count, offset);
      position += count;
      offset += count;
    }
    if (position < bytes.length &&
        offset >= _firstSegmentSize &&
        offset % _otherSegmentSize != 0) {
      final count = math.min(
        _otherSegmentSize - offset % _otherSegmentSize,
        bytes.length - position,
      );
      processOther(count, offset);
      position += count;
      offset += count;
    }
    while (position < bytes.length) {
      final count = math.min(_otherSegmentSize, bytes.length - position);
      processOther(count, offset);
      position += count;
      offset += count;
    }
  }
}

enum _QmcMode { mapL, rc4 }
