part of 'ikun_direct_source.dart';

@visibleForTesting
final ikunPlaybackIsolateEnabledProvider = Provider<bool>((ref) => true);
final _workerHostProvider = Provider<SendPort?>((ref) => null);

/// Keep the local audio server off the Flutter frame queue for its entire
/// lifetime, including prebuffering and seeks after the URL has been returned.
Future<MusicUrl> resolveIkunPlayback({
  required Ref ref,
  required MusicInfo music,
  required Quality quality,
  required String card,
  bool Function()? isCancelled,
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
  final api = ref.read(ikunDirectClientProvider);
  final slots = <SendPort, void Function()>{};
  var stopped = false;
  Future<void> grant(SendPort ticket) async {
    final release = await AppleCbcsStreamServer.acquireRange();
    if (stopped) return release();
    slots[ticket] = release;
    ticket.send(null);
  }

  void close() {
    stopped = true;
    // An isolate can exit with speculative reads still in flight.
    for (final release in slots.values) {
      release();
    }
    events.close();
  }

  final done = _hostIkunTrack(
    events.sendPort,
    ref.read(appVersionProvider),
    music,
    quality,
    clientFactory,
    identical(clientFactory, _defaultIkunClient)
        ? null
        : ref.read(ikunWorkerTestEventsProvider),
  );
  events.listen((event) {
    if (event case (SendPort ticket, bool acquire)) {
      if (acquire) {
        unawaited(grant(ticket));
      } else {
        slots.remove(ticket)?.call();
      }
      return;
    }
    if (event case (
      IkunOperation operation,
      Map<String, dynamic> arguments,
      SendPort reply,
    )) {
      // Keep the stored card on the host even during preloading and seeks.
      unawaited(
        _replyToWorker(
          api,
          operation,
          {...arguments, 'card': card},
          reply,
          isCancelled,
        ),
      );
      return;
    }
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
      (_) => close(),
      onError: (Object error, StackTrace stack) {
        close();
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
    ),
  );
  return ready.future;
}

// Only the ticket crosses isolates. The audio bytes stay in the worker.
Future<void Function()> _requestRangeSlot(SendPort host) async {
  final reply = ReceivePort();
  final ticket = reply.sendPort;
  host.send((ticket, true));
  await reply.first;
  return () => host.send((ticket, false));
}

Future<void> _replyToWorker(
  IkunDirectClient api,
  IkunOperation operation,
  Map<String, dynamic> arguments,
  SendPort reply,
  bool Function()? isCancelled,
) async {
  try {
    // A stale worker must not start new CDN requests when a shared handshake
    // finishes. Other tracks can keep using that same handshake.
    final value = (isCancelled?.call() ?? false)
        ? null
        : await api.request(operation: operation, arguments: arguments);
    if (value == null || (isCancelled?.call() ?? false)) {
      reply.send(const IkunDirectException('已取消播放准备'));
      return;
    }
    reply.send(value);
  } on IkunDirectException catch (error) {
    reply.send(error);
  } catch (_) {
    // Dio errors may contain credentials, request objects or native handles.
    reply.send(const SocketException('ikun 服务连接失败'));
  }
}

IkunPost _requestFromHost(SendPort events) =>
    ({
      required IkunOperation operation,
      required Map<String, dynamic> arguments,
    }) async {
      final reply = ReceivePort();
      try {
        events.send((operation, arguments, reply.sendPort));
        final value = await reply.first;
        if (value is Exception) throw value;
        return value as Map<String, dynamic>;
      } finally {
        reply.close();
      }
    };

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
  IkunDirectClient Function(ProviderContainer scope) clientFactory,
  SendPort? testEvents,
) => Isolate.run(() async {
  final scope = ProviderContainer(
    overrides: [
      appVersionProvider.overrideWithValue(version),
      _workerHostProvider.overrideWithValue(events),
      _mediaReporter.overrideWithValue(events.send),
      if (testEvents != null)
        ikunWorkerTestEventsProvider.overrideWithValue(testEvents),
    ],
  );
  final stop = ReceivePort();
  try {
    final track = await clientFactory(
      scope,
    ).resolve(music: music, quality: quality, card: '');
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
