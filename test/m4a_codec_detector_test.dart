import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'package:cy_shine_music/core/services/m4a_codec_detector.dart';

List<int> _u32(int value) => [
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

List<int> _u64(int value) => [
  (value >> 56) & 0xFF,
  (value >> 48) & 0xFF,
  (value >> 40) & 0xFF,
  (value >> 32) & 0xFF,
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

List<int> _box(String type, List<int> payload, {bool largeSize = false}) {
  final typeBytes = type.codeUnits;
  if (largeSize) {
    final total = 16 + payload.length;
    return [..._u32(1), ...typeBytes, ..._u64(total), ...payload];
  }
  final total = 8 + payload.length;
  return [..._u32(total), ...typeBytes, ...payload];
}

List<int> _audioSampleEntry(String format, {List<int> children = const []}) {
  // SampleEntry (8 bytes) + AudioSampleEntry v0 (20 bytes) = 28 bytes payload
  final fixed = List<int>.filled(28, 0);
  fixed[7] = 1; // data_reference_index = 1
  return _box(format, [...fixed, ...children]);
}

List<int> _esdsBox(int objectTypeIndication) {
  // FullBox version/flags (4) + ES_Descriptor (0x03) + DecoderConfigDescriptor (0x04)
  final decoderConfig = [
    0x04,
    0x0D, // length = 13
    objectTypeIndication,
    0x15, // streamType audio
    0x00, 0x00, 0x00, // bufferSizeDB
    0x00, 0x04, 0xE2, 0x00, // maxBitrate
    0x00, 0x03, 0xE8, 0x00, // avgBitrate
  ];
  final esDescriptor = [
    0x03,
    3 + decoderConfig.length,
    0x00, 0x01, // ES_ID
    0x00, // flags
    ...decoderConfig,
  ];
  return _box('esds', [0, 0, 0, 0, ...esDescriptor]);
}

List<int> _trakWithEntries(List<List<int>> entries) {
  final stsdPayload = [
    0, 0, 0, 0, // version/flags
    ..._u32(entries.length),
    for (final entry in entries) ...entry,
  ];
  final stsd = _box('stsd', stsdPayload);
  final stbl = _box('stbl', stsd);
  final minf = _box('minf', stbl);
  final mdia = _box('mdia', minf);
  return _box('trak', mdia);
}

Uint8List _buildMp4(List<List<int>> topBoxes) {
  return Uint8List.fromList([for (final b in topBoxes) ...b]);
}

void main() {
  group('M4A codec detector', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cyshine-m4a-codec-');
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    test('recognizes container extensions', () {
      expect(isM4aContainerExtension('m4a'), isTrue);
      expect(isM4aContainerExtension('.M4A'), isTrue);
      expect(isM4aContainerExtension('mp4'), isTrue);
      expect(isM4aContainerExtension('m4b'), isTrue);
      expect(isM4aContainerExtension('flac'), isFalse);
      expect(isM4aContainerExtension('mp3'), isFalse);
    });

    test('detects ALAC when moov precedes mdat', () async {
      final path = p.join(tempDir.path, 'alac_faststart.m4a');
      final bytes = _buildMp4([
        _box('ftyp', 'M4A '.codeUnits),
        _box('moov', _trakWithEntries([_audioSampleEntry('alac')])),
        _box('mdat', List<int>.filled(128, 0xAA)),
      ]);
      await File(path).writeAsBytes(bytes);

      expect(await detectM4aAudioCodec(path), 'alac');
    });

    test('detects ALAC when mdat precedes moov', () async {
      final path = p.join(tempDir.path, 'alac_tail_moov.m4a');
      final bytes = _buildMp4([
        _box('ftyp', 'M4A '.codeUnits),
        _box('mdat', List<int>.filled(256, 0xBB)),
        _box('moov', _trakWithEntries([_audioSampleEntry('alac')])),
      ]);
      await File(path).writeAsBytes(bytes);

      expect(await detectM4aAudioCodec(path), 'alac');
    });

    test('detects AAC for mp4a with AAC esds and without esds', () async {
      final withEsds = p.join(tempDir.path, 'aac_esds.m4a');
      await File(withEsds).writeAsBytes(
        _buildMp4([
          _box('ftyp', 'M4A '.codeUnits),
          _box(
            'moov',
            _trakWithEntries([
              _audioSampleEntry('mp4a', children: _esdsBox(0x40)),
            ]),
          ),
        ]),
      );

      final withoutEsds = p.join(tempDir.path, 'aac_bare.m4a');
      await File(withoutEsds).writeAsBytes(
        _buildMp4([
          _box('ftyp', 'M4A '.codeUnits),
          _box('moov', _trakWithEntries([_audioSampleEntry('mp4a')])),
        ]),
      );

      expect(await detectM4aAudioCodec(withEsds), 'aac');
      expect(await detectM4aAudioCodec(withoutEsds), 'aac');
    });

    test('skips non-audio trak before ALAC audio trak', () async {
      final path = p.join(tempDir.path, 'multi_trak.m4a');
      final videoTrak = _trakWithEntries([_box('mp4v', List<int>.filled(28, 0))]);
      final audioTrak = _trakWithEntries([_audioSampleEntry('alac')]);
      await File(path).writeAsBytes(
        _buildMp4([
          _box('ftyp', 'M4A '.codeUnits),
          _box('moov', [...videoTrak, ...audioTrak]),
        ]),
      );

      expect(await detectM4aAudioCodec(path), 'alac');
    });

    test('supports 64-bit largesize boxes before moov', () async {
      final path = p.join(tempDir.path, 'largesize.m4a');
      await File(path).writeAsBytes(
        _buildMp4([
          _box('ftyp', 'M4A '.codeUnits),
          _box('mdat', List<int>.filled(64, 0xCC), largeSize: true),
          _box('moov', _trakWithEntries([_audioSampleEntry('alac')])),
        ]),
      );

      expect(await detectM4aAudioCodec(path), 'alac');
    });

    test('returns null cleanly for truncated or non-MP4 files', () async {
      final invalid = p.join(tempDir.path, 'invalid.m4a');
      await File(invalid).writeAsString('not-an-mp4-file');

      final empty = p.join(tempDir.path, 'empty.m4a');
      await File(empty).writeAsBytes(const []);

      expect(await detectM4aAudioCodec(invalid), isNull);
      expect(await detectM4aAudioCodec(empty), isNull);
      expect(await detectM4aAudioCodec(p.join(tempDir.path, 'missing.m4a')), isNull);
    });
  });
}
