import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/music_sources/music_source_models.dart';
import 'package:cy_shine_music/core/music_sources/music_source_runtime.dart';
import 'package:cy_shine_music/core/music_sources/music_source_store.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/features/music_sources/music_source_page.dart';
import 'package:cy_shine_music/features/music_sources/widgets/music_source_card.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/shell/widgets/shell_header.dart';
import 'package:cy_shine_music/features/startup/startup_gate.dart';
import 'package:cy_shine_music/router.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'music source page uses one shell header and returns to network settings',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter(initialLocation: '/settings/network');
      addTearDown(() {
        router.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
          ],
          child: MaterialApp.router(
            builder: buildPrismTestEnvironment,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            routerConfig: router,
          ),
        ),
      );
      await _pumpUi(tester);

      await tester.tap(find.text('音源管理'));
      await _pumpUi(tester);

      expect(
        find.descendant(
          of: find.byType(ShellHeader),
          matching: find.text('音源管理'),
        ),
        findsOneWidget,
      );
      expect(find.byType(SliverAppBar), findsNothing);
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.byTooltip('返回上一页').hitTestable(), findsOneWidget);
      final localImport = find.widgetWithText(FilledButton, '本地导入');
      final buttonTheme = FilledButtonTheme.of(
        tester.element(localImport),
      ).style;
      expect(buttonTheme?.shape?.resolve({}), isA<StadiumBorder>());

      expect(await tester.binding.handlePopRoute(), isTrue);
      await _pumpUi(tester);
      expect(
        router.routeInformationProvider.value.uri.path,
        '/settings/network',
      );
      expect(
        find.descendant(
          of: find.byType(ShellHeader),
          matching: find.text('音源与网络'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'URL import hands off between dialogs without duplicating router',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter(initialLocation: '/settings/sources');
      addTearDown(() {
        router.dispose();
        unawaited(audioHandler.disposeHandler());
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            playerAudioHandlerProvider.overrideWithValue(audioHandler),
          ],
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            routerConfig: router,
            builder: (context, child) => buildPrismTestEnvironment(
              context,
              AppToastOverlay(
                child: StartupGate(child: child ?? const SizedBox.shrink()),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 700));

      await tester.tap(find.widgetWithText(OutlinedButton, 'URL 导入'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(EditableText),
        'https://example.com/music-source.js',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '导入'));
      await tester.pumpAndSettle();

      expect(find.text('运行第三方音源'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile source rows omit music-note icon, tap to activate, and swipe left to delete',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      var activationCount = 0;
      var deleteCount = 0;
      final record = _record('source-test', name: '测试音源', version: 'v27');

      await tester.pumpWidget(
        MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: AppTheme.light(),
          home: Scaffold(
            body: MusicSourceCard(
              record: record,
              enabled: false,
              priority: null,
              busy: false,
              activating: false,
              onToggle: (enabled) {
                if (enabled) activationCount++;
              },
              onDelete: () => deleteCount++,
            ),
          ),
        ),
      );

      expect(find.byType(ListTile), findsNothing);
      expect(find.byIcon(Icons.music_note_rounded), findsNothing);
      expect(find.text('v27'), findsOneWidget);
      expect(find.text('vv27'), findsNothing);
      final slidable = tester.widget<Slidable>(find.byType(Slidable));
      expect(slidable.startActionPane, isNull);
      expect(slidable.endActionPane, isNotNull);
      expect(slidable.enabled, isTrue);

      await tester.tap(find.text('测试音源'));
      expect(activationCount, 1);

      await tester.drag(find.byType(MusicSourceCard), const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('music-source-delete-action')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('music-source-delete-action')));
      expect(deleteCount, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows source row avoids row-tap toggle and extra buttons, exposing actions via right-click',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      bool? toggledValue;
      var promoteCount = 0;
      var updateCount = 0;
      var deleteCount = 0;
      final record = _record('backup-source', name: '备用音源', version: '1.0');

      await tester.pumpWidget(
        MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: AppTheme.light(),
          home: Scaffold(
            body: MusicSourceCard(
              record: record,
              enabled: true,
              priority: 2,
              dragIndex: 1,
              canReorder: true,
              busy: false,
              activating: false,
              onToggle: (enabled) => toggledValue = enabled,
              onPromotePrimary: () => promoteCount++,
              onUpdate: () => updateCount++,
              onDelete: () => deleteCount++,
            ),
          ),
        ),
      );

      expect(find.text('备用 1'), findsOneWidget);
      expect(find.byIcon(Icons.music_note_rounded), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      final slidable = tester.widget<Slidable>(find.byType(Slidable));
      expect(slidable.enabled, isFalse);

      // Clicking the row body on Windows does not toggle the switch.
      await tester.tap(find.text('备用音源'));
      expect(toggledValue, isNull);

      // Clicking the switch itself toggles it.
      await tester.tap(
        find.byKey(const ValueKey('music-source-enabled-backup-source')),
      );
      expect(toggledValue, isFalse);

      // Right-clicking opens context menu with 设为首选 / 检查更新 / 删除.
      await tester.tapAt(
        tester.getCenter(find.text('备用音源')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('设为首选'), findsOneWidget);
      expect(find.text('检查更新'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      await tester.tap(find.text('设为首选'));
      await tester.pumpAndSettle();
      expect(promoteCount, 1);

      await tester.tapAt(
        tester.getCenter(find.text('备用音源')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(updateCount, 1);

      await tester.tapAt(
        tester.getCenter(find.text('备用音源')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(deleteCount, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MusicSourcePage groups enabled and disabled sources and supports drag reorder and context-menu promote',
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });

      final prefs = await SharedPreferences.getInstance();
      final s1 = _record('s1', name: '首选源', version: '1.0');
      final s2 = _record('s2', name: '次选源', version: '2.0');
      final s3 = _record('s3', name: '停用源', version: '3.0');
      final store = _MemorySourceStore(
        prefs,
        MusicSourceState(
          records: [s1, s2, s3],
          enabledIds: const ['s1', 's2'],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          musicSourceStoreProvider.overrideWithValue(store),
          musicSourceRuntimeProvider.overrideWithValue(_NoopRuntime()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(musicSourceControllerProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            theme: AppTheme.light(),
            home: const Scaffold(body: MusicSourcePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已启用'), findsOneWidget);
      expect(find.text('未启用'), findsOneWidget);
      expect(find.text('2/5'), findsOneWidget);
      expect(find.byIcon(Icons.music_note_rounded), findsNothing);

      final p1 = find.byKey(const ValueKey('music-source-priority-s1'));
      final p2 = find.byKey(const ValueKey('music-source-priority-s2'));
      expect(
        find.descendant(of: p1, matching: find.text('首选')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: p2, matching: find.text('备用 1')),
        findsOneWidget,
      );

      // Drag s2's handle above s1 to make s2 primary.
      final handle2 = find.byKey(const ValueKey('music-source-drag-s2'));
      final row1Top = tester.getTopLeft(
        find.byKey(const ValueKey('enabled-source-s1')),
      );
      final start = tester.getCenter(handle2);
      final deltaY = row1Top.dy - start.dy - 12;
      await tester.timedDrag(
        handle2,
        Offset(0, deltaY),
        const Duration(milliseconds: 350),
      );
      await tester.pumpAndSettle();

      expect(
        container.read(musicSourceControllerProvider).requireValue.enabledIds,
        ['s2', 's1'],
      );
      expect(
        find.descendant(of: p2, matching: find.text('首选')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: p1, matching: find.text('备用 1')),
        findsOneWidget,
      );

      // Right-click s1 (now 备用 1) -> 设为首选 moves s1 back to #1.
      await tester.tapAt(
        tester.getCenter(find.text('首选源')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('设为首选'), findsOneWidget);
      await tester.tap(find.text('设为首选'));
      await tester.pumpAndSettle();

      expect(
        container.read(musicSourceControllerProvider).requireValue.enabledIds,
        ['s1', 's2'],
      );
      expect(
        find.descendant(of: p1, matching: find.text('首选')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: p2, matching: find.text('备用 1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

MusicSourceRecord _record(
  String id, {
  required String name,
  required String version,
}) {
  return MusicSourceRecord(
    id: id,
    name: name,
    description: '',
    author: 'Tester',
    homepage: '',
    version: version,
    origin: 'test',
    importedAt: DateTime.utc(2026, 7, 30),
    updatedAt: DateTime.utc(2026, 7, 30),
    capabilities: const {
      MusicSource.kw: [Quality.k128, Quality.flac],
    },
  );
}

class _MemorySourceStore extends MusicSourceStore {
  _MemorySourceStore(super.preferences, this.current);

  MusicSourceState current;

  @override
  Future<MusicSourceState> load() async => current;

  @override
  Future<void> save(MusicSourceState state) async {
    current = state;
  }
}

class _NoopRuntime extends MusicSourceRuntime {
  _NoopRuntime() : super(Dio());

  @override
  Future<void> disposeRuntime() async {}
}

Future<void> _pumpUi(WidgetTester tester) async {
  for (var index = 0; index < 12; index++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
