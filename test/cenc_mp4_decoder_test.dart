import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:test/test.dart';

import 'package:cy_shine_music/core/music_sources/cenc_mp4_decoder.dart';
import 'package:cy_shine_music/core/music_sources/cenc_stream_server.dart';
import 'package:cy_shine_music/core/music_sources/mp4_box.dart';

Uint8List _aesCtr(Uint8List key, Uint8List iv8, Uint8List input) {
  final aes = AESEngine()..init(true, KeyParameter(key));
  final out = Uint8List.fromList(input);
  final counter = Uint8List(16)..setRange(0, 8, iv8);
  final ks = Uint8List(16);
  var blockIndex = 0;
  var pos = 0;
  while (pos < out.length) {
    putU64(counter, 8, blockIndex);
    aes.processBlock(counter, 0, ks, 0);
    final take = (out.length - pos) < 16 ? (out.length - pos) : 16;
    for (var i = 0; i < take; i++) {
      out[pos + i] ^= ks[i];
    }
    pos += take;
    blockIndex++;
  }
  return out;
}

Uint8List _buildTenc({int ivSize = 8}) {
  final body = Uint8List(24);
  body[6] = 1; // isProtected
  body[7] = ivSize;
  return makeMp4Box('tenc', [body]);
}

Uint8List _buildSinf(String format) => makeMp4Box('sinf', [
  makeMp4Box('frma', [Uint8List.fromList(format.codeUnits)]),
  makeMp4Box('schm', [
    Uint8List(4),
    Uint8List.fromList('cenc'.codeUnits),
    u32Bytes(0x00010000),
  ]),
  makeMp4Box('schi', [_buildTenc()]),
]);

Uint8List _buildCencMp4({
  required Uint8List key,
  required String format,
  required List<Uint8List> plainSamples,
  required List<Uint8List> ivs,
  Uint8List? dfLaMetadataBlock,
  List<List<CencSubsample>>? subsamples,
}) {
  final encryptedSamples = <Uint8List>[];
  for (var i = 0; i < plainSamples.length; i++) {
    final sample = plainSamples[i];
    final subs = subsamples?[i];
    if (subs == null || subs.isEmpty) {
      encryptedSamples.add(_aesCtr(key, ivs[i], sample));
    } else {
      final clearAndEnc = BytesBuilder();
      var cursor = 0;
      for (final s in subs) {
        clearAndEnc.add(sample.sublist(cursor + s.clearBytes, cursor + s.clearBytes + s.encryptedBytes));
        cursor += s.clearBytes + s.encryptedBytes;
      }
      final encStream = _aesCtr(key, ivs[i], clearAndEnc.takeBytes());
      final out = Uint8List.fromList(sample);
      cursor = 0;
      var encPos = 0;
      for (final s in subs) {
        final start = cursor + s.clearBytes;
        out.setRange(start, start + s.encryptedBytes, encStream, encPos);
        cursor = start + s.encryptedBytes;
        encPos += s.encryptedBytes;
      }
      encryptedSamples.add(out);
    }
  }

  final ftyp = makeMp4Box('ftyp', [
    Uint8List.fromList('isom'.codeUnits),
    u32Bytes(0x200),
    Uint8List.fromList('isom'.codeUnits),
  ]);
  final encaChildren = <Uint8List>[
    if (dfLaMetadataBlock != null)
      fullMp4Box('dfLa', [dfLaMetadataBlock]),
    _buildSinf(format),
  ];
  final enca = makeMp4Box('enca', [Uint8List(28), ...encaChildren]);
  final stsd = fullMp4Box('stsd', [u32Bytes(1), enca]);
  final stts = fullMp4Box('stts', [u32Bytes(1), u32Bytes(plainSamples.length), u32Bytes(1024)]);
  final stsc = fullMp4Box('stsc', [u32Bytes(1), u32Bytes(1), u32Bytes(plainSamples.length), u32Bytes(1)]);
  final stsz = fullMp4Box('stsz', [
    u32Bytes(0),
    u32Bytes(plainSamples.length),
    for (final s in plainSamples) u32Bytes(s.length),
  ]);

  final hasSubsamples = subsamples != null;
  final sencBuilder = BytesBuilder();
  sencBuilder.add(u32Bytes(plainSamples.length));
  for (var i = 0; i < plainSamples.length; i++) {
    sencBuilder.add(ivs[i]);
    if (hasSubsamples) {
      final list = subsamples[i];
      sencBuilder.addByte((list.length >> 8) & 0xff);
      sencBuilder.addByte(list.length & 0xff);
      for (final s in list) {
        sencBuilder.addByte((s.clearBytes >> 8) & 0xff);
        sencBuilder.addByte(s.clearBytes & 0xff);
        sencBuilder.add(u32Bytes(s.encryptedBytes));
      }
    }
  }
  final senc = fullMp4Box(
    'senc',
    [sencBuilder.takeBytes()],
    flags: hasSubsamples ? 0x02 : 0x00,
  );
  final saio = fullMp4Box('saio', [u32Bytes(1), u32Bytes(0)]);
  final saiz = fullMp4Box('saiz', [Uint8List.fromList([8]), u32Bytes(plainSamples.length)]);

  Uint8List buildMoov(int chunkOffset) {
    final stco = fullMp4Box('stco', [u32Bytes(1), u32Bytes(chunkOffset)]);
    final stbl = makeMp4Box('stbl', [stsd, stts, stsc, stsz, stco, senc, saio, saiz]);
    final minf = makeMp4Box('minf', [stbl]);
    final mdhd = fullMp4Box('mdhd', [Uint8List(20)]);
    final mdia = makeMp4Box('mdia', [mdhd, minf]);
    final tkhd = fullMp4Box('tkhd', [Uint8List(80)]);
    final trak = makeMp4Box('trak', [tkhd, mdia]);
    final mvhd = fullMp4Box('mvhd', [Uint8List(96)]);
    return makeMp4Box('moov', [mvhd, trak]);
  }

  final mdatPayload = concatBytes(encryptedSamples);
  final probeMoov = buildMoov(0);
  final mdatStart = ftyp.length + probeMoov.length;
  final mdatPayloadStart = mdatStart + 8;
  final moov = buildMoov(mdatPayloadStart);
  final mdat = makeMp4Box('mdat', [mdatPayload]);
  return concatBytes([ftyp, moov, mdat]);
}

Future<({Uint8List bytes, int status, String? contentRange, String? contentType})>
_httpRequest(String url, {String method = 'GET', String? range}) async {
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
      contentType: resp.headers.contentType?.mimeType,
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  final key = Uint8List.fromList(List.generate(16, (i) => i + 1));
  final keyHex = key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  final sample0 = Uint8List.fromList(List.generate(53, (i) => (i * 7 + 3) & 0xff));
  final sample1 = Uint8List.fromList(List.generate(37, (i) => (i * 11 + 5) & 0xff));
  final iv0 = Uint8List.fromList([0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80]);
  final iv1 = Uint8List.fromList([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]);

  test('progressive CENC M4A strips protection, patches stco, and serves exact Ranges', () async {
    final encryptedFile = _buildCencMp4(
      key: key,
      format: 'mp4a',
      plainSamples: [sample0, sample1],
      ivs: [iv0, iv1],
    );
    String? seenReferer;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      seenReferer = req.headers.value('referer');
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
      final start = int.parse(match!.group(1)!);
      final end = int.parse(match.group(2)!).clamp(0, encryptedFile.length - 1);
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${encryptedFile.length}',
      );
      req.response.add(encryptedFile.sublist(start, end + 1));
      await req.response.close();
    });

    final server = CencStreamServer();
    addTearDown(server.dispose);
    final registered = await server.register(
      upstreamUrl: 'http://127.0.0.1:${upstream.port}/track.m4a',
      cekHex: keyHex,
      headers: const {'Referer': 'https://www.douyin.com/'},
    );
    expect(registered.extension, 'm4a');
    expect(seenReferer, 'https://www.douyin.com/');

    final head = await _httpRequest(registered.url, method: 'HEAD');
    expect(head.status, HttpStatus.ok);
    expect(head.contentType, 'audio/mp4');

    final full = await _httpRequest(registered.url);
    expect(full.status, HttpStatus.ok);
    final ftyp = readMp4Box(full.bytes, 0);
    final moov = readMp4Box(full.bytes, ftyp.end);
    final mdat = readMp4Box(full.bytes, moov.end);
    expect(findMp4Boxes(full.bytes, moov, 'enca'), isEmpty);
    expect(findMp4Boxes(full.bytes, moov, 'sinf'), isEmpty);
    expect(findMp4Boxes(full.bytes, moov, 'senc'), isEmpty);
    expect(findMp4Boxes(full.bytes, moov, 'mp4a'), hasLength(1));

    final stco = findMp4Boxes(full.bytes, moov, 'stco').single;
    final chunkOffset = readU32(full.bytes, stco.body + 8);
    expect(chunkOffset, mdat.body);
    final expectedPayload = concatBytes([sample0, sample1]);
    expect(full.bytes.sublist(chunkOffset, chunkOffset + expectedPayload.length), expectedPayload);

    // Mid-sample range spanning sample0 -> sample1 boundary
    final sliceStart = chunkOffset + 19;
    final sliceEnd = chunkOffset + sample0.length + 14;
    final partial = await _httpRequest(
      registered.url,
      range: 'bytes=$sliceStart-$sliceEnd',
    );
    expect(partial.status, HttpStatus.partialContent);
    expect(partial.contentRange, 'bytes $sliceStart-$sliceEnd/${full.bytes.length}');
    expect(
      partial.bytes,
      expectedPayload.sublist(19, sample0.length + 15),
    );
  });

  test('CENC FLAC-in-MP4 unwraps dfLa to native FLAC and decrypts ranges', () async {
    final streamInfo = Uint8List(38)
      ..setRange(0, 4, const [0x80, 0x00, 0x00, 0x22]);
    final encryptedFile = _buildCencMp4(
      key: key,
      format: 'fLaC',
      plainSamples: [sample0, sample1],
      ivs: [iv0, iv1],
      dfLaMetadataBlock: streamInfo,
    );
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
      final start = int.parse(match!.group(1)!);
      final end = int.parse(match.group(2)!).clamp(0, encryptedFile.length - 1);
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${encryptedFile.length}',
      );
      req.response.add(encryptedFile.sublist(start, end + 1));
      await req.response.close();
    });

    final server = CencStreamServer();
    addTearDown(server.dispose);
    final registered = await server.register(
      upstreamUrl: 'http://127.0.0.1:${upstream.port}/track.mp4',
      cekHex: keyHex,
    );
    expect(registered.extension, 'flac');

    final full = await _httpRequest(registered.url);
    expect(full.contentType, 'audio/flac');
    expect(String.fromCharCodes(full.bytes.sublist(0, 4)), 'fLaC');
    expect(full.bytes.sublist(4, 4 + streamInfo.length), streamInfo);
    expect(
      full.bytes.sublist(4 + streamInfo.length),
      concatBytes([sample0, sample1]),
    );

    final partialStart = 4 + streamInfo.length + 17;
    final partialEnd = partialStart + 45;
    final partial = await _httpRequest(
      registered.url,
      range: 'bytes=$partialStart-$partialEnd',
    );
    expect(partial.status, HttpStatus.partialContent);
    expect(
      partial.bytes,
      concatBytes([sample0, sample1]).sublist(17, 17 + 46),
    );
  });

  test('CENC subsample encryption preserves clear bytes across random slices', () {
    final sub0 = [
      const CencSubsample(clearBytes: 5, encryptedBytes: 20),
      const CencSubsample(clearBytes: 7, encryptedBytes: 21),
    ];
    final sub1 = [
      const CencSubsample(clearBytes: 3, encryptedBytes: 34),
    ];
    final encryptedFile = _buildCencMp4(
      key: key,
      format: 'mp4a',
      plainSamples: [sample0, sample1],
      ivs: [iv0, iv1],
      subsamples: [sub0, sub1],
    );
    final plan = parseCencMp4Header(encryptedFile, encryptedFile.length, key);
    final decryptor = CencDecryptor(key: key, plan: plan);
    final encryptedPayload = encryptedFile.sublist(plan.oldMdatPayloadStart);
    final whole = Uint8List.fromList(encryptedPayload);
    decryptor.decryptVirtualRange(whole, plan.newMdatPayloadStart);
    final expected = concatBytes([sample0, sample1]);
    expect(whole, expected);

    // Slice starting inside the second encrypted region of sample0
    final offset = 33;
    final slice = Uint8List.fromList(encryptedPayload.sublist(offset, offset + 28));
    decryptor.decryptVirtualRange(slice, plan.newMdatPayloadStart + offset);
    expect(slice, expected.sublist(offset, offset + 28));
  });
}
