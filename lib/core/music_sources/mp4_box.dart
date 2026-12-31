import 'dart:typed_data';

/// Byte-range descriptor for a parsed ISO BMFF box.
class Mp4Box {
  const Mp4Box({
    required this.type,
    required this.start,
    required this.end,
    required this.header,
    required this.body,
  });

  final String type;
  final int start;
  final int end;
  final int header;
  final int body;

  int get size => end - start;
}

const Set<String> kMp4Containers = {
  'moov',
  'trak',
  'mdia',
  'minf',
  'stbl',
  'edts',
  'dinf',
  'mvex',
  'sinf',
  'schi',
};

final Uint8List kPiffSencUuid = Uint8List.fromList(const [
  0xa2,
  0x39,
  0x4f,
  0x52,
  0x5a,
  0x9b,
  0x4f,
  0x14,
  0xa2,
  0x44,
  0x6c,
  0x42,
  0x7c,
  0x64,
  0x8d,
  0xf4,
]);

void requireMp4Bytes(Uint8List data, int offset, int count, [int? limit]) {
  final maxOffset = limit ?? data.length;
  if (offset < 0 ||
      count < 0 ||
      maxOffset > data.length ||
      offset > maxOffset ||
      count > maxOffset - offset) {
    throw const FormatException('MP4 字段不完整');
  }
}

int readU16(Uint8List data, int offset, [int? limit]) {
  requireMp4Bytes(data, offset, 2, limit);
  return ((data[offset] & 0xff) << 8) | (data[offset + 1] & 0xff);
}

int readU32(Uint8List data, int offset, [int? limit]) {
  requireMp4Bytes(data, offset, 4, limit);
  return ((data[offset] & 0xff) << 24) |
      ((data[offset + 1] & 0xff) << 16) |
      ((data[offset + 2] & 0xff) << 8) |
      (data[offset + 3] & 0xff);
}

int readI32(Uint8List data, int offset, [int? limit]) =>
    readU32(data, offset, limit).toSigned(32);

int readU64(Uint8List data, int offset, [int? limit]) {
  requireMp4Bytes(data, offset, 8, limit);
  final high = readU32(data, offset, limit);
  final low = readU32(data, offset + 4, limit);
  if (high > 0x7fffffff) {
    throw const FormatException('MP4 64 位字段超出支持范围');
  }
  return (high << 32) | low;
}

void putU32(Uint8List data, int offset, int value) {
  if (value < 0 || value > 0xffffffff) {
    throw const FormatException('MP4 32 位字段越界');
  }
  data[offset] = (value >> 24) & 0xff;
  data[offset + 1] = (value >> 16) & 0xff;
  data[offset + 2] = (value >> 8) & 0xff;
  data[offset + 3] = value & 0xff;
}

void putU64(Uint8List data, int offset, int value) {
  if (value < 0) {
    throw const FormatException('MP4 64 位字段越界');
  }
  for (var i = 0; i < 8; i++) {
    data[offset + i] = (value >> (56 - i * 8)) & 0xff;
  }
}

Uint8List u32Bytes(int value) {
  final out = Uint8List(4);
  putU32(out, 0, value);
  return out;
}

String readFourCc(Uint8List data, int offset, [int? limit]) {
  requireMp4Bytes(data, offset, 4, limit);
  return String.fromCharCodes(data.sublist(offset, offset + 4));
}

bool bytesEqual(Uint8List a, int aOffset, Uint8List b, int length) {
  if (aOffset < 0 || aOffset + length > a.length || length > b.length) {
    return false;
  }
  for (var i = 0; i < length; i++) {
    if (a[aOffset + i] != b[i]) return false;
  }
  return true;
}

Mp4Box readMp4Box(Uint8List data, int start, [int? limit]) =>
    _readBox(data, start, limit ?? data.length, headerOnly: false);

Mp4Box readMp4BoxHeader(Uint8List data, int start) =>
    _readBox(data, start, data.length, headerOnly: true);

Mp4Box _readBox(
  Uint8List data,
  int start,
  int limit, {
  required bool headerOnly,
}) {
  if (limit < 0 || limit > data.length) {
    throw const FormatException('MP4 盒边界无效');
  }
  if (start < 0 || start > limit - 8) {
    throw const FormatException('MP4 盒头不完整');
  }
  final size32 = readU32(data, start, limit);
  final type = readFourCc(data, start + 4, limit);
  var size = size32;
  var header = 8;
  if (size32 == 1) {
    if (start > limit - 16) {
      throw FormatException('$type 扩展盒头不完整');
    }
    size = readU64(data, start + 8, limit);
    header = 16;
  } else if (size32 == 0) {
    size = limit - start;
  }
  if (size < header) {
    throw FormatException('$type 盒长度越界');
  }
  final end = start + size;
  if (!headerOnly && end > limit) {
    throw FormatException('$type 盒长度越界');
  }
  return Mp4Box(
    type: type,
    start: start,
    end: end,
    header: header,
    body: start + header,
  );
}

Iterable<Mp4Box> mp4Children(
  Uint8List data,
  Mp4Box parent, [
  int? from,
]) sync* {
  if (parent.end > data.length) {
    throw FormatException('${parent.type} 容器不完整');
  }
  var position = from ?? parent.body;
  if (position < 0 || position > parent.end) {
    throw FormatException('${parent.type} 子盒起点无效');
  }
  while (parent.end - position >= 8) {
    final child = readMp4Box(data, position, parent.end);
    yield child;
    position = child.end;
  }
}

List<Mp4Box> findMp4Boxes(
  Uint8List data,
  Mp4Box parent,
  String type, [
  int? from,
]) {
  final result = <Mp4Box>[];
  for (final child in mp4Children(data, parent, from)) {
    if (child.type == type) result.add(child);
    if (kMp4Containers.contains(child.type) ||
        child.type == 'stsd' ||
        child.type == 'enca') {
      final nestedFrom = switch (child.type) {
        'stsd' => child.body + 8,
        'enca' => child.body + 28,
        _ => child.body,
      };
      if (nestedFrom <= child.end) {
        result.addAll(findMp4Boxes(data, child, type, nestedFrom));
      }
    }
  }
  return result;
}

/// For flat audio tracks whose chunk table references only description 1.
/// BASSALAC 2.4.1 rejects redundant entries even when their bytes are identical.
Uint8List singleChunkAudioDescription(Uint8List data, Mp4Box stsd) {
  final original = Uint8List.sublistView(data, stsd.start, stsd.end);
  final count = readU32(data, stsd.body + 4, stsd.end);
  if (count < 2) return original;
  final first = readMp4Box(data, stsd.body + 8, stsd.end);
  if (first.type != 'alac' || first.size * count != stsd.end - first.start) {
    return original;
  }
  final entry = Uint8List.sublistView(data, first.start, first.end);
  for (var pos = first.end; pos < stsd.end; pos += first.size) {
    if (!bytesEqual(data, pos, entry, first.size)) return original;
  }
  return makeMp4Box('stsd', [
    Uint8List.sublistView(data, stsd.body, stsd.body + 4),
    u32Bytes(1),
    entry,
  ]);
}

Uint8List concatBytes(List<Uint8List> parts) {
  var total = 0;
  for (final part in parts) {
    total += part.length;
  }
  final out = Uint8List(total);
  var offset = 0;
  for (final part in parts) {
    out.setRange(offset, offset + part.length, part);
    offset += part.length;
  }
  return out;
}

Uint8List makeMp4Box(String type, List<Uint8List> parts) {
  if (type.length != 4) {
    throw FormatException('MP4 盒类型必须是四个单字节字符: $type');
  }
  var bodySize = 0;
  for (final part in parts) {
    bodySize += part.length;
  }
  final size = 8 + bodySize;
  if (size > 0xffffffff) {
    throw FormatException('MP4 盒过大: $size');
  }
  final out = Uint8List(size);
  putU32(out, 0, size);
  for (var i = 0; i < 4; i++) {
    final code = type.codeUnitAt(i);
    if (code > 0xff) {
      throw FormatException('MP4 盒类型必须是四个单字节字符: $type');
    }
    out[4 + i] = code;
  }
  var offset = 8;
  for (final part in parts) {
    out.setRange(offset, offset + part.length, part);
    offset += part.length;
  }
  return out;
}

Uint8List fullMp4Box(
  String type,
  List<Uint8List> parts, {
  int version = 0,
  int flags = 0,
}) {
  final header = Uint8List(4);
  putU32(header, 0, ((version & 0xff) << 24) | (flags & 0xffffff));
  return makeMp4Box(type, [header, ...parts]);
}
