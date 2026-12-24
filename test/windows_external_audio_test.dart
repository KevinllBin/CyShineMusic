import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/app.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/services/desktop_window_service.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/player_session_snapshot.dart';
import 'package:cy_shine_music/features/player/player_session_store.dart';
import 'package:cy_shine_music/features/settings/settings_page.dart';
import 'package:cy_shine_music/features/shell/desktop_app_shell.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const desktopWindowChannel = MethodChannel('cy_shine_music/desktop_window');
  const audioIntentChannel = MethodChannel('cy_shine_music/audio_intent');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(desktopWindowChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(audioIntentChannel, null);
  });

  group('desktopAudioFileAssociation settings', () {
    test('defaults to true, persists changes, and round-trips backup', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isTrue,
      );

      final notifier = container.read(settingsProvider.notifier);
      await notifier.setDesktopAudioFileAssociation(false);
      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isFalse,
      );
      expect(prefs.getBool('desktop_audio_file_association'), isFalse);

      final exported = jsonDecode(jsonEncode(notifier.exportForBackup()));
      expect(
        (exported['settings'] as Map)['desktopAudioFileAssociation'],
        isFalse,
      );

      await notifier.setDesktopAudioFileAssociation(true);
      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isTrue,
      );

      await notifier.applyFromBackup(exported);
      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isFalse,
      );
      expect(prefs.getBool('desktop_audio_file_association'), isFalse);

      // Older backup without desktopAudioFileAssociation preserves current value.
      final olderBackup = Map<String, dynamic>.from(exported as Map);
      olderBackup['settings'] = Map<String, dynamic>.from(
        exported['settings'] as Map,
      )..remove('desktopAudioFileAssociation');
      await notifier.setDesktopAudioFileAssociation(true);
      await notifier.applyFromBackup(olderBackup);
      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isTrue,
      );
    });
  });

  group('DesktopWindowService audio file association', () {
    testWidgets(
      'invokes setAudioFileAssociation and isAudioFileAssociationRegistered on Windows',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final calls = <MethodCall>[];
        var registered = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopWindowChannel, (call) async {
              calls.add(call);
              if (call.method == 'setAudioFileAssociation') {
                registered = call.arguments as bool;
                return true;
              }
              if (call.method == 'isAudioFileAssociationRegistered') {
                return registered;
              }
              return null;
            });

        expect(await DesktopWindowService.isAudioFileAssociationRegistered(), isFalse);
        expect(await DesktopWindowService.setAudioFileAssociation(true), isTrue);
        expect(await DesktopWindowService.isAudioFileAssociationRegistered(), isTrue);
        expect(await DesktopWindowService.setAudioFileAssociation(false), isTrue);
        expect(await DesktopWindowService.isAudioFileAssociationRegistered(), isFalse);

        expect(
          calls.map((c) => '${c.method}:${c.arguments}').toList(),
          [
            'isAudioFileAssociationRegistered:null',
            'setAudioFileAssociation:true',
            'isAudioFileAssociationRegistered:null',
            'setAudioFileAssociation:false',
            'isAudioFileAssociationRegistered:null',
          ],
        );
      },
    );
  });

  testWidgets(
    'DesktopAppShell and SettingsPage sync audio file association toggle on Windows',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final associationCalls = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, (call) async {
            if (call.method == 'setAudioFileAssociation') {
              associationCalls.add(call.arguments as bool);
              return true;
            }
            if (call.method == 'enableFrameless') return true;
            if (call.method == 'isWindowVisible') return true;
            return null;
          });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = _StubAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/settings',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsPage(),
              ),
            ],
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        router.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            builder: (context, child) => buildPrismTestEnvironment(
              context,
              AppToastOverlay(child: child ?? const SizedBox.shrink()),
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(associationCalls, [true]);

      final associationRow = find.byKey(
        const ValueKey('desktop-audio-file-association-switch'),
      );
      expect(associationRow, findsOneWidget);
      expect(find.text('右键「打开方式」关联'), findsOneWidget);
      await tester.ensureVisible(associationRow);
      await tester.tap(associationRow);
      await tester.pumpAndSettle();

      expect(
        container.read(settingsProvider).desktopAudioFileAssociation,
        isFalse,
      );
      expect(prefs.getBool('desktop_audio_file_association'), isFalse);
      expect(associationCalls, [true, false]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CyShineMusicApp opens pending audio on cold launch and audioAvailable on warm launch',
    skip: !Platform.isWindows,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tempDir = Directory.systemTemp.createTempSync('cyshine-ext-audio-');
      addTearDown(() {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows may briefly hold the file handle in a background tagger isolate.
        }
      });
      final coldFile = File(p.join(tempDir.path, 'Artist A - Cold Track.mp3'))
        ..writeAsBytesSync(const [1, 2, 3, 4]);
      final warmFile = File(p.join(tempDir.path, 'Artist B - Warm Track.flac'))
        ..writeAsBytesSync(const [5, 6, 7, 8]);

      final pendingQueue = <String>[coldFile.path];
      final takeCalls = <String?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioIntentChannel, (call) async {
            if (call.method == 'hasPendingAudio') {
              return pendingQueue.isNotEmpty;
            }
            if (call.method == 'takePendingAudio') {
              final next = pendingQueue.isEmpty
                  ? null
                  : pendingQueue.removeAt(0);
              takeCalls.add(next);
              return next;
            }
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, (call) async {
            if (call.method == 'enableFrameless') return true;
            if (call.method == 'isWindowVisible') return true;
            if (call.method == 'setAudioFileAssociation') return true;
            return null;
          });

      SharedPreferences.setMockInitialValues({
        'skip_startup_screen': false,
        'check_for_updates_on_startup': false,
        'local_music_dirs': [tempDir.path],
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = _StubAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      addTearDown(() {
        container.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CyShineMusicApp(launchedWithExternalAudio: true),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        if (container.read(playerControllerProvider).track?.localPath ==
            coldFile.path) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }

      expect(
        container.read(playerControllerProvider).track?.localPath,
        coldFile.path,
      );
      expect(audioHandler.loadedUris, [Uri.file(coldFile.path)]);

      // Simulate a second instance forwarding a file via WM_COPYDATA.
      pendingQueue.add(warmFile.path);
      const codec = StandardMethodCodec();
      final message = codec.encodeMethodCall(
        const MethodCall('audioAvailable'),
      );
      final completer = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(audioIntentChannel.name, message, (_) {
            completer.complete();
          });
      await completer.future;
      for (var i = 0; i < 40; i++) {
        if (container.read(playerControllerProvider).track?.localPath ==
            warmFile.path) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      expect(
        container.read(playerControllerProvider).track?.localPath,
        warmFile.path,
        reason: 'takeCalls=$takeCalls loadedUris=${audioHandler.loadedUris}',
      );
      expect(audioHandler.loadedUris.last, Uri.file(warmFile.path));
      expect(tester.takeException(), isNull);

      // Flush the 8s embedded tag read timeout timer created during playback.
      await tester.pump(const Duration(seconds: 9));
    },
  );

  group('playFromFile queue preservation', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('cyshine-queue-ext-');
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Ignore transient locks from background tagger isolates on Windows.
      }
    });

    File makeAudioFile(String name) {
      return File(p.join(tempDir.path, name))
        ..writeAsBytesSync(const [1, 2, 3, 4]);
    }

    DownloadHistoryEntry makeEntry(File file, String id, String title) {
      return DownloadHistoryEntry(
        id: id,
        musicId: id,
        name: title,
        singer: 'Artist',
        albumName: '',
        sourceCode: MusicSource.all.code,
        qualityCode: 'MP3',
        status: DownloadHistoryStatus.completed,
        createdAt: DateTime(2026, 1, 1),
        savedPath: file.path,
      );
    }

    testWidgets(
      'inserts external files after current track and preserves navigation order',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final f1 = makeAudioFile('1.mp3');
        final f2 = makeAudioFile('2.mp3');
        final f3 = makeAudioFile('3.mp3');
        final f4 = makeAudioFile('4.mp3');
        final fx = makeAudioFile('Artist - External X.mp3');
        final fy = makeAudioFile('Artist - External Y.mp3');

        final prefs = await SharedPreferences.getInstance();
        final audioHandler = _StubAudioHandler();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
          ],
        );
        addTearDown(() {
          container.dispose();
          unawaited(audioHandler.disposeHandler());
        });

        final entries = [
          makeEntry(f1, 'e1', 'One'),
          makeEntry(f2, 'e2', 'Two'),
          makeEntry(f3, 'e3', 'Three'),
          makeEntry(f4, 'e4', 'Four'),
        ];

        final controller = container.read(playerControllerProvider.notifier);
        await tester.runAsync(() async {
          await controller.playFromHistoryQueue(entries[1], entries);
        });
        expect(container.read(playerControllerProvider).queueIndex, 1);
        expect(
          container.read(playerControllerProvider).queue.map((e) => e.id),
          ['e1', 'e2', 'e3', 'e4'],
        );

        // Open X while playing 2 (index 1) -> [1, 2, X, 3, 4], queueIndex == 2.
        await tester.runAsync(() => controller.playFromFile(fx.path));
        var state = container.read(playerControllerProvider);
        expect(state.queueIndex, 2);
        expect(
          state.queue.map((e) => e.savedPath).toList(),
          [f1.path, f2.path, fx.path, f3.path, f4.path],
        );
        expect(state.track?.localPath, fx.path);

        // Open Y while playing X (index 2) -> [1, 2, X, Y, 3, 4], queueIndex == 3.
        await tester.runAsync(() => controller.playFromFile(fy.path));
        state = container.read(playerControllerProvider);
        expect(state.queueIndex, 3);
        expect(
          state.queue.map((e) => e.savedPath).toList(),
          [f1.path, f2.path, fx.path, fy.path, f3.path, f4.path],
        );

        // Next plays 3 (shifted to index 4), previous plays X (index 2).
        await tester.runAsync(() => controller.playNext());
        state = container.read(playerControllerProvider);
        expect(state.queueIndex, 4);
        expect(state.track?.localPath, f3.path);

        await tester.runAsync(() => controller.playPrevious());
        state = container.read(playerControllerProvider);
        expect(state.queueIndex, 3);
        expect(state.track?.localPath, fy.path);

        await tester.runAsync(() => controller.playPrevious());
        state = container.read(playerControllerProvider);
        expect(state.queueIndex, 2);
        expect(state.track?.localPath, fx.path);

        // Re-opening an existing track (different path casing on Windows)
        // jumps to its existing index without duplicating it.
        await tester.runAsync(
          () => controller.playFromFile(f1.path.toUpperCase()),
        );
        state = container.read(playerControllerProvider);
        expect(state.queue.length, 6);
        expect(state.queueIndex, 0);
        expect(state.track?.localPath, f1.path);
      },
    );

    testWidgets(
      'creates a single-item queue when queue is empty',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final fx = makeAudioFile('Solo.mp3');
        final prefs = await SharedPreferences.getInstance();
        final audioHandler = _StubAudioHandler();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
          ],
        );
        addTearDown(() {
          container.dispose();
          unawaited(audioHandler.disposeHandler());
        });

        final controller = container.read(playerControllerProvider.notifier);
        await tester.runAsync(() => controller.playFromFile(fx.path));

        final state = container.read(playerControllerProvider);
        expect(state.queue.length, 1);
        expect(state.queueIndex, 0);
        expect(state.queue.single.savedPath, fx.path);
        expect(state.track?.localPath, fx.path);
      },
    );

    testWidgets(
      'cold launch preserves restored session queue and still loads matching file',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final f1 = makeAudioFile('1.mp3');
        final f2 = makeAudioFile('2.mp3');
        final f3 = makeAudioFile('3.mp3');
        final f4 = makeAudioFile('4.mp3');
        final fx = makeAudioFile('X.mp3');
        final queue = [
          makeEntry(f1, 'e1', 'One'),
          makeEntry(f2, 'e2', 'Two'),
          makeEntry(f3, 'e3', 'Three'),
          makeEntry(f4, 'e4', 'Four'),
        ];

        final snapshot = PlayerSessionSnapshot(
          track: PersistedPlayerTrack(
            id: 'e2:local',
            kindCode: PersistedPlayerTrack.localFileKindCode,
            title: 'Two',
            artist: 'Artist',
            album: '',
            sourceLabel: '本地',
            qualityLabel: 'MP3',
            localPath: f2.path,
          ),
          queue: queue,
          queueIndex: 1,
          position: Duration.zero,
          duration: const Duration(minutes: 3),
        );

        SharedPreferences.setMockInitialValues({
          playerSessionSnapshotStorageKey: jsonEncode(snapshot.toJson()),
        });
        final prefs = await SharedPreferences.getInstance();

        // Case A: opening a brand-new external file inserts after restored track 2.
        final handlerA = _StubAudioHandler();
        final containerA = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(handlerA),
          ],
        );
        addTearDown(() {
          containerA.dispose();
          unawaited(handlerA.disposeHandler());
        });

        final controllerA = containerA.read(playerControllerProvider.notifier);
        await tester.runAsync(() => controllerA.playFromFile(fx.path));

        final stateA = containerA.read(playerControllerProvider);
        expect(stateA.queueIndex, 2);
        expect(
          stateA.queue.map((e) => e.savedPath).toList(),
          [f1.path, f2.path, fx.path, f3.path, f4.path],
        );
        expect(handlerA.loadedUris, [Uri.file(fx.path)]);

        // Case B: opening the same file as restored track 2 still loads it.
        final handlerB = _StubAudioHandler();
        final containerB = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(handlerB),
          ],
        );
        addTearDown(() {
          containerB.dispose();
          unawaited(handlerB.disposeHandler());
        });

        final controllerB = containerB.read(playerControllerProvider.notifier);
        await tester.runAsync(() => controllerB.playFromFile(f2.path));

        final stateB = containerB.read(playerControllerProvider);
        expect(stateB.queueIndex, 1);
        expect(stateB.queue.length, 4);
        expect(handlerB.loadedUris, [Uri.file(f2.path)]);
      },
    );
  });
}

class _StubAudioHandler extends PlayerAudioHandler {
  final List<Uri> loadedUris = [];
  bool _playing = false;

  @override
  bool get playing => _playing;

  @override
  Duration get position => Duration.zero;

  @override
  Duration? get duration => const Duration(minutes: 3);

  @override
  Future<Duration?> load({
    required MediaItem item,
    required Uri sourceUri,
    int? queueIndex,
    Future<void> Function()? release,
  }) async {
    loadedUris.add(sourceUri);
    return const Duration(minutes: 3);
  }

  @override
  Future<void> play() async {
    _playing = true;
  }

  @override
  Future<void> pause() async {
    _playing = false;
  }

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> stop() async {
    _playing = false;
  }

  @override
  Future<void> beginTrackTransition({
    required MediaItem item,
    int? queueIndex,
  }) async {}

  @override
  void failTrackTransition(Object error) {}
}
