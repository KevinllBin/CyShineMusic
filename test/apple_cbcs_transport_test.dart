import 'dart:io';

import 'package:test/test.dart';

import 'package:cy_shine_music/core/music_sources/apple_cbcs_stream_server.dart';

void main() {
  test('Apple playlist retries a truncated transport response', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    var requests = 0;
    upstream.listen((req) async {
      requests++;
      if (requests == 1) {
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.write(
          'HTTP/1.1 200 OK\r\nContent-Length: 128\r\n'
          'Connection: close\r\n\r\n',
        );
        socket.add([1]);
        await socket.flush();
        await socket.close();
        return;
      }
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });
    final server = AppleCbcsStreamServer(networkRetryDelay: Duration.zero);
    addTearDown(server.dispose);
    await expectLater(
      server.register(
        playlistUrl: 'http://127.0.0.1:${upstream.port}/media.m3u8',
        fetchTemplate: (_) => throw StateError('No key expected'),
      ),
      throwsA(isA<HttpException>()),
    );
    expect(requests, 2);
  });

  test('Apple CDN temporary errors stop after three attempts', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    var requests = 0;
    upstream.listen((req) async {
      requests++;
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
    });
    final server = AppleCbcsStreamServer(networkRetryDelay: Duration.zero);
    addTearDown(server.dispose);
    await expectLater(
      server.register(
        playlistUrl: 'http://127.0.0.1:${upstream.port}/media.m3u8',
        fetchTemplate: (_) => throw StateError('No media request expected'),
      ),
      throwsA(isA<HttpException>()),
    );
    expect(requests, 3);
  });

  test('Apple playlist HTTP errors are not retried', () async {
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    var requests = 0;
    upstream.listen((req) async {
      requests++;
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
    });
    final server = AppleCbcsStreamServer(networkRetryDelay: Duration.zero);
    addTearDown(server.dispose);
    await expectLater(
      server.register(
        playlistUrl: 'http://127.0.0.1:${upstream.port}/media.m3u8',
        fetchTemplate: (_) => throw StateError('No media request expected'),
      ),
      throwsA(isA<HttpException>()),
    );
    expect(requests, 1);
  });
}
