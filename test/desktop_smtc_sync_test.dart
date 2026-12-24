import 'dart:async';
import 'dart:ui' as ui;

import 'package:cy_shine_music/core/services/desktop_window_service.dart';
import 'package:cy_shine_music/features/player/desktop_smtc_sync.dart';
import 'package:cy_shine_music/features/player/player_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledImageProvider extends ImageProvider<_ControlledImageProvider> {
  _ControlledImageProvider(this.completer);

  final Completer<ui.Image> completer;

  @override
  Future<_ControlledImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_ControlledImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _ControlledImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    completer.future.then((image) => ImageInfo(image: image)),
  );
}

Future<ui.Image> _createTestImage({int width = 2, int height = 2}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF3366FF),
  );
  return recorder.endRecording().toImage(width, height);
}

PlayerTrack _makeTrack(
  String id, {
  String title = 'Song',
  String artist = 'Artist',
  String album = 'Album',
}) => PlayerTrack(
  id: id,
  kind: PlayerTrackKind.remote,
  title: title,
  artist: artist,
  album: album,
  sourceLabel: 'QQ',
  qualityLabel: 'FLAC',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('cy_shine_music/desktop_window');
  late List<MethodCall> calls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'updateSystemMediaControls') return true;
          return null;
        });
  });

  tearDown(() {
    DesktopWindowService.onMediaKey = null;
    DesktopWindowService.onMediaSeek = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  List<Map<Object?, Object?>> stateCalls() => [
    for (final call in calls)
      if (call.method == 'updateSystemMediaControls')
        Map<Object?, Object?>.from(call.arguments as Map),
  ];

  List<Map<Object?, Object?>> timelineCalls() => [
    for (final call in calls)
      if (call.method == 'updateSystemMediaTimeline')
        Map<Object?, Object?>.from(call.arguments as Map),
  ];

  List<Uint8List?> thumbnailCalls() => [
    for (final call in calls)
      if (call.method == 'setSystemMediaThumbnail')
        call.arguments as Uint8List?,
  ];

  test('publishes closed SMTC state when no track is loaded', () async {
    final sync = DesktopSmtcSync();
    addTearDown(sync.dispose);

    sync.sync(const PlayerState());
    await pumpEventQueue();

    expect(stateCalls(), [
      {
        'hasTrack': false,
        'playing': false,
        'loading': false,
        'completed': false,
        'canPlayPrevious': false,
        'canPlayNext': false,
        'clearCover': false,
        'title': '',
        'artist': '',
        'album': '',
      },
    ]);
    expect(timelineCalls(), isEmpty);
    expect(thumbnailCalls(), isEmpty);
  });

  test(
    'publishes metadata, playback status transitions, and deduplicates ticks',
    () async {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final sync = DesktopSmtcSync(now: () => now);
      addTearDown(sync.dispose);

      final track = _makeTrack(
        't1',
        title: 'time machine',
        artist: 'mj apanay/aren park',
        album: 'seen',
      );
      sync.sync(
        PlayerState(
          track: track,
          playing: true,
          processingState: PlayerProcessingState.ready,
          canPlayPrevious: true,
          canPlayNext: true,
          position: const Duration(seconds: 10),
          duration: const Duration(minutes: 3),
        ),
      );
      await pumpEventQueue();

      expect(stateCalls().single, {
        'hasTrack': true,
        'playing': true,
        'loading': false,
        'completed': false,
        'canPlayPrevious': true,
        'canPlayNext': true,
        'clearCover': false,
        'title': 'time machine',
        'artist': 'mj apanay/aren park',
        'album': 'seen',
      });
      expect(timelineCalls().single, {'positionMs': 10000, 'durationMs': 180000});

      // Normal 500ms tick should not emit another state or timeline call.
      now = now.add(const Duration(milliseconds: 500));
      sync.sync(
        PlayerState(
          track: track,
          playing: true,
          processingState: PlayerProcessingState.ready,
          canPlayPrevious: true,
          canPlayNext: true,
          position: const Duration(milliseconds: 10500),
          duration: const Duration(minutes: 3),
        ),
      );
      await pumpEventQueue();
      expect(stateCalls(), hasLength(1));
      expect(timelineCalls(), hasLength(1));

      // Seek jump >= 1500ms emits timeline update without resending metadata.
      now = now.add(const Duration(milliseconds: 200));
      sync.sync(
        PlayerState(
          track: track,
          playing: true,
          processingState: PlayerProcessingState.ready,
          canPlayPrevious: true,
          canPlayNext: true,
          position: const Duration(seconds: 40),
          duration: const Duration(minutes: 3),
        ),
      );
      await pumpEventQueue();
      expect(stateCalls(), hasLength(1));
      expect(timelineCalls(), hasLength(2));
      expect(timelineCalls().last, {'positionMs': 40000, 'durationMs': 180000});

      // Loading and completed states propagate accurately.
      sync.sync(
        PlayerState(
          track: track,
          loading: true,
          playing: false,
          processingState: PlayerProcessingState.loading,
          position: Duration.zero,
          duration: const Duration(minutes: 3),
        ),
      );
      sync.sync(
        PlayerState(
          track: track,
          loading: false,
          playing: false,
          processingState: PlayerProcessingState.completed,
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 3),
        ),
      );
      await pumpEventQueue();
      expect(stateCalls()[1]['loading'], isTrue);
      expect(stateCalls()[1]['playing'], isFalse);
      expect(stateCalls()[2]['completed'], isTrue);

      // Clearing track resets timeline back to zero.
      sync.sync(const PlayerState());
      await pumpEventQueue();
      expect(stateCalls().last['hasTrack'], isFalse);
      expect(timelineCalls().last, {'positionMs': 0, 'durationMs': 0});
    },
  );

  test(
    'encodes PNG cover art, clears cover, and drops stale async resolutions',
    () async {
      final sync = DesktopSmtcSync();
      addTearDown(sync.dispose);

      final firstCompleter = Completer<ui.Image>();
      final secondCompleter = Completer<ui.Image>();
      final firstArtwork = _ControlledImageProvider(firstCompleter);
      final secondArtwork = _ControlledImageProvider(secondCompleter);

      sync.sync(
        PlayerState(track: _makeTrack('t1', title: 'First')),
        artwork: firstArtwork,
      );
      await pumpEventQueue();
      expect(stateCalls().last['clearCover'], isTrue);

      // Track changes before the first cover resolves.
      sync.sync(
        PlayerState(track: _makeTrack('t2', title: 'Second')),
        artwork: secondArtwork,
      );
      await pumpEventQueue();
      expect(stateCalls().last['clearCover'], isTrue);

      final secondImage = await _createTestImage();
      secondCompleter.complete(secondImage);
      await pumpEventQueue(times: 20);

      final firstImage = await _createTestImage(width: 4, height: 4);
      firstCompleter.complete(firstImage);
      await pumpEventQueue(times: 20);

      final thumbs = thumbnailCalls();
      expect(thumbs, hasLength(1));
      expect(thumbs.single, isNotNull);
      // PNG magic header: 89 50 4E 47
      expect(thumbs.single!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

      // Clearing artwork sends null thumbnail and clearCover: true.
      sync.sync(
        PlayerState(track: _makeTrack('t2', title: 'Second')),
        artwork: null,
      );
      await pumpEventQueue();
      expect(stateCalls().last['clearCover'], isTrue);
      expect(thumbnailCalls().last, isNull);
    },
  );

  test('dispatches incoming mediaKey and mediaSeek channel events', () async {
    String? receivedKey;
    int? receivedSeek;
    DesktopWindowService.onMediaKey = (key) => receivedKey = key;
    DesktopWindowService.onMediaSeek = (ms) => receivedSeek = ms;
    // Trigger handler registration on Windows.
    await DesktopWindowService.updateSystemMediaTimeline(
      positionMs: 0,
      durationMs: 0,
    );

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const codec = StandardMethodCodec();
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('mediaKey', 'play')),
      (_) {},
    );
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('mediaSeek', 42000)),
      (_) {},
    );

    expect(receivedKey, 'play');
    expect(receivedSeek, 42000);
  });
}
