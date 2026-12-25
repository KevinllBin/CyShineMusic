import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';

import 'mp4_box.dart';

class CencException implements Exception {
  const CencException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CencSubsample {
  const CencSubsample({
    required this.clearBytes,
    required this.encryptedBytes,
  });

  final int clearBytes;
  final int encryptedBytes;
}

class CencTrackPlan {
  const CencTrackPlan({
    required this.headerBytes,
    required this.totalSize,
    required this.extension,
    required this.contentType,
    required this.isNativeFlac,
    required this.oldMdatPayloadStart,
    required this.newMdatPayloadStart,
    required this.mdatPayloadSize,
    required this.sampleSizes,
    required this.sampleUpstreamOffsets,
    required this.virtualSampleStarts,
    required this.sampleIvs,
    required this.sampleSubsamples,
    required this.areSamplesContiguousInPayload,
  });

  final Uint8List headerBytes;
  final int totalSize;
  final String extension;
  final String contentType;
  final bool isNativeFlac;
  final int oldMdatPayloadStart;
  final int newMdatPayloadStart;
  final int mdatPayloadSize;
  final List<int> sampleSizes;
  final List<int> sampleUpstreamOffsets;
  final List<int> virtualSampleStarts;
  final List<Uint8List> sampleIvs;
  final List<List<CencSubsample>> sampleSubsamples;
  final bool areSamplesContiguousInPayload;

  int get payloadOffsetDelta => newMdatPayloadStart - oldMdatPayloadStart;
}

class CencDecryptor {
  CencDecryptor({required Uint8List key, required this.plan})
    : _aes = AESEngine()..init(true, KeyParameter(key)) {
    if (key.length != 16) {
      throw const CencException('CENC AES-128 密钥长度必须是 16 字节');
    }
  }

  final AESEngine _aes;
  final CencTrackPlan plan;
  final Uint8List _counter = Uint8List(16);
  final Uint8List _keystream = Uint8List(16);

  /// Decrypts bytes corresponding to `[virtualStart, virtualStart + data.length)`
  /// in place. Bytes before `plan.headerBytes.length` must not be passed here.
  void decryptVirtualRange(Uint8List data, int virtualStart) {
    if (data.isEmpty || plan.virtualSampleStarts.isEmpty) return;
    final virtualEnd = virtualStart + data.length;
    var index = _findSampleIndex(virtualStart);
    if (index < 0) index = 0;

    while (index < plan.virtualSampleStarts.length) {
      final sampleStart = plan.virtualSampleStarts[index];
      if (sampleStart >= virtualEnd) break;
      final sampleSize = plan.sampleSizes[index];
      final sampleEnd = sampleStart + sampleSize;
      if (sampleEnd > virtualStart) {
        final overlapStart = sampleStart > virtualStart
            ? sampleStart
            : virtualStart;
        final overlapEnd = sampleEnd < virtualEnd ? sampleEnd : virtualEnd;
        final bufStart = overlapStart - virtualStart;
        final bufEnd = overlapEnd - virtualStart;
        final slice = Uint8List.sublistView(data, bufStart, bufEnd);
        decryptSampleSlice(
          data: slice,
          sampleIndex: index,
          offsetInSample: overlapStart - sampleStart,
        );
      }
      index++;
    }
  }

  void decryptSampleSlice({
    required Uint8List data,
    required int sampleIndex,
    required int offsetInSample,
  }) {
    if (data.isEmpty) return;
    final iv = plan.sampleIvs[sampleIndex];
    final subsamples = plan.sampleSubsamples[sampleIndex];
    if (subsamples.isEmpty) {
      _xorCtr(data, 0, data.length, iv, offsetInSample);
      return;
    }

    var sampleCursor = 0;
    var encCursor = 0;
    final sliceEnd = offsetInSample + data.length;
    for (final sub in subsamples) {
      // Clear portion (skipped, stays plaintext).
      sampleCursor += sub.clearBytes;
      if (sampleCursor >= sliceEnd) break;

      final encStart = sampleCursor;
      final encEnd = encStart + sub.encryptedBytes;
      if (encEnd > offsetInSample) {
        final overlapStart = encStart > offsetInSample
            ? encStart
            : offsetInSample;
        final overlapEnd = encEnd < sliceEnd ? encEnd : sliceEnd;
        final dataStart = overlapStart - offsetInSample;
        final length = overlapEnd - overlapStart;
        final encOffset = encCursor + (overlapStart - encStart);
        _xorCtr(data, dataStart, length, iv, encOffset);
      }
      sampleCursor = encEnd;
      encCursor += sub.encryptedBytes;
      if (sampleCursor >= sliceEnd) break;
    }
  }

  void _xorCtr(
    Uint8List data,
    int dataOffset,
    int length,
    Uint8List iv,
    int encOffset,
  ) {
    var blockIndex = encOffset >> 4;
    var blockOffset = encOffset & 0x0f;
    var remaining = length;
    var pos = dataOffset;

    while (remaining > 0) {
      _buildCounter(iv, blockIndex);
      _aes.processBlock(_counter, 0, _keystream, 0);
      final available = 16 - blockOffset;
      final take = remaining < available ? remaining : available;
      for (var i = 0; i < take; i++) {
        data[pos + i] ^= _keystream[blockOffset + i];
      }
      pos += take;
      remaining -= take;
      blockOffset = 0;
      blockIndex++;
    }
  }

  void _buildCounter(Uint8List iv, int blockIndex) {
    if (iv.length == 8) {
      _counter.setRange(0, 8, iv);
      putU64(_counter, 8, blockIndex);
      return;
    }
    if (iv.length == 16) {
      _counter.setRange(0, 16, iv);
      var carry = blockIndex;
      for (var i = 15; i >= 0 && carry > 0; i--) {
        final sum = _counter[i] + (carry & 0xff);
        _counter[i] = sum & 0xff;
        carry = (carry >> 8) + (sum >> 8);
      }
      return;
    }
    throw CencException('不支持的 CENC IV 长度: ${iv.length}');
  }

  int _findSampleIndex(int virtualPosition) {
    final starts = plan.virtualSampleStarts;
    var low = 0;
    var high = starts.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (starts[mid] <= virtualPosition) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }
}

Uint8List parseHexKey16(String hex) {
  final trimmed = hex.trim();
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(trimmed)) {
    throw const CencException('CENC 密钥格式无效（需要 32 位十六进制）');
  }
  return Uint8List.fromList([
    for (var i = 0; i < 32; i += 2)
      int.parse(trimmed.substring(i, i + 2), radix: 16),
  ]);
}

/// Parses an ISO BMFF `ftyp + moov + mdat` header encrypted with `cenc-aes-ctr`.
///
/// [headBytes] must contain `ftyp`, the complete `moov`, and the `mdat` header
/// (8 or 16 bytes). [totalUpstreamSize] is the total size of the remote MP4.
CencTrackPlan parseCencMp4Header(
  Uint8List headBytes,
  int totalUpstreamSize,
  Uint8List key,
) {
  if (key.length != 16) {
    throw const CencException('CENC AES-128 密钥长度必须是 16 字节');
  }

  Mp4Box? ftyp;
  Mp4Box? moov;
  Mp4Box? mdat;
  var pos = 0;
  while (pos + 8 <= headBytes.length) {
    final header = readMp4BoxHeader(headBytes, pos);
    if (header.type == 'ftyp') {
      ftyp = readMp4Box(headBytes, pos);
      pos = ftyp.end;
    } else if (header.type == 'moov') {
      if (header.end > headBytes.length) {
        throw const CencException('MP4 moov 盒超出已读取头部范围');
      }
      moov = header;
      pos = moov.end;
    } else if (header.type == 'mdat') {
      mdat = header;
      break;
    } else {
      if (header.end > headBytes.length) {
        throw CencException('MP4 ${header.type} 盒超出已读取头部范围');
      }
      pos = header.end;
    }
  }

  if (ftyp == null || moov == null || mdat == null) {
    throw const CencException('MP4 缺少 ftyp/moov/mdat 盒');
  }
  final mdatEnd = mdat.end <= totalUpstreamSize ? mdat.end : totalUpstreamSize;
  final mdatPayloadStart = mdat.body;
  final mdatPayloadSize = mdatEnd - mdatPayloadStart;
  if (mdatPayloadSize <= 0) {
    throw const CencException('MP4 mdat 载荷为空');
  }

  final encaList = findMp4Boxes(headBytes, moov, 'enca');
  if (encaList.isEmpty) {
    throw const CencException('MP4 未找到加密音轨 enca');
  }
  final enca = encaList.first;
  final sinfList = findMp4Boxes(headBytes, enca, 'sinf', enca.body + 28);
  String originalFormat = 'mp4a';
  var tencIvSize = 0;
  if (sinfList.isNotEmpty) {
    final frma = findMp4Boxes(headBytes, sinfList.first, 'frma').firstOrNull;
    if (frma != null) {
      originalFormat = readFourCc(headBytes, frma.body, frma.end);
    }
    final tenc = findMp4Boxes(headBytes, sinfList.first, 'tenc').firstOrNull;
    if (tenc != null && tenc.end - tenc.body >= 8) {
      tencIvSize = headBytes[tenc.body + 7] & 0xff;
    }
  }

  Uint8List? dfLaPayload;
  if (originalFormat == 'fLaC') {
    for (final child in mp4Children(headBytes, enca, enca.body + 28)) {
      if (child.type == 'dfLa' && child.end - child.body > 4) {
        dfLaPayload = headBytes.sublist(child.body + 4, child.end);
        break;
      }
    }
  }

  final stszBox = findMp4Boxes(headBytes, moov, 'stsz').firstOrNull;
  final stscBox = findMp4Boxes(headBytes, moov, 'stsc').firstOrNull;
  final stcoBox = findMp4Boxes(headBytes, moov, 'stco').firstOrNull;
  final co64Box = findMp4Boxes(headBytes, moov, 'co64').firstOrNull;
  if (stszBox == null ||
      stscBox == null ||
      (stcoBox == null && co64Box == null)) {
    throw const CencException('MP4 缺少 stsz/stsc/stco 样本索引表');
  }

  final sampleSizes = _parseStsz(headBytes, stszBox);
  final chunkOffsets = stcoBox != null
      ? _parseStco(headBytes, stcoBox)
      : _parseCo64(headBytes, co64Box!);
  final sampleUpstreamOffsets = _computeSampleOffsets(
    headBytes,
    stscBox,
    chunkOffsets,
    sampleSizes,
  );

  final sencBox = _findSencBox(headBytes, moov);
  if (sencBox == null) {
    throw const CencException('MP4 缺少 senc 加密样本信息');
  }
  final parsedSenc = _parseSenc(
    headBytes,
    sencBox,
    sampleSizes.length,
    tencIvSize,
  );

  if (originalFormat == 'fLaC' && dfLaPayload != null) {
    final headerBytes = Uint8List(4 + dfLaPayload.length)
      ..setRange(0, 4, const [0x66, 0x4c, 0x61, 0x43])
      ..setRange(4, 4 + dfLaPayload.length, dfLaPayload);
    final virtualStarts = List<int>.filled(sampleSizes.length, 0);
    var cursor = headerBytes.length;
    var contiguous = true;
    for (var i = 0; i < sampleSizes.length; i++) {
      virtualStarts[i] = cursor;
      cursor += sampleSizes[i];
      if (i > 0 &&
          sampleUpstreamOffsets[i] !=
              sampleUpstreamOffsets[i - 1] + sampleSizes[i - 1]) {
        contiguous = false;
      }
    }
    return CencTrackPlan(
      headerBytes: headerBytes,
      totalSize: cursor,
      extension: 'flac',
      contentType: 'audio/flac',
      isNativeFlac: true,
      oldMdatPayloadStart: sampleUpstreamOffsets.isNotEmpty
          ? sampleUpstreamOffsets.first
          : mdatPayloadStart,
      newMdatPayloadStart: headerBytes.length,
      mdatPayloadSize: cursor - headerBytes.length,
      sampleSizes: sampleSizes,
      sampleUpstreamOffsets: sampleUpstreamOffsets,
      virtualSampleStarts: virtualStarts,
      sampleIvs: parsedSenc.ivs,
      sampleSubsamples: parsedSenc.subsamples,
      areSamplesContiguousInPayload: contiguous,
    );
  }

  final ftypBytes = headBytes.sublist(ftyp.start, ftyp.end);
  final strippedMoov = _stripCencMoov(headBytes, moov, 0);
  final newMdatHeader = _buildMdatHeader(mdatPayloadSize);
  final newMdatPayloadStart =
      ftypBytes.length + strippedMoov.length + newMdatHeader.length;
  final offsetDelta = newMdatPayloadStart - mdatPayloadStart;
  final patchedMoov = _stripCencMoov(headBytes, moov, offsetDelta);
  if (patchedMoov.length != strippedMoov.length) {
    throw const CencException('改写 MP4 moov 长度异常');
  }
  final headerBytes = concatBytes([ftypBytes, patchedMoov, newMdatHeader]);
  final virtualStarts = [
    for (final offset in sampleUpstreamOffsets) offset + offsetDelta,
  ];
  return CencTrackPlan(
    headerBytes: headerBytes,
    totalSize: newMdatPayloadStart + mdatPayloadSize,
    extension: 'm4a',
    contentType: 'audio/mp4',
    isNativeFlac: false,
    oldMdatPayloadStart: mdatPayloadStart,
    newMdatPayloadStart: newMdatPayloadStart,
    mdatPayloadSize: mdatPayloadSize,
    sampleSizes: sampleSizes,
    sampleUpstreamOffsets: sampleUpstreamOffsets,
    virtualSampleStarts: virtualStarts,
    sampleIvs: parsedSenc.ivs,
    sampleSubsamples: parsedSenc.subsamples,
    areSamplesContiguousInPayload: true,
  );
}

Uint8List _buildMdatHeader(int payloadSize) {
  final total = payloadSize + 8;
  if (total <= 0xffffffff) {
    final out = Uint8List(8);
    putU32(out, 0, total);
    out.setRange(4, 8, const [0x6d, 0x64, 0x61, 0x74]);
    return out;
  }
  final out = Uint8List(16);
  putU32(out, 0, 1);
  out.setRange(4, 8, const [0x6d, 0x64, 0x61, 0x74]);
  putU64(out, 8, payloadSize + 16);
  return out;
}

Uint8List _stripCencMoov(Uint8List data, Mp4Box box, int offsetDelta) {
  switch (box.type) {
    case 'sinf':
    case 'senc':
    case 'saio':
    case 'saiz':
    case 'pssh':
      return Uint8List(0);
    case 'uuid':
      if (box.end - box.body >= 16 &&
          bytesEqual(data, box.body, kPiffSencUuid, 16)) {
        return Uint8List(0);
      }
      return data.sublist(box.start, box.end);
    case 'sbgp':
    case 'sgpd':
      if (box.end - box.body >= 8) {
        final group = readFourCc(data, box.body + 4, box.end);
        if (group == 'seig' || group == 'seam') return Uint8List(0);
      }
      return data.sublist(box.start, box.end);
    case 'stco':
      final out = data.sublist(box.start, box.end);
      final count = readU32(out, box.header + 4);
      for (var i = 0; i < count; i++) {
        final at = box.header + 8 + i * 4;
        final updated = readU32(out, at) + offsetDelta;
        if (updated < 0 || updated > 0xffffffff) {
          throw const CencException('改写 stco 偏移越界');
        }
        putU32(out, at, updated);
      }
      return out;
    case 'co64':
      final out = data.sublist(box.start, box.end);
      final count = readU32(out, box.header + 4);
      for (var i = 0; i < count; i++) {
        final at = box.header + 8 + i * 8;
        final updated = readU64(out, at) + offsetDelta;
        if (updated < 0) {
          throw const CencException('改写 co64 偏移越界');
        }
        putU64(out, at, updated);
      }
      return out;
    case 'enca':
      requireMp4Bytes(data, box.body, 28, box.end);
      var format = 'mp4a';
      final body = <Uint8List>[data.sublist(box.body, box.body + 28)];
      for (final child in mp4Children(data, box, box.body + 28)) {
        if (child.type == 'sinf') {
          final frma = findMp4Boxes(data, child, 'frma').firstOrNull;
          if (frma != null) {
            format = readFourCc(data, frma.body, frma.end);
          }
        } else {
          final stripped = _stripCencMoov(data, child, offsetDelta);
          if (stripped.isNotEmpty) body.add(stripped);
        }
      }
      return makeMp4Box(format, body);
    case 'stsd':
      requireMp4Bytes(data, box.body, 8, box.end);
      final entries = mp4Children(data, box, box.body + 8).toList();
      final header = Uint8List.fromList(data.sublist(box.body, box.body + 8));
      putU32(header, 4, entries.length);
      return makeMp4Box('stsd', [
        header,
        for (final entry in entries) _stripCencMoov(data, entry, offsetDelta),
      ]);
  }
  if (kMp4Containers.contains(box.type)) {
    final children = <Uint8List>[];
    for (final child in mp4Children(data, box)) {
      final stripped = _stripCencMoov(data, child, offsetDelta);
      if (stripped.isNotEmpty) children.add(stripped);
    }
    return makeMp4Box(box.type, children);
  }
  return data.sublist(box.start, box.end);
}

List<int> _parseStsz(Uint8List data, Mp4Box box) {
  final defaultSize = readU32(data, box.body + 4, box.end);
  final count = readU32(data, box.body + 8, box.end);
  if (defaultSize != 0) {
    return List<int>.filled(count, defaultSize);
  }
  final sizes = List<int>.filled(count, 0);
  var at = box.body + 12;
  for (var i = 0; i < count; i++) {
    sizes[i] = readU32(data, at, box.end);
    at += 4;
  }
  return sizes;
}

List<int> _parseStco(Uint8List data, Mp4Box box) {
  final count = readU32(data, box.body + 4, box.end);
  final offsets = List<int>.filled(count, 0);
  var at = box.body + 8;
  for (var i = 0; i < count; i++) {
    offsets[i] = readU32(data, at, box.end);
    at += 4;
  }
  return offsets;
}

List<int> _parseCo64(Uint8List data, Mp4Box box) {
  final count = readU32(data, box.body + 4, box.end);
  final offsets = List<int>.filled(count, 0);
  var at = box.body + 8;
  for (var i = 0; i < count; i++) {
    offsets[i] = readU64(data, at, box.end);
    at += 8;
  }
  return offsets;
}

List<int> _computeSampleOffsets(
  Uint8List data,
  Mp4Box stscBox,
  List<int> chunkOffsets,
  List<int> sampleSizes,
) {
  final entryCount = readU32(data, stscBox.body + 4, stscBox.end);
  final entries = <({int firstChunk, int samplesPerChunk})>[];
  var at = stscBox.body + 8;
  for (var i = 0; i < entryCount; i++) {
    final firstChunk = readU32(data, at, stscBox.end);
    final samplesPerChunk = readU32(data, at + 4, stscBox.end);
    entries.add((firstChunk: firstChunk, samplesPerChunk: samplesPerChunk));
    at += 12;
  }
  if (entries.isEmpty) {
    throw const CencException('MP4 stsc 样本表为空');
  }

  final offsets = List<int>.filled(sampleSizes.length, 0);
  var sampleIndex = 0;
  var entryIndex = 0;
  for (var chunkIndex = 0; chunkIndex < chunkOffsets.length; chunkIndex++) {
    final chunkNumber = chunkIndex + 1;
    while (entryIndex + 1 < entries.length &&
        entries[entryIndex + 1].firstChunk <= chunkNumber) {
      entryIndex++;
    }
    final perChunk = entries[entryIndex].samplesPerChunk;
    var offset = chunkOffsets[chunkIndex];
    for (var s = 0; s < perChunk && sampleIndex < sampleSizes.length; s++) {
      offsets[sampleIndex] = offset;
      offset += sampleSizes[sampleIndex];
      sampleIndex++;
    }
  }
  if (sampleIndex != sampleSizes.length) {
    throw const CencException('MP4 stsc/stco 样本数量与 stsz 不一致');
  }
  return offsets;
}

Mp4Box? _findSencBox(Uint8List data, Mp4Box moov) {
  final direct = findMp4Boxes(data, moov, 'senc').firstOrNull;
  if (direct != null) return direct;
  for (final uuid in findMp4Boxes(data, moov, 'uuid')) {
    if (uuid.end - uuid.body >= 16 &&
        bytesEqual(data, uuid.body, kPiffSencUuid, 16)) {
      return uuid;
    }
  }
  return null;
}

({List<Uint8List> ivs, List<List<CencSubsample>> subsamples}) _parseSenc(
  Uint8List data,
  Mp4Box box,
  int sampleCount,
  int tencIvSize,
) {
  final at = box.body + (box.type == 'uuid' ? 16 : 0);
  final limit = box.end;
  final flags = readU32(data, at, limit) & 0xffffff;
  final count = readU32(data, at + 4, limit);
  if (count != sampleCount) {
    throw const CencException('MP4 senc 样本数与 stsz 不一致');
  }
  final payloadStart = at + 8;
  final payloadLen = limit - payloadStart;
  final hasSubsamples = (flags & 0x02) != 0;

  if (!hasSubsamples) {
    final ivSize = sampleCount == 0 ? 0 : payloadLen ~/ sampleCount;
    if (sampleCount > 0 &&
        (payloadLen % sampleCount != 0 || (ivSize != 8 && ivSize != 16))) {
      throw const CencException('MP4 senc IV 长度无效');
    }
    final ivs = <Uint8List>[];
    var cursor = payloadStart;
    for (var i = 0; i < sampleCount; i++) {
      ivs.add(data.sublist(cursor, cursor + ivSize));
      cursor += ivSize;
    }
    return (
      ivs: ivs,
      subsamples: List<List<CencSubsample>>.filled(sampleCount, const []),
    );
  }

  final candidates = <int>{tencIvSize, 8, 16}
    ..removeWhere((v) => v != 8 && v != 16);
  for (final ivSize in candidates) {
    var cursor = payloadStart;
    final ivs = <Uint8List>[];
    final subsamples = <List<CencSubsample>>[];
    var valid = true;
    for (var i = 0; i < sampleCount; i++) {
      if (limit - cursor < ivSize + 2) {
        valid = false;
        break;
      }
      ivs.add(data.sublist(cursor, cursor + ivSize));
      cursor += ivSize;
      final subCount = readU16(data, cursor, limit);
      cursor += 2;
      if (limit - cursor < subCount * 6) {
        valid = false;
        break;
      }
      final list = <CencSubsample>[];
      for (var j = 0; j < subCount; j++) {
        final clearBytes = readU16(data, cursor, limit);
        final encryptedBytes = readU32(data, cursor + 2, limit);
        list.add(
          CencSubsample(clearBytes: clearBytes, encryptedBytes: encryptedBytes),
        );
        cursor += 6;
      }
      subsamples.add(list);
    }
    if (valid && cursor == limit) {
      return (ivs: ivs, subsamples: subsamples);
    }
  }
  throw const CencException('MP4 senc 子样本信息解析失败');
}
