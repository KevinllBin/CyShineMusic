part of 'ikun_direct_source.dart';

@visibleForTesting
final ikunPlaybackIsolateEnabledProvider = Provider<bool>((ref) => true);

/// Keep the local audio server off the Flutter frame queue for its entire
/// lifetime, including prebuffering and seeks after the URL has been returned.
Future<MusicUrl> resolveIkunPlayback({
  required Ref ref,
  required MusicInfo music,
  required Quality quality,
  required String card,
}) {
  if (!ref.read(ikunPlaybackIsolateEnabledProvider) ||
      (!Platform.isAndroid && !Platform.isWindows && !Platform.isIOS) ||
      music.source != MusicSource.am) {
    return ref
        .read(ikunDirectClientProvider)
        .resolve(music: music, quality: quality, card: card);
  }
  final ready = Completer<MusicUrl>();
  final events = ReceivePort();
  final report = ref.read(_mediaReporter);
  final failure = Completer<InvalidAudioFrames>();
  final clock = Stopwatch()..start();
  final clientFactory = ref.read(ikunPlaybackClientProvider);
  final done = _hostIkunTrack(
    events.sendPort,
    ref.read(appVersionProvider),
    music,
    quality,
    card,
    clientFactory,
    identical(clientFactory, _defaultIkunClient)
        ? null
        : ref.read(ikunWorkerTestEventsProvider),
  );
  events.listen((event) {
    if (event is String) {
      report(event);
      return;
    }
    if (event is InvalidAudioFrames) {
      if (!failure.isCompleted) failure.complete(event);
      return;
    }
    final (url, type, name, stop) =
        event as (String, Quality?, String?, SendPort);
    unawaited(
      AppLogger.write(
        'player-load',
        'audio_worker_ready elapsedMs=${clock.elapsedMilliseconds}',
      ),
    );
    var released = false;
    ready.complete(
      MusicUrl(
        url: url,
        type: type,
        fileName: name,
        playbackFailure: failure.future,
        release: () async {
          if (released) return;
          released = true;
          stop.send(null);
          await done;
        },
      ),
    );
  });
  unawaited(
    done.then<void>(
      (_) => events.close(),
      onError: (Object error, StackTrace stack) {
        events.close();
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    ),
  );
  return ready.future;
}

// Keep Ref, open sockets and the main receive port out of the isolate closure.
@visibleForTesting
final ikunPlaybackClientProvider =
    Provider<IkunDirectClient Function(ProviderContainer scope)>(
      (ref) => _defaultIkunClient,
    );

IkunDirectClient _defaultIkunClient(ProviderContainer scope) =>
    scope.read(ikunDirectClientProvider);

Future<void> _hostIkunTrack(
  SendPort events,
  String version,
  MusicInfo music,
  Quality quality,
  String card,
  IkunDirectClient Function(ProviderContainer scope) clientFactory,
  SendPort? testEvents,
) => Isolate.run(() async {
  final scope = ProviderContainer(
    overrides: [
      appVersionProvider.overrideWithValue(version),
      _mediaReporter.overrideWithValue(events.send),
      if (testEvents != null)
        ikunWorkerTestEventsProvider.overrideWithValue(testEvents),
    ],
  );
  final stop = ReceivePort();
  try {
    final track = await clientFactory(
      scope,
    ).resolve(music: music, quality: quality, card: card);
    try {
      unawaited(track.playbackFailure?.then(events.send));
      events.send((track.url, track.type, track.fileName, stop.sendPort));
      await stop.first;
    } finally {
      await track.release?.call();
    }
  } finally {
    stop.close();
    scope.dispose();
  }
}, debugName: 'audio-source');
