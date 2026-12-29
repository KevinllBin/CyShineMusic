import 'dart:async';
import 'dart:io';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_url.dart';
import 'package:cy_shine_music/core/music_sources/audio_file_cache.dart';
import 'package:cy_shine_music/core/music_sources/media_url_cache.dart';
import 'package:cy_shine_music/core/music_sources/playback_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late AudioFileCache files;
  final a = mediaDigest(['first', 'card-a']);
  final b = mediaDigest(['second', 'card-a']);
  final c = mediaDigest(['third', 'card-a']);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('playback-cache-');
    files = AudioFileCache(() async => dir);
  });
  tearDown(() => dir.delete(recursive: true));

  test('links expire early in either timestamp unit and evict LRU', () {
    var now = DateTime.utc(2026);
    final links = MediaUrlCache(now: () => now, limit: 2);
    final expiry = now.add(const Duration(minutes: 3)).millisecondsSinceEpoch;
    links.put(a, 1, expire: expiry ~/ 1000);
    links.put(b, 2);
    expect(links.read<int>(a), 1);
    links.put(c, 3, expire: expiry);
    expect(links.read<int>(b), isNull);
    now = now.add(const Duration(minutes: 2));
    expect(links.read<int>(a), isNull);
    expect(links.read<int>(c), isNull);
    links.put(a, 1, expire: 0);
    expect(links.read<int>(a), isNull);
    links.put(c, 5);
    now = now.add(const Duration(minutes: 3));
    expect(links.read<int>(c), isNull);
  });

  test(
    'out of order ranges must cover the entire file before publication',
    () async {
      final writer = (await files.begin(a, Quality.flac, 'm4a'))!;
      await writer.write(5, [5, 6, 7], 8);
      await writer.write(0, [0, 1, 2], 8);
      await writer.finishRange();
      expect(await files.find(a), isNull);
      await writer.write(2, [2, 3, 4, 5], 8);
      await writer.finishRange();
      await writer.close();
      final cached = await AudioFileCache(() async => dir).find(a);
      expect(cached?.type, Quality.flac);
      final file = File.fromUri(Uri.parse(cached!.url));
      expect(file.path, isNot(contains('card-a')));
      expect(await file.readAsBytes(), List.generate(8, (i) => i));
      await cached.release!();
      await file.writeAsBytes([0]);
      expect(await files.find(a), isNull);
    },
  );

  test('incomplete, inconsistent and oversized bodies are discarded', () async {
    final cache = AudioFileCache(() async => dir, maxBytes: 12);
    for (final size in [8, 10, 15]) {
      final writer = (await cache.begin(a, Quality.k320, 'ogg'))!;
      await writer.write(0, [1, 2, 3, 4], 8);
      await writer.write(4, [5, 6, 7], size);
      await writer.finishRange();
      await writer.close();
      expect(await cache.find(a), isNull);
      expect(dir.listSync(), isEmpty);
    }
    expect(await cache.begin('../other', Quality.k128, 'mp3'), isNull);
  });

  test('eviction skips the file that is playing', () async {
    final cache = AudioFileCache(() async => dir, maxBytes: 8);
    Future<void> store(String key) async {
      final writer = (await cache.begin(key, Quality.k320, 'mp3'))!;
      await writer.write(0, [1, 2, 3, 4], 4);
      await writer.finishRange();
      await writer.close();
    }

    await store(a);
    final playing = await cache.find(a);
    await store(b);
    await store(c);
    expect(await cache.find(b), isNull);
    expect(File.fromUri(Uri.parse(playing!.url)).existsSync(), isTrue);
    await playing.release!();
    await playing.release!();
    expect(dir.listSync(), hasLength(2));
  });

  test(
    'a cancelled warm-up releases a suspended origin without a cache hit',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      final started = Completer<void>();
      origin.listen((req) async {
        req.response
          ..contentLength = 1024
          ..headers.contentType = ContentType('audio', 'flac')
          ..add([1, 2, 3]);
        await req.response.flush();
        started.complete();
      });
      final url = await PlaybackCache(files).open(
        a,
        Quality.flac,
        () async => MusicUrl(url: 'http://127.0.0.1:${origin.port}/slow.flac'),
      );
      await url.warmUp!();
      await started.future;
      await url.release!().timeout(const Duration(seconds: 2));
      expect(await files.find(a), isNull);
      expect(dir.listSync(), isEmpty);
    },
  );

  test('a refused or non-audio response never becomes a valid file', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    origin.listen((req) async {
      req.response
        ..statusCode = int.parse(req.uri.pathSegments.first)
        ..headers.contentType = ContentType.json
        ..contentLength = 2
        ..write('{}');
      await req.response.close();
    });
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    for (final status in [403, 200]) {
      final url = await PlaybackCache(files).open(
        a,
        Quality.flac,
        () async => MusicUrl(url: 'http://127.0.0.1:${origin.port}/$status'),
      );
      final res = await (await client.getUrl(Uri.parse(url.url))).close();
      expect(res.statusCode, status);
      await res.drain<void>();
      await url.release!();
      expect(await files.find(a), isNull);
    }
  });

  test(
    'raw links are scoped to their source and re-resolved on invalidation',
    () async {
      var hits = 0;
      final cache = PlaybackCache(files);
      Future<MusicUrl> load(String key) => cache.open(
        key,
        Quality.k320,
        () async => MusicUrl(url: 'https://cdn.example.invalid/${++hits}.mp3'),
        cacheLink: true,
      );
      final first = await load(a);
      await first.release!();
      final repeat = await load(a);
      expect(hits, 1);
      expect(repeat.url, isNot(first.url));
      await repeat.invalidate!();
      await repeat.release!();
      final fresh = await load(a);
      await fresh.release!();
      final other = await load(b);
      await other.release!();
      expect(hits, 3);
    },
  );

  test(
    'preload and player share one GET, then replay from a complete file',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      var requests = 0;
      origin.listen((req) async {
        requests++;
        req.response
          ..headers.contentType = ContentType('audio', 'mp4')
          ..contentLength = 4
          ..add([1, 2, 3, 4]);
        await req.response.close();
      });
      var released = 0;
      final cache = PlaybackCache(files);
      final url = await cache.open(
        a,
        Quality.flac,
        () async => MusicUrl(
          url: 'http://127.0.0.1:${origin.port}/private.m4a?codec=alac',
          release: () async {
            released++;
          },
        ),
      );
      final uri = Uri.parse(url.url);
      expect(uri.queryParameters['codec'], 'alac');
      expect(uri.path, isNot(contains('private')));
      await url.warmUp!();
      expect(requests, 1);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final body = await (await client.getUrl(uri)).close();
      expect(await body.expand((e) => e).toList(), [1, 2, 3, 4]);
      await url.release!();
      await url.release!();
      expect(requests, 1);
      expect(released, 1);
      final file = await cache.open(
        a,
        Quality.flac,
        () => throw StateError('miss'),
      );
      expect(Uri.parse(file.url).scheme, 'file');
      await file.release!();
      await file.invalidate!();
      expect(await files.find(a), isNull);
    },
  );

  test('multiple real HTTP ranges commit only after gaps are filled', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    final bytes = List.generate(256, (i) => i);
    origin.listen((req) async {
      final range = req.headers.value(HttpHeaders.rangeHeader)!;
      final bounds = range.substring(6).split('-').map(int.parse);
      final first = bounds.first, last = bounds.last;
      req.response
        ..statusCode = 206
        ..headers.contentType = ContentType('audio', 'ogg')
        ..contentLength = last - first + 1
        ..headers.set('Content-Range', 'bytes $first-$last/256')
        ..add(bytes.sublist(first, last + 1));
      await req.response.close();
    });
    final cache = PlaybackCache(files);
    final url = await cache.open(
      a,
      Quality.k320,
      () async => MusicUrl(url: 'http://127.0.0.1:${origin.port}/song.ogg'),
    );
    addTearDown(() => url.release!());
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<void> read(int start, int end) async {
      final req = await client.getUrl(Uri.parse(url.url));
      req.headers.set('Range', 'bytes=$start-$end');
      final response = await req.close();
      expect(response.statusCode, 206);
      expect(response.headers.value('content-range'), 'bytes $start-$end/256');
      expect(
        await response.expand((b) => b).toList(),
        bytes.sublist(start, end + 1),
      );
    }

    await Future.wait([read(150, 255), read(0, 49)]);
    expect(await files.find(a), isNull);
    await read(44, 152);
    final hit = await files.find(a);
    expect(await File.fromUri(Uri.parse(hit!.url)).readAsBytes(), bytes);
    await hit.release!();
  });

  test(
    'a lower tier returned by a source is cached only at its actual quality',
    () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      origin.listen((req) async {
        req.response
          ..headers.contentType = ContentType('audio', 'mp4')
          ..contentLength = 4
          ..add([1, 2, 3, 4]);
        await req.response.close();
      });
      final cache = PlaybackCache(files);
      final track = await cache.open(
        a,
        Quality.hires,
        () async => MusicUrl(
          url: 'http://127.0.0.1:${origin.port}/song.m4a',
          type: Quality.k320,
        ),
        keyForQuality: (type) => type == Quality.k320 ? b : a,
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await (await (await client.getUrl(
        Uri.parse(track.url),
      )).close()).drain<void>();
      await track.release!();
      expect(await files.find(a), isNull);
      final hit = await files.find(b);
      expect(hit?.type, Quality.k320);
      await hit!.release!();
    },
  );
}
