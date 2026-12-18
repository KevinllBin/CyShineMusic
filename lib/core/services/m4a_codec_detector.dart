import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

const int _maxBoxesPerContainer = 512;
const int _maxStsdEntries = 16;

bool isM4aContainerExtension(String extension) {
  final normalized = extension.trim().toLowerCase().replaceFirst('.', '');
  return normalized == 'm4a' || normalized == 'mp4' || normalized == 'm4b';
}

/// Probes an ISO BMFF (`.m4a`/`.mp4`/`.m4b`) container to distinguish lossless
/// ALAC from lossy AAC (or other embedded audio sample formats).
Future<String?> detectM4aAudioCodec(String path) async {
  final trimmed = path.trim();
  if (trimmed.isEmpty || Uri.tryParse(trimmed)?.scheme == 'content') {
    return null;
  }
  return Isolate.run(() => detectM4aAudioCodecSync(trimmed));
}

String? detectM4aAudioCodecSync(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty || Uri.tryParse(trimmed)?.scheme == 'content') {
    return null;
  }
  RandomAccessFile? raf;
  try {
    final file = File(trimmed);
    if (!file.existsSync()) return null;
    raf = file.openSync(mode: FileMode.read);
    final fileLength = raf.lengthSync();
    if (fileLength < 8) return null;

    final moov = _findChildBox(raf, 0, fileLength, 'moov');
    if (moov == null) return null;

    return _inspectMoov(raf, moov.payloadStart, moov.end);
  } catch (_) {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
}

class _IsoBox {
  const _IsoBox({
    required this.type,
    required this.payloadStart,
    required this.end,
  });

  final String type;
  final int payloadStart;
  final int end;
}

_IsoBox? _readBoxHeader(RandomAccessFile raf, int pos, int end) {
  if (pos < 0 || pos + 8 > end) return null;
  raf.setPositionSync(pos);
  final header = raf.readSync(8);
  if (header.length < 8) return null;

  final data = ByteData.sublistView(header);
  final size32 = data.getUint32(0, Endian.big);
  final type = String.fromCharCodes(header.sublist(4, 8));

  int headerSize;
  int boxSize;
  if (size32 == 0) {
    headerSize = 8;
    boxSize = end - pos;
  } else if (size32 == 1) {
    if (pos + 16 > end) return null;
    final ext = raf.readSync(8);
    if (ext.length < 8) return null;
    headerSize = 16;
    boxSize = ByteData.sublistView(ext).getUint64(0, Endian.big);
  } else {
    headerSize = 8;
    boxSize = size32;
  }

  if (boxSize < headerSize || pos + boxSize > end) return null;
  return _IsoBox(
    type: type,
    payloadStart: pos + headerSize,
    end: pos + boxSize,
  );
}

_IsoBox? _findChildBox(
  RandomAccessFile raf,
  int start,
  int end,
  String targetType,
) {
  var pos = start;
  for (var i = 0; i < _maxBoxesPerContainer && pos + 8 <= end; i++) {
    final box = _readBoxHeader(raf, pos, end);
    if (box == null) return null;
    if (box.type == targetType) return box;
    if (box.end <= pos) return null;
    pos = box.end;
  }
  return null;
}

String? _inspectMoov(RandomAccessFile raf, int start, int end) {
  var pos = start;
  for (var i = 0; i < _maxBoxesPerContainer && pos + 8 <= end; i++) {
    final box = _readBoxHeader(raf, pos, end);
    if (box == null) return null;
    if (box.type == 'trak') {
      final codec = _inspectTrak(raf, box.payloadStart, box.end);
      if (codec != null) return codec;
    }
    if (box.end <= pos) return null;
    pos = box.end;
  }
  return null;
}

String? _inspectTrak(RandomAccessFile raf, int start, int end) {
  final mdia = _findChildBox(raf, start, end, 'mdia');
  if (mdia == null) return null;
  final minf = _findChildBox(raf, mdia.payloadStart, mdia.end, 'minf');
  if (minf == null) return null;
  final stbl = _findChildBox(raf, minf.payloadStart, minf.end, 'stbl');
  if (stbl == null) return null;
  final stsd = _findChildBox(raf, stbl.payloadStart, stbl.end, 'stsd');
  if (stsd == null) return null;
  return _inspectStsd(raf, stsd.payloadStart, stsd.end);
}

String? _inspectStsd(RandomAccessFile raf, int payloadStart, int end) {
  // stsd FullBox header: 4 bytes version/flags + 4 bytes entryCount
  if (payloadStart + 8 > end) return null;
  raf.setPositionSync(payloadStart + 4);
  final countBytes = raf.readSync(4);
  if (countBytes.length < 4) return null;
  final rawCount = ByteData.sublistView(countBytes).getUint32(0, Endian.big);
  final entryCount = rawCount < _maxStsdEntries ? rawCount : _maxStsdEntries;

  var pos = payloadStart + 8;
  for (var i = 0; i < entryCount && pos + 8 <= end; i++) {
    final entry = _readBoxHeader(raf, pos, end);
    if (entry == null) return null;
    final codec = _inspectSampleEntry(raf, entry);
    if (codec != null) return codec;
    if (entry.end <= pos) return null;
    pos = entry.end;
  }
  return null;
}

String? _inspectSampleEntry(RandomAccessFile raf, _IsoBox entry) {
  switch (entry.type) {
    case 'alac':
      return 'alac';
    case 'fLaC':
      return 'flac';
    case 'Opus':
      return 'opus';
    case 'mp4a':
      return _inspectMp4a(raf, entry.payloadStart, entry.end);
    case 'enca':
      return _inspectEnca(raf, entry.payloadStart, entry.end);
    default:
      return null;
  }
}

int? _audioSampleEntryChildStart(
  RandomAccessFile raf,
  int entryPayloadStart,
  int end,
) {
  if (entryPayloadStart + 10 > end) return null;
  raf.setPositionSync(entryPayloadStart + 8);
  final versionBytes = raf.readSync(2);
  if (versionBytes.length < 2) return null;
  final version = ByteData.sublistView(versionBytes).getUint16(0, Endian.big);
  final fixedSize = switch (version) {
    0 => 28,
    1 => 44,
    2 => 64,
    _ => 28,
  };
  final childStart = entryPayloadStart + fixedSize;
  return childStart <= end ? childStart : null;
}

String _inspectMp4a(RandomAccessFile raf, int entryPayloadStart, int end) {
  final childStart = _audioSampleEntryChildStart(raf, entryPayloadStart, end);
  if (childStart == null) return 'aac';
  final esds = _findChildBox(raf, childStart, end, 'esds');
  if (esds == null) return 'aac';
  final objectType = _readEsdsObjectType(raf, esds.payloadStart, esds.end);
  if (objectType == 0x69 || objectType == 0x6B) {
    return 'mp3';
  }
  return 'aac';
}

String? _inspectEnca(RandomAccessFile raf, int entryPayloadStart, int end) {
  final childStart = _audioSampleEntryChildStart(raf, entryPayloadStart, end);
  if (childStart == null) return null;
  final sinf = _findChildBox(raf, childStart, end, 'sinf');
  if (sinf == null) return null;
  final frma = _findChildBox(raf, sinf.payloadStart, sinf.end, 'frma');
  if (frma == null || frma.payloadStart + 4 > frma.end) return null;
  raf.setPositionSync(frma.payloadStart);
  final formatBytes = raf.readSync(4);
  if (formatBytes.length < 4) return null;
  final original = String.fromCharCodes(formatBytes);
  return switch (original) {
    'alac' => 'alac',
    'mp4a' => 'aac',
    'fLaC' => 'flac',
    'Opus' => 'opus',
    _ => null,
  };
}

int? _readEsdsObjectType(RandomAccessFile raf, int payloadStart, int end) {
  // esds FullBox: 4 bytes version/flags followed by ES_Descriptor
  final len = end - payloadStart;
  if (len <= 4 || len > 4096) return null;
  raf.setPositionSync(payloadStart);
  final bytes = raf.readSync(len);
  if (bytes.length <= 4) return null;

  var offset = 4;
  while (offset < bytes.length) {
    final tag = bytes[offset++];
    final descLen = _readDescriptorLength(bytes, offset);
    if (descLen == null) return null;
    offset = descLen.nextOffset;

    if (tag == 0x03) {
      // ES_Descriptor: ES_ID (2) + flags (1) + optional fields
      if (offset + 3 > bytes.length) return null;
      final flags = bytes[offset + 2];
      offset += 3;
      if ((flags & 0x80) != 0) offset += 2; // dependsOn_ES_ID
      if ((flags & 0x40) != 0) {
        if (offset >= bytes.length) return null;
        offset += 1 + bytes[offset]; // URLlength + URLstring
      }
      if ((flags & 0x20) != 0) offset += 2; // OCR_ES_Id
    } else if (tag == 0x04) {
      // DecoderConfigDescriptor: first byte is objectTypeIndication
      if (offset >= bytes.length) return null;
      return bytes[offset];
    } else {
      offset += descLen.length;
    }
  }
  return null;
}

({int length, int nextOffset})? _readDescriptorLength(
  Uint8List bytes,
  int start,
) {
  var length = 0;
  var offset = start;
  for (var i = 0; i < 4; i++) {
    if (offset >= bytes.length) return null;
    final byte = bytes[offset++];
    length = (length << 7) | (byte & 0x7F);
    if ((byte & 0x80) == 0) {
      return (length: length, nextOffset: offset);
    }
  }
  return null;
}
