import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:test/test.dart';

import 'package:cy_shine_music/core/music_sources/apple_cbcs_decoder.dart';
import 'package:cy_shine_music/core/music_sources/apple_cbcs_stream_server.dart';
import 'package:cy_shine_music/core/music_sources/mp4_box.dart';
import 'package:cy_shine_music/core/music_sources/temari_ffi_decryptor.dart';

Uint8List _cbcEncrypt(Uint8List key, Uint8List iv, Uint8List plain) {
  final out = Uint8List.fromList(plain);
  final aligned = (plain.length ~/ 16) * 16;
  if (aligned == 0) return out;
  final cipher = CBCBlockCipher(AESEngine())
    ..init(true, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
  for (var i = 0; i < aligned; i += 16) {
    cipher.processBlock(plain, i, out, i);
  }
  return out;
}

Uint8List _u64Bytes(int value) {
  final out = Uint8List(8);
  for (var i = 0; i < 8; i++) {
    out[i] = (value >> (56 - i * 8)) & 0xff;
  }
  return out;
}

Uint8List _buildFragment({
  required List<Uint8List> encryptedSamples,
  required int duration,
  required int baseOffset,
  Uint8List? prefix,
}) {
  final tfhd = fullMp4Box(
    'tfhd',
    [u32Bytes(1), _u64Bytes(baseOffset)],
    flags: 0x01,
  );
  final sampleEntries = <Uint8List>[];
  for (final s in encryptedSamples) {
    sampleEntries.add(u32Bytes(duration));
    sampleEntries.add(u32Bytes(s.length));
  }
  final mdatPayload = concatBytes(encryptedSamples);
  Uint8List buildMoof(int dataOffset) {
    final trun = fullMp4Box(
      'trun',
      [u32Bytes(encryptedSamples.length), u32Bytes(dataOffset), ...sampleEntries],
      flags: 0x000301,
    );
    final traf = makeMp4Box('traf', [tfhd, trun]);
    return makeMp4Box('moof', [fullMp4Box('mfhd', [u32Bytes(1)]), traf]);
  }

  final probe = buildMoof(0);
  final dataOffset = (prefix?.length ?? 0) + probe.length + 8;
  final moof = buildMoof(dataOffset);
  final mdat = makeMp4Box('mdat', [mdatPayload]);
  return concatBytes([?prefix, moof, mdat]);
}

Uint8List _buildInit({
  required int timescale,
  required int movieTimescale,
  required int sampleRate,
  int cryptBlocks = 0,
  int skipBlocks = 0,
}) {
  final ftyp = makeMp4Box('ftyp', [
    Uint8List.fromList('iso5'.codeUnits),
    u32Bytes(1),
    Uint8List.fromList('iso5'.codeUnits),
  ]);
  final tencBody = Uint8List(24);
  tencBody[0] = cryptBlocks > 0 ? 1 : 0;
  tencBody[5] = ((cryptBlocks & 0x0f) << 4) | (skipBlocks & 0x0f);
  tencBody[6] = 1;
  tencBody[7] = 0; // constant IV from template
  final sinf = makeMp4Box('sinf', [
    makeMp4Box('frma', [Uint8List.fromList('alac'.codeUnits)]),
    makeMp4Box('schm', [
      Uint8List(4),
      Uint8List.fromList('cbcs'.codeUnits),
      u32Bytes(0x00010000),
    ]),
    makeMp4Box('schi', [makeMp4Box('tenc', [tencBody])]),
  ]);
  final alacConfig = Uint8List(28);
  putU32(alacConfig, 4, 4096); // frameLength
  alacConfig[9] = 16; // bitDepth
  alacConfig[13] = 2; // channels
  putU32(alacConfig, 24, sampleRate);
  final encaHeader = Uint8List(28);
  putU32(encaHeader, 24, sampleRate << 16);
  final enca = makeMp4Box('enca', [
    encaHeader,
    makeMp4Box('alac', [alacConfig]),
    sinf,
  ]);
  final stsd = fullMp4Box('stsd', [u32Bytes(1), enca]);
  final stbl = makeMp4Box('stbl', [stsd]);
  final minf = makeMp4Box('minf', [stbl]);
  final mdhdBody = Uint8List(20);
  putU32(mdhdBody, 8, timescale);
  final mdhd = fullMp4Box('mdhd', [mdhdBody]);
  final mdia = makeMp4Box('mdia', [mdhd, minf]);
  final tkhdBody = Uint8List(80);
  putU32(tkhdBody, 8, 1); // track_id
  final tkhd = fullMp4Box('tkhd', [tkhdBody]);
  final trak = makeMp4Box('trak', [tkhd, mdia]);
  final mvhdBody = Uint8List(96);
  putU32(mvhdBody, 8, movieTimescale);
  final mvhd = fullMp4Box('mvhd', [mvhdBody]);
  final trex = fullMp4Box('trex', [
    u32Bytes(1),
    u32Bytes(1),
    u32Bytes(0),
    u32Bytes(0),
    u32Bytes(0),
  ]);
  final mvex = makeMp4Box('mvex', [trex]);
  final moov = makeMp4Box('moov', [mvhd, trak, mvex]);
  return concatBytes([ftyp, moov]);
}

Future<({Uint8List bytes, int status, String? contentRange})> _get(
  String url, {
  String method = 'GET',
  String? range,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final resp = await req.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp) {
      builder.add(chunk);
    }
    return (
      bytes: builder.takeBytes(),
      status: resp.statusCode,
      contentRange: resp.headers.value(HttpHeaders.contentRangeHeader),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  final key = Uint8List.fromList(List.generate(16, (i) => 0x20 + i));
  final iv = Uint8List.fromList(List.generate(16, (i) => 0x40 + i));

  test('selectAppleVariantUrl and parseApplePlaylist handle master and byte ranges', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=256000,CODECS="mp4a.40.2"
aac/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1600000,CODECS="alac"
alac/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=768000,CODECS="ec-3"
atmos/index.m3u8
''';
    expect(
      selectAppleVariantUrl('https://cdn.example/master.m3u8', master, 'alac'),
      'https://cdn.example/alac/index.m3u8',
    );
    expect(
      selectAppleVariantUrl('https://cdn.example/master.m3u8', master, 'ec-3'),
      'https://cdn.example/atmos/index.m3u8',
    );
    expect(
      selectAppleVariantUrl('https://cdn.example/master.m3u8', master, 'mp4a.40.2'),
      'https://cdn.example/aac/index.m3u8',
    );

    const media = '''
#EXTM3U
#EXT-X-MAP:URI="track.mp4",BYTERANGE="500@0"
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://itunes.apple.com/P000000000/s1/e1",KEYFORMAT="com.apple.streamingkeydelivery"
#EXT-X-BYTERANGE:100@500
track.mp4
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://itunes.apple.com/p123/c1",KEYFORMAT="com.apple.streamingkeydelivery"
#EXT-X-BYTERANGE:80
track.mp4
''';
    final playlist = parseApplePlaylist('https://cdn.example/alac/index.m3u8', media);
    expect(playlist.initStart, 0);
    expect(playlist.initEnd, 499);
    expect(playlist.segments, hasLength(2));
    expect(playlist.segments[0].start, 500);
    expect(playlist.segments[0].end, 599);
    expect(playlist.segments[1].start, 600);
    expect(playlist.segments[1].end, 679);
    expect(playlist.segments[1].keyUri, 'skd://itunes.apple.com/p123/c1');
  });

  test('decryptCbcsSample handles unpatterned, trailing clear, multi-subsample, and patterned', () {
    // 1) Unpatterned with trailing <16 bytes
    final plain = Uint8List.fromList(List.generate(39, (i) => i + 1));
    final enc = _cbcEncrypt(key, iv, plain);
    expect(
      decryptCbcsSample(sample: enc, key: key, iv: iv),
      plain,
    );

    // 2) Unpatterned multi-subsample spanning a 16-byte block boundary
    final compacted = concatBytes([
      plain.sublist(5, 13), // 8 encrypted
      plain.sublist(17, 33), // 16 encrypted (spans block boundary)
      plain.sublist(35, 39), // 4 encrypted (total 28 bytes; last 12 bytes clear)
    ]);
    final encPart = _cbcEncrypt(key, iv, compacted);
    final multiSample = Uint8List.fromList(plain);
    multiSample.setRange(5, 13, encPart, 0);
    multiSample.setRange(17, 33, encPart, 8);
    multiSample.setRange(35, 39, encPart, 24);
    final decryptedMulti = decryptCbcsSample(
      sample: multiSample,
      key: key,
      iv: iv,
      subsamples: const [
        AppleSubsample(clearBytes: 5, protectedBytes: 8),
        AppleSubsample(clearBytes: 4, protectedBytes: 16),
        AppleSubsample(clearBytes: 2, protectedBytes: 4),
      ],
    );
    expect(decryptedMulti, plain);

    // 3) Patterned (1 crypt block, 1 skip block)
    final patPlain = Uint8List.fromList(List.generate(64, (i) => (i * 3) & 0xff));
    final patEnc = Uint8List.fromList(patPlain);
    final b0 = _cbcEncrypt(key, iv, patPlain.sublist(0, 16));
    final b2 = _cbcEncrypt(key, b0, patPlain.sublist(32, 48));
    patEnc.setRange(0, 16, b0);
    patEnc.setRange(32, 48, b2);
    expect(
      decryptCbcsSample(
        sample: patEnc,
        key: key,
        iv: iv,
        cryptBlocks: 1,
        skipBlocks: 1,
      ),
      patPlain,
    );
  });

  test('AppleCbcsStreamServer indexes fragments, decrypts CBCS, and serves exact Ranges', () async {
    final init = _buildInit(timescale: 44100, movieTimescale: 44100, sampleRate: 44100);
    final plain0 = Uint8List.fromList(List.generate(48, (i) => i + 10));
    final plain1 = Uint8List.fromList(List.generate(35, (i) => i + 60));
    final plain2 = Uint8List.fromList(List.generate(64, (i) => i + 100));
    final frag0 = _buildFragment(
      encryptedSamples: [_cbcEncrypt(key, iv, plain0)],
      duration: 4096,
      baseOffset: init.length,
    );
    final frag1 = _buildFragment(
      encryptedSamples: [_cbcEncrypt(key, iv, plain1)],
      duration: 4096,
      baseOffset: init.length + frag0.length,
      prefix: makeMp4Box('emsg', [u32Bytes(1)]),
    );
    final frag2 = _buildFragment(
      encryptedSamples: [_cbcEncrypt(key, iv, plain2)],
      duration: 4096,
      baseOffset: init.length + frag0.length + frag1.length,
    );
    final combined = concatBytes([init, frag0, frag1, frag2]);
    final m3u8 = '''
#EXTM3U
#EXT-X-MAP:URI="track.mp4",BYTERANGE="${init.length}@0"
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://itunes.apple.com/P123/c1",KEYFORMAT="com.apple.streamingkeydelivery"
#EXT-X-BYTERANGE:${frag0.length}@${init.length}
track.mp4
#EXT-X-BYTERANGE:${frag1.length}
track.mp4
#EXT-X-BYTERANGE:${frag2.length}
track.mp4
''';

    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      if (req.uri.path.endsWith('.m3u8')) {
        req.response.write(m3u8);
        await req.response.close();
        return;
      }
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
      final start = int.parse(match!.group(1)!);
      final end = int.parse(match.group(2)!).clamp(0, combined.length - 1);
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${combined.length}',
      );
      req.response.add(combined.sublist(start, end + 1));
      await req.response.close();
    });

    final server = AppleCbcsStreamServer();
    addTearDown(server.dispose);
    var templateCalls = 0;
    final url = await server.register(
      playlistUrl: 'http://127.0.0.1:${upstream.port}/media.m3u8',
      codec: 'alac',
      fetchTemplate: (uri) async {
        templateCalls++;
        expect(uri, 'skd://itunes.apple.com/P123/c1');
        return Aes128CbcTemplate.fromJson({
          'arch': 'aes128cbc',
          'key': base64.encode(key),
          'iv': base64.encode(iv),
        });
      },
    );
    expect(templateCalls, 1);

    final head = await _get(url, method: 'HEAD');
    expect(head.status, HttpStatus.ok);

    final full = await _get(url);
    expect(full.status, HttpStatus.ok);
    final ftyp = readMp4Box(full.bytes, 0);
    final moov = readMp4Box(full.bytes, ftyp.end);
    final mdat = readMp4Box(full.bytes, moov.end);
    expect(findMp4Boxes(full.bytes, moov, 'enca'), isEmpty);
    expect(findMp4Boxes(full.bytes, moov, 'sinf'), isEmpty);
    expect(findMp4Boxes(full.bytes, moov, 'alac'), isNotEmpty);

    final expectedSamples = concatBytes([plain0, plain1, plain2]);
    expect(full.bytes.sublist(mdat.body), expectedSamples);

    // Seek across fragment 1 -> fragment 2 boundary
    final seekStart = mdat.body + plain0.length + 12;
    final seekEnd = mdat.body + plain0.length + plain1.length + 20;
    final partial = await _get(url, range: 'bytes=$seekStart-$seekEnd');
    expect(partial.status, HttpStatus.partialContent);
    expect(partial.contentRange, 'bytes $seekStart-$seekEnd/${full.bytes.length}');
    expect(
      partial.bytes,
      expectedSamples.sublist(plain0.length + 12, plain0.length + plain1.length + 21),
    );

    final token = Uri.parse(url).pathSegments.first.split('.').first;
    await server.release(token);
    final afterRelease = await _get(url);
    expect(afterRelease.status, HttpStatus.notFound);
  });

  test('parseAppleTemplateDecryptor dispatches aes128cbc JSON', () {
    final decryptor = parseAppleTemplateDecryptor({
      'arch': 'aes128cbc',
      'key': base64.encode(key),
      'iv': base64.encode(iv),
    });
    expect(decryptor, isA<Aes128CbcTemplate>());
    decryptor.dispose();
  });

  test(
    'TemariFfiTemplate loads temari.dll and rejects invalid 40020 JSON cleanly',
    () {
      expect(
        () => parseAppleTemplateDecryptor({
          'ctx': base64.encode(Uint8List(16)),
          'state': base64.encode(Uint8List(16)),
          'rcx': '0x0',
          'rax': '0x0',
          'rdx': '0x0',
          'r9': '0x0',
          'rbp': '0x0',
        }),
        throwsA(
          isA<AppleCbcsException>().having(
            (e) => e.message,
            'message',
            'Temari 密钥模板无效',
          ),
        ),
      );

      // Valid-length buffers should produce a live native handle that disposes cleanly.
      final validTemplate = parseAppleTemplateDecryptor({
        'ctx': base64.encode(Uint8List(0x8000)),
        'state': base64.encode(Uint8List(0x2000)),
        'rcx': '0x0',
        'rax': '0x0',
        'rdx': '0x0',
        'r9': '0x0',
        'rbp': '0x0',
      });
      expect(validTemplate, isA<TemariFfiTemplate>());
      validTemplate.dispose();
      validTemplate.dispose();
    },
    skip: !Platform.isWindows,
  );
}
