// flutter test test/diag_windows_stream.dart -r expanded
// Requires the desktop BASS DLLs and an audio device. No external requests.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bass_player/bass_player.dart';
import 'package:bass_player/src/windows_bass_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_url.dart';
import 'package:cy_shine_music/core/music_sources/audio_file_cache.dart';
import 'package:cy_shine_music/core/music_sources/media_url_cache.dart';
import 'package:cy_shine_music/core/music_sources/playback_cache.dart';

Uint8List _silence() {
  final data = Uint8List(44 + 30 * 176400);
  final header = ByteData.sublistView(data);
  void word(int offset, int n) => header.setUint32(offset, n, Endian.little);
  data.setAll(0, 'RIFF'.codeUnits);
  word(4, data.length - 8);
  data.setAll(8, 'WAVEfmt '.codeUnits);
  word(16, 16);
  word(20, 1 + (2 << 16));
  word(24, 44100);
  word(28, 176400);
  word(32, 4 + (16 << 16));
  data.setAll(36, 'data'.codeUnits);
  word(40, data.length - 44);
  return data;
}

void main() {
  final directory = Platform.environment['CYSHINE_SYNTHETIC_AUDIO'];
  for (final ext in [
    'wav',
    if (directory != null) ...['m4a', 'flac'],
  ]) {
    test(
      'Windows $ext starts before EOF, seeks, replays and supersedes an opening stream',
      () async {
        final audio = ext == 'wav'
            ? _silence()
            : File('$directory/generated.$ext').readAsBytesSync();
        final files = await Directory.systemTemp.createTemp(
          'cyshine-win-stream-',
        );
        addTearDown(() => files.delete(recursive: true));
        final cache = PlaybackCache(AudioFileCache(() async => files));
        final tail = Completer<void>();
        final slow = Completer<void>();
        final requested = Completer<void>();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        Uri url(String name) =>
            Uri.http('127.0.0.1:${server.port}', '/$name.$ext');
        server.listen((request) async {
          try {
            if (request.uri.path == '/slow.$ext') {
              if (!requested.isCompleted) requested.complete();
              await slow.future;
            }
            request.response
              ..contentLength = audio.length
              ..headers.contentType = ContentType(
                'audio',
                ext == 'm4a' ? 'mp4' : ext,
              )
              ..add(Uint8List.sublistView(audio, 0, 1024 * 1024));
            await request.response.flush();
            await tail.future;
            request.response.add(Uint8List.sublistView(audio, 1024 * 1024));
            await request.response.close();
          } on IOException {
            // Cancelled open.
          }
        });
        BassPlaybackSnapshot? last;
        final player = WindowsBassBackend(
          onSnapshot: (snapshot) => last = snapshot,
        );
        Future<void> waitForPlayback({bool needDuration = false}) async {
          final wait = Stopwatch()..start();
          while (last?.position == Duration.zero ||
              (needDuration && last?.duration == null)) {
            if (wait.elapsed > const Duration(seconds: 4)) {
              fail(
                'Playback stalled at ${last?.position} '
                'state=${last?.processingState} '
                'buffered=${last?.bufferedPosition} duration=${last?.duration}',
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(last?.position, greaterThan(Duration.zero));
        }

        player.initialize();
        player.setVolume(0);
        addTearDown(() {
          if (!tail.isCompleted) tail.complete();
          if (!slow.isCompleted) slow.complete();
          player.dispose();
        });
        final key = mediaDigest([ext]);
        final stream = await cache.open(
          key,
          Quality.flac,
          () async => MusicUrl(url: url('audio').toString()),
        );
        addTearDown(() => stream.release!());
        final time = Stopwatch()..start();
        await player
            .load(Uri.parse(stream.url))
            .timeout(const Duration(seconds: 4));
        final open = time.elapsedMilliseconds;
        player.play();
        await waitForPlayback(needDuration: true);
        expect(last?.bufferedPosition, lessThan(last!.duration!));
        stdout.writeln(
          'open=$open ms observed=${time.elapsedMilliseconds} ms played=${last!.position.inMilliseconds} ms '
          'buffered=${last!.bufferedPosition.inMilliseconds} ms before EOF',
        );
        final seek = player.seek(const Duration(seconds: 20));
        tail.complete();
        expect((await seek).position.inSeconds, greaterThanOrEqualTo(19));
        // Reaching 20s is not EOF. A seekable ALAC stream can reposition
        // while the last 10s are still in transit.
        final commit = Stopwatch()..start();
        while (!files.listSync().any((f) => f.path.endsWith('.$ext'))) {
          if (commit.elapsed > const Duration(seconds: 3)) {
            fail(
              'No complete file after seek. Bytes on disk: ${files.listSync().whereType<File>().map((f) => f.lengthSync())}',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        stdout.writeln(
          'remaining transfer after seek=${commit.elapsedMilliseconds} ms',
        );
        final replay = await cache.open(
          key,
          Quality.flac,
          () => throw StateError('cache miss'),
        );
        expect(Uri.parse(replay.url).isScheme('file'), isTrue);
        await player.load(Uri.parse(replay.url));
        player.play();
        await waitForPlayback();
        await replay.release!();
        final pending = player.load(url('slow'));
        await requested.future.timeout(const Duration(seconds: 3));
        time.reset();
        final replacement = player.load(url('replacement'));
        final result = await pending.timeout(const Duration(seconds: 3));
        expect(result.processingState, BassProcessingState.idle);
        await replacement.timeout(const Duration(seconds: 3));
        stdout.writeln('cancel + replace=${time.elapsedMilliseconds} ms');
        slow.complete();
        final burst = [
          for (var i = 0; i < 8; i++) player.load(url('switch-$i')),
        ];
        final results = await Future.wait(
          burst,
        ).timeout(const Duration(seconds: 5));
        expect(results.last.processingState, BassProcessingState.ready);
        expect(
          results
              .take(7)
              .every((s) => s.processingState == BassProcessingState.idle),
          isTrue,
        );
        player.stop();
      },
      skip: !Platform.isWindows,
    );
  }
}
