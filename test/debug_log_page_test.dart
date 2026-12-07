import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/services/app_logger.dart';
import 'package:cy_shine_music/core/services/log_category.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/features/debug/debug_log_entry.dart';
import 'package:cy_shine_music/features/debug/widgets/debug_log_item_row.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/router.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

class _IdlePlayerController extends PlayerController {
  _IdlePlayerController(super.ref, PlayerState initial) {
    state = initial;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('cyshine-debug-ui-test-');
    messenger.setMockMethodCallHandler(pathChannel, (_) async => tempDir.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    AppLogger.configureRecording(preferences);
    await AppLogger.clear();
  });

  tearDownAll(() async {
    await AppLogger.setRecordingCategories({});
    await AppLogger.clear();
    await AppLogger.flush();
    messenger.setMockMethodCallHandler(pathChannel, null);
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('DebugLogEntry parsing and formatting', () {
    test('parses timestamp, scope, category, and levels accurately', () {
      final errorEntry = DebugLogEntry.parse(
        '2026-12-04T15:52:02.123456 [music-source] resolve url failed: timeout',
        id: 1,
      );
      expect(errorEntry.scope, 'music-source');
      expect(errorEntry.category, AppLogCategory.musicSource);
      expect(errorEntry.level, DebugLogLevel.error);
      expect(errorEntry.timeLabel, isNotEmpty);
      expect(errorEntry.message, 'resolve url failed: timeout');

      final benignMetrics = DebugLogEntry.parse(
        '2026-12-04T15:52:03.000 [download] batch completed failed=0 error=null',
        id: 2,
      );
      expect(benignMetrics.category, AppLogCategory.download);
      expect(benignMetrics.level, DebugLogLevel.success);

      final crash = DebugLogEntry.parse(
        '2026-12-04T15:52:04.000 [crash-diagnostic] source=flutter context=build',
        id: 3,
      );
      expect(crash.isCrash, isTrue);
      expect(crash.level, DebugLogLevel.error);

      final tokens = DebugLogEntry.tokenizeQuery('music-source timeout');
      expect(errorEntry.matches(DebugLogFilter.all, tokens), isTrue);
      expect(errorEntry.matches(DebugLogFilter.errors, tokens), isTrue);
      expect(errorEntry.matches(DebugLogFilter.playback, tokens), isFalse);
      expect(benignMetrics.matches(DebugLogFilter.errors, const []), isFalse);
    });

    test('pretty-prints embedded JSON and multi-pair diagnostic messages', () {
      final jsonFormatted = formatDebugLogDetails(
        'start session=1 environment={"platform":"android","version":"1.1.4"}',
      );
      expect(jsonFormatted, isNotNull);
      expect(jsonFormatted, contains('\n'));
      expect(jsonFormatted, contains('"platform": "android"'));

      final pairsFormatted = formatDebugLogDetails(
        'track=abc state=buffering bitrate=320',
      );
      expect(pairsFormatted, isNotNull);
      expect(pairsFormatted!.split('\n'), hasLength(3));

      expect(formatDebugLogDetails('simple single message'), isNull);
    });
  });

  group('DebugLogPage UI and bottom clearance', () {
    testWidgets(
      'floating capsule dock and mini player do not obscure the latest log row',
      (tester) async {
        await tester.runAsync(() async {
          await AppLogger.setRecordingCategories(AppLogCategory.values.toSet());
          for (var i = 1; i <= 26; i++) {
            await AppLogger.write('player', 'playback-item-$i ready');
          }
          await AppLogger.flush();
        });

        await _pumpDebugPage(
          tester,
          navigationMode: AppNavigationMode.floatingCapsule,
          playerState: const PlayerState(
            track: PlayerTrack(
              id: 'tx:test',
              kind: PlayerTrackKind.remote,
              title: '调试测试曲目',
              artist: '测试歌手',
              album: '测试专辑',
              sourceLabel: 'QQ',
              qualityLabel: '320k',
            ),
          ),
        );

        final dockRect = tester.getRect(
          find.byKey(const ValueKey('floating-navigation-dock')),
        );
        final lastRowFinder = find.text('playback-item-26 ready');
        expect(lastRowFinder, findsOneWidget);
        final lastRowRect = tester.getRect(lastRowFinder);
        // The last row must sit cleanly above the floating dock (and mini player).
        expect(lastRowRect.bottom, lessThan(dockRect.top - 48));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'native navigation mode with floating mini player clears the last row',
      (tester) async {
        await tester.runAsync(() async {
          await AppLogger.setRecordingCategories(AppLogCategory.values.toSet());
          for (var i = 1; i <= 26; i++) {
            await AppLogger.write('search', 'search-entry-$i ok');
          }
          await AppLogger.flush();
        });

        await _pumpDebugPage(
          tester,
          navigationMode: AppNavigationMode.native,
          playerState: const PlayerState(
            track: PlayerTrack(
              id: 'wy:test',
              kind: PlayerTrackKind.remote,
              title: '原生导航测试',
              artist: '歌手',
              album: '专辑',
              sourceLabel: '网易云',
              qualityLabel: '320k',
            ),
          ),
        );

        final navRect = tester.getRect(
          find.byKey(const ValueKey('native-navigation-bar')),
        );
        final lastRowFinder = find.text('search-entry-26 ok');
        expect(lastRowFinder, findsOneWidget);
        final lastRowRect = tester.getRect(lastRowFinder);
        expect(lastRowRect.bottom, lessThan(navRect.top - 56));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'supports search, category/error chips, detail sheet, and header menu',
      (tester) async {
        await tester.runAsync(() async {
          await AppLogger.setRecordingCategories(AppLogCategory.values.toSet());
          await AppLogger.write(
            'player',
            'start environment={"platform":"android","version":"1.1.4"}',
          );
          await AppLogger.write('music-source', 'resolve url failed: timeout');
          await AppLogger.write('download', 'saved track done');
          await AppLogger.flush();
        });

        await _pumpDebugPage(tester);

        expect(find.byType(DebugLogItemRow), findsNWidgets(3));
        expect(
          find.byKey(const ValueKey('debug-log-follow-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('debug-log-refresh-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('debug-log-more-menu')),
          findsOneWidget,
        );

        // Filter to errors only.
        await tester.tap(find.byKey(const ValueKey('debug-log-filter-errors')));
        await _pumpUi(tester);
        expect(find.byType(DebugLogItemRow), findsOneWidget);
        expect(find.text('resolve url failed: timeout'), findsOneWidget);

        // Reset filter restores all 3 rows.
        await tester.tap(find.byKey(const ValueKey('debug-log-reset-filter')));
        await _pumpUi(tester);
        expect(find.byType(DebugLogItemRow), findsNWidgets(3));

        // Search keyword filters cleanly.
        await tester.enterText(
          find.byKey(const ValueKey('debug-log-search-field')),
          'environment',
        );
        await _pumpUi(tester);
        expect(find.byType(DebugLogItemRow), findsOneWidget);

        // Tap row to open PrismUI detail sheet with formatted JSON view.
        await tester.tap(find.byType(DebugLogItemRow).first);
        await _pumpUi(tester);
        expect(
          find.byKey(const ValueKey('debug-log-detail-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('debug-log-detail-mode')),
          findsOneWidget,
        );
        expect(find.text('复制原始行'), findsOneWidget);

        // Dismiss sheet.
        await tester.binding.handlePopRoute();
        await _pumpUi(tester);
        expect(
          find.byKey(const ValueKey('debug-log-detail-sheet')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'scrolling up pauses follow-tail and shows floating jump pill clear of dock',
      (tester) async {
        await tester.runAsync(() async {
          await AppLogger.setRecordingCategories(AppLogCategory.values.toSet());
          for (var i = 1; i <= 30; i++) {
            await AppLogger.write('groove-shift', 'transition-step-$i ok');
          }
          await AppLogger.flush();
        });

        await _pumpDebugPage(tester);

        // Scroll upward to inspect older entries -> auto-pauses followTail.
        await tester.drag(
          find.byKey(const PageStorageKey('debug-log-scroll')),
          const Offset(0, 600),
        );
        await _pumpUi(tester);
        expect(find.text('已暂停尾随'), findsOneWidget);

        // Emit a live log while paused -> jump pill shows unread count above dock.
        await tester.runAsync(() async {
          await AppLogger.write('groove-shift', 'live-new-transition-event');
          await AppLogger.flush();
        });
        await _pumpUi(tester);

        final jumpPill = find.byKey(const ValueKey('debug-log-jump-bottom'));
        expect(jumpPill, findsOneWidget);
        expect(find.text('有 1 条新日志'), findsOneWidget);

        final pillRect = tester.getRect(jumpPill);
        final dockRect = tester.getRect(
          find.byKey(const ValueKey('floating-navigation-dock')),
        );
        expect(pillRect.bottom, lessThanOrEqualTo(dockRect.top));

        // Tap jump pill -> resumes live tail and reveals latest line.
        await tester.tap(jumpPill);
        await _pumpUi(tester);
        expect(find.text('实时尾随'), findsOneWidget);
        expect(find.text('live-new-transition-event'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('uses PrismUI settings surface matching AppBar in light mode', (
      tester,
    ) async {
      await _pumpDebugPage(tester);
      final scaffold = tester.widget<Scaffold>(
        find
            .ancestor(
              of: find.byType(prism.ScrollToEndBox),
              matching: find.byType(Scaffold),
            )
            .first,
      );
      final context = tester.element(find.byType(prism.ScrollToEndBox));
      expect(
        scaffold.backgroundColor,
        Theme.of(context).colorScheme.appSettingsSurface,
      );
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _pumpDebugPage(
  WidgetTester tester, {
  AppNavigationMode navigationMode = AppNavigationMode.floatingCapsule,
  PlayerState playerState = const PlayerState(),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final preferences = await SharedPreferences.getInstance();
  await preferences.setString('navigation_mode', navigationMode.code);
  final audioHandler = PlayerAudioHandler();
  final router = createAppRouter(initialLocation: '/debug');
  addTearDown(router.dispose);
  addTearDown(() => unawaited(audioHandler.disposeHandler()));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        playerAudioHandlerProvider.overrideWithValue(audioHandler),
        playerControllerProvider.overrideWith(
          (ref) => _IdlePlayerController(ref, playerState),
        ),
      ],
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
  // Let DebugLogPage's multi-step disk read (exists + readAsLines) finish
  // across real async I/O and FakeAsync microtask hops.
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _pumpUi(tester);
}

Future<void> _pumpUi(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
