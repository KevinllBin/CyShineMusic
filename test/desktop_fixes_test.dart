import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/services/local_audio_library_events.dart';
import 'package:cy_shine_music/core/services/saf_storage.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_scrollbar.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/settings/settings_page.dart';
import 'package:cy_shine_music/features/settings/settings_section.dart';
import 'package:cy_shine_music/features/settings/widgets/settings_action.dart';
import 'package:cy_shine_music/features/songs/local_song_scan_cache.dart';
import 'package:cy_shine_music/features/songs/songs_page.dart';
import 'package:cy_shine_music/features/songs/widgets/song_row.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const desktopWindowChannel = MethodChannel('cy_shine_music/desktop_window');
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  group('Windows file deletion', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('cyshine-win-delete-test-');
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, null);
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });

    test(
      'deleteFiles deletes local files directly and emits library events',
      () async {
        final fileA = File(p.join(root.path, 'a.mp3'));
        final fileB = File(p.join(root.path, 'b.flac'));
        final missing = File(p.join(root.path, 'missing.mp3'));
        await fileA.writeAsString('a');
        await fileB.writeAsString('b');

        final deletedEvents = <String>[];
        final stopListening = LocalAudioLibraryEvents.listen((event) async {
          deletedEvents.addAll(event.deletedPaths);
        });
        addTearDown(stopListening);

        final result = await SafStorage.deleteFiles([
          fileA.path,
          fileB.path,
          missing.path,
        ], moveToTrash: false);

        expect(result.cancelled, isFalse);
        expect(result.failed, isEmpty);
        expect(
          result.deletedPaths,
          containsAll([fileA.path, fileB.path, missing.path]),
        );
        expect(await fileA.exists(), isFalse);
        expect(await fileB.exists(), isFalse);
        expect(
          deletedEvents,
          containsAll([fileA.path, fileB.path, missing.path]),
        );
      },
    );

    test(
      'deleteFiles delegates to Windows Recycle Bin channel when moveToTrash is true',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final file = File(p.join(root.path, 'trash_me.mp3'));
        await file.writeAsString('audio');

        final trashedArgs = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopWindowChannel, (call) async {
              if (call.method == 'moveToTrash') {
                final path = (call.arguments as Map)['path'] as String;
                trashedArgs.add(path);
                await File(path).delete();
                return true;
              }
              return null;
            });

        final result = await SafStorage.deleteFiles([file.path]);

        expect(result.failed, isEmpty);
        expect(result.deletedPaths, {file.path});
        expect(trashedArgs, [file.path]);
        expect(await file.exists(), isFalse);
      },
    );

    testWidgets(
      'SongsPage right-click delete shows confirmation dialog and removes file on Windows',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final musicDir = Directory(p.join(root.path, 'music'))..createSync();
        final supportDir = Directory(p.join(root.path, 'support'));
        final songFile = File(p.join(musicDir.path, 'Artist - Test Song.mp3'))
          ..writeAsStringSync('fake-mp3-content');

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              pathProviderChannel,
              (_) async => supportDir.path,
            );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathProviderChannel, null);
        });

        SharedPreferences.setMockInitialValues({
          'local_music_dirs': [musicDir.path],
        });
        final prefs = await SharedPreferences.getInstance();
        final audioHandler = PlayerAudioHandler();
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

        await tester.runAsync(() async {
          await container
              .read(localSongScanCacheProvider)
              .refresh(directories: [musicDir.path]);
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: (context, child) => buildPrismTestEnvironment(
                context,
                AppToastOverlay(child: child ?? const SizedBox.shrink()),
              ),
              home: const SongsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Test Song'), findsOneWidget);

        // SongRow and its hover InkWell span the full viewport width while
        // keeping content inset at 16dp.
        final rowFinder = find.byType(SongRow);
        final inkWellFinder = find.descendant(
          of: rowFinder,
          matching: find.byType(InkWell),
        );
        expect(tester.getRect(rowFinder).left, closeTo(0, 0.5));
        expect(tester.getRect(rowFinder).right, closeTo(1280, 0.5));
        expect(tester.getRect(inkWellFinder).left, closeTo(0, 0.5));
        expect(tester.getRect(inkWellFinder).right, closeTo(1280, 0.5));

        // Right-click song -> tap 删除.
        await tester.tapAt(
          tester.getCenter(find.text('Test Song')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();

        expect(find.text('删除这首歌曲？'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('songs-delete-confirm-button')),
        );
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (!songFile.existsSync() && find.text('Test Song').evaluate().isEmpty) {
            break;
          }
        }
        await tester.pump(const Duration(milliseconds: 300));

        expect(songFile.existsSync(), isFalse);
        expect(find.text('Test Song'), findsNothing);

        await tester.pump(const Duration(seconds: 4));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('PrismUI full-width settings layout', () {
    testWidgets(
      'SettingsPage cards stretch across the desktop viewport width with 16px horizontal margin',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: buildPrismTestEnvironment,
              home: const SettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cards = find.byType(SettingsCard);
        expect(cards, findsNWidgets(3));
        final firstCardRect = tester.getRect(cards.first);
        expect(firstCardRect.left, closeTo(16, 0.5));
        expect(firstCardRect.right, closeTo(1440 - 16, 0.5));
        expect(firstCardRect.width, closeTo(1408, 1.0));

        // Sub-sections share the same full-width PrismUI layout.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              builder: buildPrismTestEnvironment,
              home: const SettingsPage(section: SettingsSection.about),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final aboutCardRect = tester.getRect(find.byType(SettingsCard).first);
        expect(aboutCardRect.width, closeTo(1408, 1.0));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Desktop AppScrollbar deduplication', () {
    testWidgets(
      'AppScrollbar suppresses MaterialScrollBehavior automatic desktop scrollbar',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppScrollbar(
                controller: controller,
                child: ListView.builder(
                  controller: controller,
                  itemCount: 40,
                  itemBuilder: (_, index) =>
                      SizedBox(height: 50, child: Text('Row $index')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(Scrollbar), findsOneWidget);
        expect(
          find.byWidgetPredicate((widget) => widget is RawScrollbar),
          findsOneWidget,
        );
      },
    );
  });
}
