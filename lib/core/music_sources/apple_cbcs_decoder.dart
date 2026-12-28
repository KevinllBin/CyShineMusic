import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';

import 'mp4_box.dart';

class AppleCbcsException implements Exception {
  const AppleCbcsException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class AppleTemplateDecryptor {
  Uint8List decryptFragmentSamples({
    required Uint8List data,
    required AppleFragmentInfo info,
    required int cryptBlocks,
    required int skipBlocks,
    Uint8List? constantIv,
  });

  void dispose();
}

class Aes128CbcTemplate implements AppleTemplateDecryptor {
  const Aes128CbcTemplate({required this.key, required this.iv});

  factory Aes128CbcTemplate.fromJson(Map<String, dynamic> data) {
    final arch = (data['arch']?.toString() ?? '').trim().toLowerCase();
    if (arch.isNotEmpty && arch != 'aes128cbc') {
      throw AppleCbcsException('暂不支持该 Apple Music 密钥模板（arch=$arch）');
    }
    final keyText = data['key']?.toString().trim() ?? '';
    final ivText = data['iv']?.toString().trim() ?? '';
    final Uint8List key;
    final Uint8List iv;
    try {
      key = Uint8List.fromList(base64.decode(keyText));
      iv = Uint8List.fromList(base64.decode(ivText));
    } catch (_) {
      throw const AppleCbcsException('Apple Music 密钥模板 Base64 无效');
    }
    if (key.length != 16 || (iv.length != 8 && iv.length != 16)) {
      throw const AppleCbcsException('Apple Music 密钥模板长度无效');
    }
    return Aes128CbcTemplate(key: key, iv: iv);
  }

  final Uint8List key;
  final Uint8List iv;

  Uint8List get fullIv {
    if (iv.length == 16) return iv;
    final padded = Uint8List(16);
    padded.setRange(0, iv.length, iv);
    return padded;
  }

  @override
  Uint8List decryptFragmentSamples({
    required Uint8List data,
    required AppleFragmentInfo info,
    required int cryptBlocks,
    required int skipBlocks,
    Uint8List? constantIv,
  }) => decryptAppleFragmentSamples(
    data: data,
    info: info,
    template: this,
    cryptBlocks: cryptBlocks,
    skipBlocks: skipBlocks,
    constantIv: constantIv,
  );

  @override
  void dispose() {}
}

class AppleSegment {
  const AppleSegment({
    required this.uri,
    required this.start,
    required this.end,
    required this.keyUri,
  });

  final String uri;
  final int start;
  final int end;
  final String keyUri;
}

class ApplePlaylist {
  const ApplePlaylist({
    required this.fileUrl,
    required this.segments,
    required this.initStart,
    required this.initEnd,
  });

  final String fileUrl;
  final List<AppleSegment> segments;
  final int initStart;
  final int initEnd;
}

class AppleTrackMetadata {
  const AppleTrackMetadata({
    required this.timescale,
    required this.movieTimescale,
    required this.sampleRate,
    required this.frameLength,
    required this.codec,
    this.bitDepth,
    this.channels,
    this.descriptions = 1,
  });

  final int timescale;
  final int movieTimescale;
  final int sampleRate;
  final int frameLength;
  final String codec;
  final int? bitDepth;
  final int? channels;
  final int descriptions;

  bool get isAlac => codec == 'alac';
}

class TrexInfo {
  const TrexInfo({
    required this.defaultSampleSize,
    required this.defaultSampleDuration,
  });

  final int defaultSampleSize;
  final int defaultSampleDuration;
}

class AppleInitSegment {
  const AppleInitSegment({
    required this.ftyp,
    required this.moov,
    required this.trex,
    required this.ivSize,
    required this.cryptBlocks,
    required this.skipBlocks,
    required this.constantIv,
    required this.metadata,
  });

  final Uint8List ftyp;
  final Uint8List moov;
  final Map<int, TrexInfo> trex;
  final int ivSize;
  final int cryptBlocks;
  final int skipBlocks;
  final Uint8List? constantIv;
  final AppleTrackMetadata metadata;
}

class AppleSubsample {
  const AppleSubsample({required this.clearBytes, required this.protectedBytes});

  final int clearBytes;
  final int protectedBytes;
}

class AppleFragmentSample {
  const AppleFragmentSample({
    required this.offset,
    required this.size,
    required this.duration,
  });

  final int offset;
  final int size;
  final int duration;
}

class AppleFragmentInfo {
  const AppleFragmentInfo({
    required this.trackId,
    required this.moofStart,
    required this.payloadStart,
    required this.payloadSize,
    required this.samples,
    required this.ivs,
    required this.subsamples,
  });

  final int trackId;
  final int moofStart;
  final int payloadStart;
  final int payloadSize;
  final List<AppleFragmentSample> samples;
  final List<Uint8List?> ivs;
  final List<List<AppleSubsample>> subsamples;
}

class AppleSegmentIndex {
  const AppleSegmentIndex({
    required this.remoteStart,
    required this.sampleSizes,
    required this.sampleDurations,
  });

  final int remoteStart;
  final List<int> sampleSizes;
  final List<int> sampleDurations;
}

class AppleTrackFragment {
  const AppleTrackFragment({
    required this.remoteStart,
    required this.remoteEnd,
    required this.virtualStart,
    required this.bytes,
    required this.keyUri,
    this.sourceStart,
    this.moofOffset = 0,
  });

  final int remoteStart;
  final int remoteEnd;
  final int virtualStart;
  final int bytes;
  final String keyUri;
  final int? sourceStart;
  final int moofOffset;
}

class AppleTrackHeader {
  const AppleTrackHeader({
    required this.bytes,
    required this.totalSize,
    required this.fragments,
  });

  final Uint8List bytes;
  final int totalSize;
  final List<AppleTrackFragment> fragments;
}

final _keyUriPattern = RegExp(r'URI="([^"]+)"');
final _keyFormatPattern = RegExp(
  r'KEYFORMAT="com\.apple\.streamingkeydelivery"',
);
final _codecsPattern = RegExp(r'CODECS="([^"]+)"');
final _mapRangePattern = RegExp(r'BYTERANGE="([^"]+)"');

String? selectAppleVariantUrl(String playlistUrl, String text, String? codec) {
  final lines = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();
  final variants = <({String uri, String codecs})>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final uri = i + 1 < lines.length ? lines[i + 1] : '';
    if (uri.isEmpty || uri.startsWith('#')) continue;
    final codecs = _codecsPattern.firstMatch(line)?.group(1) ?? '';
    variants.add((uri: uri, codecs: codecs.toLowerCase()));
  }
  if (variants.isEmpty) return null;

  final normalizedCodec = codec?.trim().toLowerCase() ?? '';
  final preferred = variants.where((v) {
    if (normalizedCodec.contains('alac')) return v.codecs.contains('alac');
    if (normalizedCodec.contains('ec-3') || normalizedCodec.contains('atmos')) {
      return v.codecs.contains('ec-3');
    }
    if (normalizedCodec.contains('mp4a') || normalizedCodec.contains('aac')) {
      return v.codecs.contains('mp4a');
    }
    return false;
  }).firstOrNull;
  final selected = preferred ?? variants.first;
  final resolved = Uri.parse(playlistUrl).resolve(selected.uri);
  if (resolved.scheme != 'https' ||
      resolved.host.isEmpty ||
      resolved.userInfo.isNotEmpty) {
    throw const AppleCbcsException('Apple Music HLS 音轨地址无效');
  }
  return resolved.toString();
}

ApplePlaylist parseApplePlaylist(String playlistUrl, String text) {
  final baseUri = Uri.parse(playlistUrl);
  final segments = <AppleSegment>[];
  var keyUri = '';
  int? pendingLength;
  int? pendingOffset;
  var pending = false;
  var nextOffset = 0;
  int? initStart;
  int? initEnd;
  String? initUrl;

  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.startsWith('#EXT-X-MAP:')) {
      final uriMatch = _keyUriPattern.firstMatch(line)?.group(1);
      final rangeMatch = _mapRangePattern.firstMatch(line)?.group(1);
      if (uriMatch != null && rangeMatch != null) {
        final parts = rangeMatch.split('@');
        final length = int.tryParse(parts[0]);
        final start = parts.length > 1 ? (int.tryParse(parts[1]) ?? -1) : 0;
        if (length == null || length <= 0 || start < 0) {
          throw const AppleCbcsException('HLS 初始化段字节范围无效');
        }
        final endExclusive = start + length;
        final url = baseUri.resolve(uriMatch).toString();
        if (initStart != null &&
            (initStart != start ||
                initEnd != endExclusive - 1 ||
                initUrl != url)) {
          throw const AppleCbcsException('HLS 中途更换初始化段');
        }
        initStart = start;
        initEnd = endExclusive - 1;
        initUrl = url;
        if (segments.isEmpty) nextOffset = endExclusive;
      }
    } else if (line.startsWith('#EXT-X-KEY:')) {
      final uri = _keyUriPattern.firstMatch(line)?.group(1);
      if (uri != null &&
          (_keyFormatPattern.hasMatch(line) || uri.startsWith('skd://'))) {
        keyUri = uri;
      }
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      final value = line.substring('#EXT-X-BYTERANGE:'.length);
      final parts = value.split('@');
      pendingLength = int.tryParse(parts[0]);
      pendingOffset = parts.length > 1 ? (int.tryParse(parts[1]) ?? -1) : null;
      pending = true;
    } else if (line.isNotEmpty && !line.startsWith('#') && pending) {
      final length = pendingLength;
      final start = pendingOffset ?? nextOffset;
      if (length == null || length <= 0 || start < 0) {
        throw const AppleCbcsException('HLS 分片字节范围无效');
      }
      final end = start + length - 1;
      final uri = baseUri.resolve(line).toString();
      segments.add(AppleSegment(uri: uri, start: start, end: end, keyUri: keyUri));
      nextOffset = end + 1;
      pending = false;
      pendingLength = null;
      pendingOffset = null;
    }
  }

  if (segments.isEmpty) {
    throw const AppleCbcsException('HLS 没有可用的字节分片');
  }
  final fileUrl = segments.first.uri;
  if (segments.any((s) => s.uri != fileUrl)) {
    throw const AppleCbcsException('暂不支持多个独立音频文件组成的 HLS');
  }
  if (initUrl != null && initUrl != fileUrl) {
    throw const AppleCbcsException('HLS 初始化段与音频分片位于不同文件');
  }
  return ApplePlaylist(
    fileUrl: fileUrl,
    segments: segments,
    initStart: initStart ?? 0,
    initEnd: initEnd ?? (segments.first.start - 1),
  );
}

Uint8List decryptCbcsSample({
  required Uint8List sample,
  required Uint8List key,
  required Uint8List iv,
  List<AppleSubsample> subsamples = const [],
  int cryptBlocks = 0,
  int skipBlocks = 0,
}) {
  if (sample.isEmpty) return Uint8List(0);
  if (key.length != 16 || (iv.length != 8 && iv.length != 16)) {
    throw const AppleCbcsException('CBCS 密钥或 IV 长度无效');
  }
  final fullIv = iv.length == 16
      ? iv
      : (Uint8List(16)..setRange(0, iv.length, iv));

  if (subsamples.isEmpty) {
    return _decryptCbcsRegion(sample, key, fullIv, cryptBlocks, skipBlocks);
  }

  if (cryptBlocks == 0 && skipBlocks == 0 && subsamples.length > 1) {
    final ranges = <({int start, int length})>[];
    var totalEnc = 0;
    var cursor = 0;
    for (final sub in subsamples) {
      cursor += sub.clearBytes;
      final start = cursor;
      cursor += sub.protectedBytes;
      if (cursor > sample.length) {
        throw const AppleCbcsException('子样本范围越界');
      }
      ranges.add((start: start, length: sub.protectedBytes));
      totalEnc += sub.protectedBytes;
    }
    final compacted = Uint8List(totalEnc);
    var pos = 0;
    for (final range in ranges) {
      compacted.setRange(
        pos,
        pos + range.length,
        sample,
        range.start,
      );
      pos += range.length;
    }
    final aligned = (compacted.length ~/ 16) * 16;
    if (aligned > 0) {
      final decrypted = _cbcDecryptBlocks(key, fullIv, compacted, 0, aligned);
      compacted.setRange(0, aligned, decrypted);
    }
    final out = Uint8List.fromList(sample);
    pos = 0;
    for (final range in ranges) {
      out.setRange(range.start, range.start + range.length, compacted, pos);
      pos += range.length;
    }
    return out;
  }

  final out = Uint8List.fromList(sample);
  var cursor = 0;
  for (final sub in subsamples) {
    cursor += sub.clearBytes;
    final start = cursor;
    final end = start + sub.protectedBytes;
    if (end > sample.length) {
      throw const AppleCbcsException('子样本范围越界');
    }
    if (sub.protectedBytes > 0) {
      final region = Uint8List.sublistView(sample, start, end);
      final plain = _decryptCbcsRegion(
        region,
        key,
        fullIv,
        cryptBlocks,
        skipBlocks,
      );
      out.setRange(start, end, plain);
    }
    cursor = end;
  }
  return out;
}

Uint8List _decryptCbcsRegion(
  Uint8List region,
  Uint8List key,
  Uint8List iv,
  int cryptBlocks,
  int skipBlocks,
) {
  if (cryptBlocks == 0 || skipBlocks == 0) {
    final aligned = (region.length ~/ 16) * 16;
    if (aligned == 0) return Uint8List.fromList(region);
    final out = Uint8List.fromList(region);
    final plain = _cbcDecryptBlocks(key, iv, region, 0, aligned);
    out.setRange(0, aligned, plain);
    return out;
  }
  final out = Uint8List.fromList(region);
  final patternBytes = (cryptBlocks + skipBlocks) * 16;
  final cryptBytes = cryptBlocks * 16;
  var chainIv = iv;
  var index = 0;
  while (index < region.length) {
    final cryptEnd = index + cryptBytes < region.length
        ? index + cryptBytes
        : region.length;
    final aligned = ((cryptEnd - index) ~/ 16) * 16;
    if (aligned > 0) {
      final plain = _cbcDecryptBlocks(key, chainIv, region, index, aligned);
      out.setRange(index, index + aligned, plain);
      chainIv = region.sublist(index + aligned - 16, index + aligned);
    }
    index += patternBytes;
  }
  return out;
}

Uint8List _cbcDecryptBlocks(
  Uint8List key,
  Uint8List iv,
  Uint8List input,
  int offset,
  int length,
) {
  final cipher = CBCBlockCipher(AESEngine())
    ..init(false, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
  final output = Uint8List(length);
  for (var i = 0; i < length; i += 16) {
    cipher.processBlock(input, offset + i, output, i);
  }
  return output;
}

Uint8List decryptAppleFragmentSamples({
  required Uint8List data,
  required AppleFragmentInfo info,
  required Aes128CbcTemplate template,
  required int cryptBlocks,
  required int skipBlocks,
  Uint8List? constantIv,
}) {
  var total = 0;
  for (final sample in info.samples) {
    if (sample.size <= 0) {
      throw const AppleCbcsException('MP4 样本大小无效');
    }
    total += sample.size;
  }
  final out = Uint8List(total);
  var at = 0;
  for (var i = 0; i < info.samples.length; i++) {
    final sample = info.samples[i];
    if (sample.offset < 0 ||
        sample.size > data.length ||
        sample.offset > data.length - sample.size) {
      throw const AppleCbcsException('MP4 样本越界');
    }
    final cipher = Uint8List.sublistView(
      data,
      sample.offset,
      sample.offset + sample.size,
    );
    // ikun supplies the complete decryption material for each key URI. Its
    // aes128cbc template is keyed independently of senc/tenc IV metadata;
    // substituting either corrupts only CBC's first block in every sample.
    final subs = i < info.subsamples.length
        ? info.subsamples[i]
        : const <AppleSubsample>[];
    final plain = decryptCbcsSample(
      sample: cipher,
      key: template.key,
      iv: template.fullIv,
      subsamples: subs,
      cryptBlocks: cryptBlocks,
      skipBlocks: skipBlocks,
    );
    out.setRange(at, at + plain.length, plain);
    at += plain.length;
  }
  return out;
}

AppleInitSegment parseAppleInitSegment(Uint8List data) {
  final ftyp = readMp4Box(data, 0);
  if (ftyp.type != 'ftyp') {
    throw const AppleCbcsException('HLS 初始化段开头不是 ftyp');
  }
  final moov = readMp4Box(data, ftyp.end);
  if (moov.type != 'moov') {
    throw const AppleCbcsException('HLS 初始化段里没有 moov');
  }
  final transformed = _transformAppleInit(data, moov);
  final metadata = _readTrackMetadata(transformed);
  if (metadata.timescale <= 0) {
    throw const AppleCbcsException('moov 缺少 mdhd timescale');
  }
  final tencInfo = _readTenc(data, moov);
  return AppleInitSegment(
    ftyp: data.sublist(ftyp.start, ftyp.end),
    moov: transformed,
    trex: _readTrexTable(data, moov),
    ivSize: tencInfo.ivSize,
    cryptBlocks: tencInfo.cryptBlocks,
    skipBlocks: tencInfo.skipBlocks,
    constantIv: tencInfo.constantIv,
    metadata: metadata,
  );
}

({int ivSize, int cryptBlocks, int skipBlocks, Uint8List? constantIv})
_readTenc(Uint8List data, Mp4Box moov) {
  final tenc = findMp4Boxes(data, moov, 'tenc').firstOrNull;
  if (tenc == null) {
    return (ivSize: 0, cryptBlocks: 0, skipBlocks: 0, constantIv: null);
  }
  requireMp4Bytes(data, tenc.body, 8, tenc.end);
  final version = data[tenc.body] & 0xff;
  var cryptBlocks = 0;
  var skipBlocks = 0;
  if (version > 0) {
    final pattern = data[tenc.body + 5] & 0xff;
    cryptBlocks = (pattern >> 4) & 0x0f;
    skipBlocks = pattern & 0x0f;
  }
  final ivSize = data[tenc.body + 7] & 0xff;
  Uint8List? constantIv;
  if (ivSize == 0 && tenc.end - tenc.body >= 25) {
    final constIvSize = data[tenc.body + 24] & 0xff;
    if ((constIvSize == 8 || constIvSize == 16) &&
        tenc.end - tenc.body >= 25 + constIvSize) {
      constantIv = data.sublist(tenc.body + 25, tenc.body + 25 + constIvSize);
    }
  }
  return (
    ivSize: ivSize,
    cryptBlocks: cryptBlocks,
    skipBlocks: skipBlocks,
    constantIv: constantIv,
  );
}

Uint8List _transformAppleInit(Uint8List data, Mp4Box parent) {
  if (parent.type == 'pssh') return Uint8List(0);
  if ((parent.type == 'sbgp' || parent.type == 'sgpd') &&
      parent.end - parent.body >= 8) {
    final group = readFourCc(data, parent.body + 4, parent.end);
    if (group == 'seam' || group == 'seig') return Uint8List(0);
  }
  if (parent.type == 'enca') {
    requireMp4Bytes(data, parent.body, 28, parent.end);
    var format = 'mp4a';
    final body = <Uint8List>[data.sublist(parent.body, parent.body + 28)];
    for (final child in mp4Children(data, parent, parent.body + 28)) {
      if (child.type == 'sinf') {
        final frma = findMp4Boxes(data, child, 'frma').firstOrNull;
        if (frma != null) {
          format = readFourCc(data, frma.body, frma.end);
        }
      } else {
        final transformed = _transformAppleInit(data, child);
        if (transformed.isNotEmpty) body.add(transformed);
      }
    }
    return makeMp4Box(format, body);
  }
  if (parent.type == 'stsd') {
    requireMp4Bytes(data, parent.body, 8, parent.end);
    final entries = mp4Children(data, parent, parent.body + 8).toList();
    if (entries.isEmpty) {
      throw const AppleCbcsException('stsd 没有样本描述');
    }
    final header = Uint8List.fromList(data.sublist(parent.body, parent.body + 8));
    putU32(header, 4, entries.length);
    return makeMp4Box('stsd', [
      header,
      for (final entry in entries) _transformAppleInit(data, entry),
    ]);
  }
  if (kMp4Containers.contains(parent.type)) {
    final children = <Uint8List>[];
    for (final child in mp4Children(data, parent)) {
      final transformed = _transformAppleInit(data, child);
      if (transformed.isNotEmpty) children.add(transformed);
    }
    return makeMp4Box(parent.type, children);
  }
  return data.sublist(parent.start, parent.end);
}

AppleTrackMetadata _readTrackMetadata(Uint8List moov) {
  final root = readMp4Box(moov, 0);
  final stsd = findMp4Boxes(moov, root, 'stsd').firstOrNull;
  if (stsd == null) throw const AppleCbcsException('moov 里没有 stsd');
  final entries = mp4Children(moov, stsd, stsd.body + 8).toList();
  if (entries.isEmpty) throw const AppleCbcsException('stsd 没有样本描述');
  final entry = entries.first;
  requireMp4Bytes(moov, entry.body, 28, entry.end);
  final sampleRate = readU32(moov, entry.start + 32, entry.end) >> 16;
  final alacConfig = _findAlacConfig(moov, entry);
  final config = alacConfig == null
      ? null
      : _readAlacConfig(
          Uint8List.sublistView(moov, alacConfig.body, alacConfig.end),
        );
  return AppleTrackMetadata(
    timescale: _readTimescale(moov, root, 'mdhd'),
    movieTimescale: _readTimescale(moov, root, 'mvhd'),
    // The sample entry's 16.16 field cannot represent 96/192 kHz.
    sampleRate: config?.sampleRate ?? sampleRate,
    frameLength: config?.frameLength ?? 0,
    channels: config?.channels,
    bitDepth: config?.bitDepth,
    descriptions: entries.length,
    codec: entry.type,
  );
}

Mp4Box? _findAlacConfig(Uint8List data, Mp4Box entry) {
  for (final child in mp4Children(data, entry, entry.body + 28)) {
    if (child.type == 'alac') return child;
    if (child.type == 'wave') {
      for (final nested in mp4Children(data, child)) {
        if (nested.type == 'alac') return nested;
      }
    }
  }
  return null;
}

({int frameLength, int sampleRate, int bitDepth, int channels})?
_readAlacConfig(Uint8List body) {
  for (final offset in const [0, 4, 8, 12]) {
    if (offset + 24 > body.length) continue;
    final frameLength = readU32(body, offset);
    final bitDepth = body[offset + 5] & 0xff;
    final channels = body[offset + 9] & 0xff;
    final sampleRate = readU32(body, offset + 20);
    if (frameLength >= 1 &&
        frameLength <= 16384 &&
        channels >= 1 &&
        channels <= 8 &&
        bitDepth >= 16 &&
        bitDepth <= 32 &&
        sampleRate > 0) {
      return (
        frameLength: frameLength,
        sampleRate: sampleRate,
        bitDepth: bitDepth,
        channels: channels,
      );
    }
  }
  return null;
}

int _readTimescale(Uint8List data, Mp4Box moov, String type) {
  final box = type == 'mvhd'
      ? mp4Children(data, moov).where((c) => c.type == type).firstOrNull
      : findMp4Boxes(data, moov, type).firstOrNull;
  if (box == null) return 0;
  requireMp4Bytes(data, box.body, 1, box.end);
  final version = data[box.body] & 0xff;
  return readU32(data, box.body + (version == 1 ? 20 : 12), box.end);
}

Map<int, TrexInfo> _readTrexTable(Uint8List data, Mp4Box moov) {
  final table = <int, TrexInfo>{};
  for (final trex in findMp4Boxes(data, moov, 'trex')) {
    requireMp4Bytes(data, trex.body, 20, trex.end);
    table[readU32(data, trex.body + 4, trex.end)] = TrexInfo(
      defaultSampleDuration: readU32(data, trex.body + 12, trex.end),
      defaultSampleSize: readU32(data, trex.body + 16, trex.end),
    );
  }
  return table;
}

AppleFragmentInfo parseAppleFragment(
  Uint8List data,
  Mp4Box moof,
  Map<int, TrexInfo> trex,
  int ivSize,
  int base,
) {
  if (moof.type != 'moof') {
    throw const AppleCbcsException('Apple Music 分片起点不是 moof');
  }
  var next = readMp4BoxHeader(data, moof.end);
  while (next.type == 'emsg' || next.type == 'prft') {
    next = readMp4BoxHeader(data, next.end);
  }
  if (next.type != 'mdat') {
    throw const AppleCbcsException('moof 后缺少 mdat');
  }

  final samples = <AppleFragmentSample>[];
  final ivs = <Uint8List?>[];
  final subsamples = <List<AppleSubsample>>[];
  var trackId = 0;
  for (final traf in mp4Children(data, moof)) {
    if (traf.type != 'traf') continue;
    final info = _parseTraf(data, traf, trex, ivSize);
    if (info.truns.isEmpty) continue;
    trackId = info.trackId;
    var sampleIndex = 0;
    for (final trun in info.truns) {
      final origin = info.baseDataOffset ?? (base + moof.start);
      var offset = origin + trun.dataOffset - base;
      for (final sample in trun.samples) {
        samples.add(
          AppleFragmentSample(
            offset: offset,
            size: sample.size,
            duration: sample.duration,
          ),
        );
        ivs.add(sampleIndex < info.ivs.length ? info.ivs[sampleIndex] : null);
        subsamples.add(
          sampleIndex < info.subsamples.length
              ? info.subsamples[sampleIndex]
              : const [],
        );
        sampleIndex++;
        offset += sample.size;
      }
    }
  }
  return AppleFragmentInfo(
    trackId: trackId,
    moofStart: moof.start,
    payloadStart: next.body,
    payloadSize: next.end - next.body,
    samples: samples,
    ivs: ivs,
    subsamples: subsamples,
  );
}

class _MutableSample {
  _MutableSample(this.size, this.duration);
  int size;
  int duration;
}

class _TrunInfo {
  const _TrunInfo(this.dataOffset, this.samples);
  final int dataOffset;
  final List<_MutableSample> samples;
}

({
  int trackId,
  int? baseDataOffset,
  List<_TrunInfo> truns,
  List<Uint8List?> ivs,
  List<List<AppleSubsample>> subsamples,
})
_parseTraf(
  Uint8List data,
  Mp4Box traf,
  Map<int, TrexInfo> trex,
  int ivSize,
) {
  var trackId = 0;
  int? baseDataOffset;
  var defaultSampleSize = 0;
  var defaultSampleDuration = 0;
  final truns = <_TrunInfo>[];
  Mp4Box? senc;

  for (final child in mp4Children(data, traf)) {
    final limit = child.end;
    switch (child.type) {
      case 'tfhd':
        final flags = readU32(data, child.body, limit) & 0xffffff;
        trackId = readU32(data, child.body + 4, limit);
        var at = child.body + 8;
        if ((flags & 0x01) != 0) {
          baseDataOffset = readU64(data, at, limit);
          at += 8;
        }
        if ((flags & 0x02) != 0) at += 4;
        if ((flags & 0x08) != 0) {
          defaultSampleDuration = readU32(data, at, limit);
          at += 4;
        }
        if ((flags & 0x10) != 0) {
          defaultSampleSize = readU32(data, at, limit);
        }
      case 'trun':
        final flags = readU32(data, child.body, limit) & 0xffffff;
        final count = readU32(data, child.body + 4, limit);
        var at = child.body + 8;
        var dataOffset = 0;
        if ((flags & 0x01) != 0) {
          dataOffset = readI32(data, at, limit);
          at += 4;
        }
        if ((flags & 0x04) != 0) at += 4;
        final samples = <_MutableSample>[];
        for (var i = 0; i < count; i++) {
          var duration = 0;
          var size = 0;
          if ((flags & 0x100) != 0) {
            duration = readU32(data, at, limit);
            at += 4;
          }
          if ((flags & 0x200) != 0) {
            size = readU32(data, at, limit);
            at += 4;
          }
          if ((flags & 0x400) != 0) at += 4;
          if ((flags & 0x800) != 0) at += 4;
          samples.add(_MutableSample(size, duration));
        }
        truns.add(_TrunInfo(dataOffset, samples));
      case 'senc':
        senc = child;
      case 'uuid':
        if (child.end - child.body >= 16 &&
            bytesEqual(data, child.body, kPiffSencUuid, 16)) {
          senc = child;
        }
    }
  }

  final defaults = trex[trackId];
  if (defaultSampleSize == 0) {
    defaultSampleSize = defaults?.defaultSampleSize ?? 0;
  }
  if (defaultSampleDuration == 0) {
    defaultSampleDuration = defaults?.defaultSampleDuration ?? 0;
  }
  for (final trun in truns) {
    for (final sample in trun.samples) {
      if (sample.size == 0) sample.size = defaultSampleSize;
      if (sample.duration == 0) sample.duration = defaultSampleDuration;
    }
  }
  for (var i = 0; i + 1 < truns.length; i++) {
    final current = truns[i];
    if (current.samples.isEmpty || current.samples.every((s) => s.size > 0)) {
      continue;
    }
    final delta = truns[i + 1].dataOffset - current.dataOffset;
    if (delta >= 0 && delta % current.samples.length == 0) {
      final derived = delta ~/ current.samples.length;
      for (final sample in current.samples) {
        if (sample.size == 0) sample.size = derived;
      }
    }
  }

  var sampleCount = 0;
  for (final trun in truns) {
    sampleCount += trun.samples.length;
  }
  final parsedSenc = senc == null
      ? (
          ivs: List<Uint8List?>.filled(sampleCount, null),
          subsamples: List<List<AppleSubsample>>.filled(sampleCount, const []),
        )
      : _parseAppleSenc(data, senc, sampleCount, ivSize);

  return (
    trackId: trackId,
    baseDataOffset: baseDataOffset,
    truns: truns,
    ivs: parsedSenc.ivs,
    subsamples: parsedSenc.subsamples,
  );
}

({List<Uint8List?> ivs, List<List<AppleSubsample>> subsamples}) _parseAppleSenc(
  Uint8List data,
  Mp4Box box,
  int sampleCount,
  int ivSize,
) {
  final at = box.body + (box.type == 'uuid' ? 16 : 0);
  final limit = box.end;
  final flags = readU32(data, at, limit) & 0xffffff;
  final count = readU32(data, at + 4, limit);
  if (count != sampleCount) {
    throw const AppleCbcsException('senc 与 trun 样本数不一致');
  }
  final payloadStart = at + 8;
  final payloadLen = limit - payloadStart;

  if ((flags & 0x02) == 0) {
    if (payloadLen == 0) {
      return (
        ivs: List<Uint8List?>.filled(sampleCount, null),
        subsamples: List<List<AppleSubsample>>.filled(sampleCount, const []),
      );
    }
    final perSampleIv = sampleCount == 0 ? 0 : payloadLen ~/ sampleCount;
    if (sampleCount > 0 &&
        (payloadLen % sampleCount != 0 ||
            (perSampleIv != 8 && perSampleIv != 16))) {
      throw const AppleCbcsException('senc IV 长度无效');
    }
    final ivs = <Uint8List?>[];
    var cursor = payloadStart;
    for (var i = 0; i < sampleCount; i++) {
      ivs.add(data.sublist(cursor, cursor + perSampleIv));
      cursor += perSampleIv;
    }
    return (
      ivs: ivs,
      subsamples: List<List<AppleSubsample>>.filled(sampleCount, const []),
    );
  }

  final candidates = <int>{ivSize, 0, 8, 16};
  for (final candidate in candidates) {
    var cursor = payloadStart;
    final ivs = <Uint8List?>[];
    final subsamples = <List<AppleSubsample>>[];
    var valid = true;
    for (var i = 0; i < sampleCount; i++) {
      if (limit - cursor < candidate + 2) {
        valid = false;
        break;
      }
      ivs.add(candidate == 0 ? null : data.sublist(cursor, cursor + candidate));
      cursor += candidate;
      final subCount = readU16(data, cursor, limit);
      cursor += 2;
      if (limit - cursor < subCount * 6) {
        valid = false;
        break;
      }
      final list = <AppleSubsample>[];
      for (var j = 0; j < subCount; j++) {
        final clearBytes = readU16(data, cursor, limit);
        final protectedBytes = readU32(data, cursor + 2, limit);
        list.add(
          AppleSubsample(
            clearBytes: clearBytes,
            protectedBytes: protectedBytes,
          ),
        );
        cursor += 6;
      }
      subsamples.add(list);
    }
    if (valid && cursor == limit) {
      return (ivs: ivs, subsamples: subsamples);
    }
  }
  throw const AppleCbcsException('senc 子样本信息解析失败');
}

AppleTrackHeader buildAppleTrackHeader(
  AppleInitSegment init,
  List<AppleSegment> segments,
  List<AppleSegmentIndex> indexes,
) {
  if (segments.isEmpty || segments.length != indexes.length) {
    throw const AppleCbcsException('HLS 分片索引数量不一致');
  }
  final sampleSizes = <int>[];
  final sampleDurations = <int>[];
  final slotStarts = <int>[];
  final slotBytes = <int>[];
  var sampleBytes = 0;

  for (var i = 0; i < segments.length; i++) {
    final index = indexes[i];
    if (index.sampleSizes.isEmpty ||
        index.sampleSizes.length != index.sampleDurations.length) {
      throw const AppleCbcsException('HLS 分片样本表不一致');
    }
    slotStarts.add(sampleBytes);
    var bytes = 0;
    for (final s in index.sampleSizes) {
      if (s <= 0) throw const AppleCbcsException('HLS 分片样本大小无效');
      bytes += s;
    }
    slotBytes.add(bytes);
    sampleSizes.addAll(index.sampleSizes);
    sampleDurations.addAll(index.sampleDurations);
    sampleBytes += bytes;
  }

  if (sampleDurations.every((d) => d <= 0)) {
    if (init.metadata.frameLength <= 0) {
      throw AppleCbcsException(
        '分片没有样本时长，${init.metadata.codec} 也没有可用的帧长',
      );
    }
    sampleDurations.fillRange(
      0,
      sampleDurations.length,
      init.metadata.frameLength,
    );
  }
  var trackDuration = 0;
  for (final d in sampleDurations) {
    if (d <= 0) throw const AppleCbcsException('样本时长无效');
    trackDuration += d;
  }
  final movieDuration = _scaleDuration(
    trackDuration,
    init.metadata.movieTimescale,
    init.metadata.timescale,
  );

  final root = readMp4Box(init.moov, 0);
  final trak = _child(init.moov, root, 'trak');
  final mdia = _child(init.moov, trak, 'mdia');
  final minf = _child(init.moov, mdia, 'minf');
  final stbl = _child(init.moov, minf, 'stbl');
  final stsd = _child(init.moov, stbl, 'stsd');
  final mvhd = _child(init.moov, root, 'mvhd');
  final tkhd = _child(init.moov, trak, 'tkhd');
  final mdhd = _child(init.moov, mdia, 'mdhd');

  final stsdBytes = singleChunkAudioDescription(init.moov, stsd);
  final mdiaExtra = [
    for (final c in mp4Children(init.moov, mdia))
      if (c.type != 'mdhd' && c.type != 'minf')
        init.moov.sublist(c.start, c.end),
  ];
  final minfExtra = [
    for (final c in mp4Children(init.moov, minf))
      if (c.type != 'stbl') init.moov.sublist(c.start, c.end),
  ];

  Uint8List buildMoov(List<int> offsets) {
    final runs = <({int count, int duration})>[];
    for (final d in sampleDurations) {
      if (runs.isNotEmpty && runs.last.duration == d) {
        final last = runs.removeLast();
        runs.add((count: last.count + 1, duration: d));
      } else {
        runs.add((count: 1, duration: d));
      }
    }
    final stts = fullMp4Box('stts', [
      u32Bytes(runs.length),
      for (final run in runs) ...[u32Bytes(run.count), u32Bytes(run.duration)],
    ]);
    final stsz = fullMp4Box('stsz', [
      u32Bytes(0),
      u32Bytes(sampleSizes.length),
      for (final s in sampleSizes) u32Bytes(s),
    ]);
    final stsc = fullMp4Box('stsc', [
      u32Bytes(1),
      u32Bytes(1),
      u32Bytes(1),
      u32Bytes(1),
    ]);
    final stco = fullMp4Box('stco', [
      u32Bytes(offsets.length),
      for (final o in offsets) u32Bytes(o),
    ]);
    final builtStbl = makeMp4Box('stbl', [stsdBytes, stts, stsz, stsc, stco]);
    final builtMinf = makeMp4Box('minf', [...minfExtra, builtStbl]);
    final builtMdia = makeMp4Box('mdia', [
      _withDuration(init.moov, mdhd, trackDuration),
      ...mdiaExtra,
      builtMinf,
    ]);
    final builtTrak = makeMp4Box('trak', [
      _withDuration(init.moov, tkhd, movieDuration),
      builtMdia,
    ]);
    return makeMp4Box('moov', [
      _withDuration(init.moov, mvhd, movieDuration),
      builtTrak,
    ]);
  }

  final probe = buildMoov(List<int>.filled(sampleSizes.length, 0));
  final mdatHeader = makeMp4Box('mdat', const []);
  final base = init.ftyp.length + probe.length + mdatHeader.length;
  final totalSize = base + sampleBytes;
  if (totalSize > 0xffffffff) {
    throw const AppleCbcsException('Apple Music 曲目过大，超出 32 位偏移');
  }
  putU32(mdatHeader, 0, sampleBytes + mdatHeader.length);

  final offsets = List<int>.filled(sampleSizes.length, 0);
  var cursor = base;
  for (var i = 0; i < sampleSizes.length; i++) {
    offsets[i] = cursor;
    cursor += sampleSizes[i];
  }
  final builtMoov = buildMoov(offsets);
  if (builtMoov.length != probe.length) {
    throw const AppleCbcsException('合成 moov 长度不稳定');
  }

  final fragments = [
    for (var i = 0; i < segments.length; i++)
      AppleTrackFragment(
        remoteStart: indexes[i].remoteStart,
        remoteEnd: segments[i].end,
        virtualStart: base + slotStarts[i],
        bytes: slotBytes[i],
        keyUri: segments[i].keyUri,
        sourceStart: segments[i].start,
        moofOffset: indexes[i].remoteStart - segments[i].start,
      ),
  ];

  return AppleTrackHeader(
    bytes: concatBytes([init.ftyp, builtMoov, mdatHeader]),
    totalSize: totalSize,
    fragments: fragments,
  );
}

Mp4Box _child(Uint8List data, Mp4Box parent, String type) =>
    mp4Children(data, parent).where((c) => c.type == type).firstOrNull ??
    (throw AppleCbcsException('${parent.type} 里没有 $type'));

Uint8List _withDuration(Uint8List data, Mp4Box target, int duration) {
  requireMp4Bytes(data, target.body, 1, target.end);
  final out = data.sublist(target.start, target.end);
  final version = data[target.body] & 0xff;
  final offset = switch (target.type) {
    'mvhd' || 'mdhd' => target.body + (version == 1 ? 24 : 16),
    'tkhd' => target.body + (version == 1 ? 28 : 20),
    _ => throw AppleCbcsException('不支持改写 ${target.type} 的时长'),
  };
  if (version == 1) {
    requireMp4Bytes(data, offset, 8, target.end);
    putU64(out, offset - target.start, duration);
  } else {
    requireMp4Bytes(data, offset, 4, target.end);
    putU32(out, offset - target.start, duration);
  }
  return out;
}

int _scaleDuration(int duration, int movieTimescale, int timescale) {
  if (movieTimescale <= 0) return duration;
  final num = BigInt.from(duration) * BigInt.from(movieTimescale);
  final den = BigInt.from(timescale);
  final q = num ~/ den;
  final r = num.remainder(den);
  final rounded = (r << 1) >= den ? q + BigInt.one : q;
  return rounded.toInt();
}
