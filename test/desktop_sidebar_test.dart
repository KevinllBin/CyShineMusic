import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:prism_ui/icons/animated_glyph.dart';
import 'package:prism_ui/icons/caption_icon.dart';
import 'package:prism_ui/icons/glyph.dart';
import 'package:prism_ui/icons/glyph_painter.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/playlist_info.dart';
import 'package:cy_shine_music/core/services/desktop_window_service.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/app_toast.dart';
import 'package:cy_shine_music/core/ui/music_action_glyphs.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/playlists/lx_playlist_import.dart';
import 'package:cy_shine_music/features/playlists/playlist_models.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';
import 'package:cy_shine_music/features/playlists/widgets/playlist_artwork.dart';
import 'package:cy_shine_music/features/settings/settings_page.dart';
import 'package:cy_shine_music/features/settings/widgets/appearance_theme_settings.dart';
import 'package:cy_shine_music/features/shell/desktop_app_shell.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_sidebar.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_title_bar.dart';
import 'package:cy_shine_music/features/songs/local_song_scan_cache.dart';
import 'package:cy_shine_music/router.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'desktop shell hides source sidebar item and top source status pill, and supports playlist right-click rename/delete',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tempRoot = Directory.systemTemp.createTempSync(
        'cyshine-desktop-sidebar-test-',
      );
      final musicDir = Directory(p.join(tempRoot.path, 'music'))..createSync();
      final supportDir = Directory(p.join(tempRoot.path, 'support'));
      File(p.join(musicDir.path, 'demo.mp3')).writeAsStringSync('audio');
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            pathProviderChannel,
            (_) async => supportDir.path,
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, null);
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final now = DateTime.utc(2026, 12, 9);
      final playlist = LocalPlaylist(
        id: 'pl-1',
        name: '夜晚循环',
        tracks: const [],
        createdAt: now,
        updatedAt: now,
      );
      SharedPreferences.setMockInitialValues({
        localPlaylistsStorageKey: [jsonEncode(playlist.toJson())],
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
      final router = GoRouter(
        initialLocation: '/playlists/pl-1',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/songs',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/songs',
                builder: (_, _) => const SizedBox(key: ValueKey('page-songs')),
              ),
              GoRoute(
                path: '/playlists',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-playlists')),
              ),
              GoRoute(
                path: '/playlists/:id',
                builder: (_, state) => Text('detail:${state.pathParameters['id']}'),
              ),
              GoRoute(
                path: '/settings',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-settings')),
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
            builder: (context, child) => buildPrismTestEnvironment(
              context,
              AppToastOverlay(child: child ?? const SizedBox.shrink()),
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sidebar omits 音源管理 and title bar omits top source status pill.
      // Refresh library button is scoped to the local Songs library route so
      // non-library pages (like Discover/Playlists) do not stack two refreshes.
      expect(find.text('音源管理'), findsNothing);
      expect(find.text('未启用音源'), findsNothing);
      expect(find.text('音源加载中'), findsNothing);
      expect(
        find.byKey(const ValueKey('desktop-refresh-library-button')),
        findsNothing,
      );

      router.go('/songs');
      await tester.pumpAndSettle();
      final titleBar = tester.widget<DesktopTitleBar>(
        find.byType(DesktopTitleBar),
      );
      expect(titleBar.trailing, isNotNull);
      final refreshButton = find.byKey(
        const ValueKey('desktop-refresh-library-button'),
      );
      expect(refreshButton, findsOneWidget);
      final titleBarRect = tester.getRect(find.byType(DesktopTitleBar));
      final refreshRect = tester.getRect(refreshButton);
      final fullscreenRect = tester.getRect(find.byTooltip('全屏'));
      final minimizeRect = tester.getRect(find.byTooltip('最小化'));
      expect(refreshRect.top, closeTo(titleBarRect.top, 0.5));
      expect(refreshRect.bottom, closeTo(titleBarRect.bottom, 0.5));
      expect(refreshRect.width, closeTo(minimizeRect.width, 0.5));
      expect(refreshRect.right, closeTo(fullscreenRect.left, 0.5));
      expect(fullscreenRect.right, closeTo(minimizeRect.left, 0.5));
      expect(
        find.descendant(
          of: refreshButton,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DesktopTitleBarIcon &&
                w.glyph == DesktopTitleBarGlyph.refresh,
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(refreshButton);
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
            container.read(localSongScanCacheProvider).snapshot != null) {
          break;
        }
      }
      await tester.pumpAndSettle();
      expect(
        container.read(localSongScanCacheProvider).snapshot?.files,
        hasLength(1),
      );
      expect(find.textContaining('刷新失败'), findsNothing);

      router.go('/playlists/pl-1');
      await tester.pumpAndSettle();

      // Right-click sidebar playlist -> context menu with 重命名 & 删除.
      final playlistItem = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-1'),
      );
      expect(playlistItem, findsOneWidget);
      await tester.tapAt(
        tester.getCenter(playlistItem),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(find.byType(prism.PopupMenu), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      // Rename the playlist via context menu.
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(find.text('重命名歌单'), findsOneWidget);
      await tester.enterText(find.byType(prism.TextField), '深夜常听');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(container.read(localPlaylistsProvider).single.name, '深夜常听');
      expect(find.text('深夜常听'), findsOneWidget);

      // Right-click again and delete the currently viewed playlist.
      await tester.tapAt(
        tester.getCenter(playlistItem),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除这个歌单？'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();

      expect(container.read(localPlaylistsProvider), isEmpty);
      expect(playlistItem, findsNothing);
      expect(router.routeInformationProvider.value.uri.path, '/songs');

      // Drain the 3-second toastification auto-dismiss timer before teardown.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Prism desktop sidebar keeps icon alignment on collapse, aligns indicator across dividers, supports compact overlay, and applies Windows backdrop opacity',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const desktopWindowChannel = MethodChannel(
        'cy_shine_music/desktop_window',
      );
      final backdropCalls = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, (call) async {
            if (call.method == 'setBackdrop') {
              backdropCalls.add(
                Map<Object?, Object?>.from(call.arguments as Map),
              );
              return 0.5;
            }
            if (call.method == 'enableFrameless') return true;
            if (call.method == 'isMaximized') return false;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopWindowChannel, null);
      });

      final now = DateTime.utc(2026, 12, 9);
      final playlist = LocalPlaylist(
        id: 'pl-night',
        name: '深夜歌单',
        tracks: const [],
        createdAt: now,
        updatedAt: now,
      );
      SharedPreferences.setMockInitialValues({
        localPlaylistsStorageKey: [jsonEncode(playlist.toJson())],
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      final router = GoRouter(
        initialLocation: '/songs',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/songs',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/songs',
                builder: (_, _) => const SizedBox(key: ValueKey('page-songs')),
              ),
              GoRoute(
                path: '/discover',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-discover')),
              ),
              GoRoute(
                path: '/search',
                builder: (_, _) => const SizedBox(key: ValueKey('page-search')),
              ),
              GoRoute(
                path: '/downloads',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-downloads')),
              ),
              GoRoute(
                path: '/playlists',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-playlists')),
              ),
              GoRoute(
                path: '/playlists/:id',
                builder: (_, state) =>
                    Text('playlist:${state.pathParameters['id']}'),
              ),
              GoRoute(
                path: '/settings',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-settings')),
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

      // Plan A split layout: sidebar runs full-height from y=0 and the
      // seamless content title bar spans the right pane without a divider or
      // separate chrome fill, while rendering Windows 11 CaptionIcons.
      final sidebarRect = tester.getRect(find.byType(DesktopSidebar));
      final titleBarRect = tester.getRect(find.byType(DesktopTitleBar));
      final titleBarWidget = tester.widget<DesktopTitleBar>(
        find.byType(DesktopTitleBar),
      );
      expect(sidebarRect.top, 0);
      expect(sidebarRect.height, 900);
      expect(titleBarRect.top, 0);
      expect(titleBarRect.left, closeTo(sidebarRect.right, 0.5));
      expect(titleBarRect.right, 1440);
      expect(titleBarWidget.backgroundColor, isNull);
      expect(titleBarWidget.showBottomDivider, isFalse);
      final contentSurface = tester.widget<ColoredBox>(
        find.byKey(const ValueKey('desktop-content-surface')),
      );
      expect(
        contentSurface.color,
        Theme.of(tester.element(find.byType(DesktopTitleBar))).colorScheme.surface,
      );
      expect(find.byType(CaptionIcon), findsNWidgets(3));

      // Sidebar blur starts off by default (matching FlClash): opaque chromeSurface & pageBg.
      expect(backdropCalls, isNotEmpty);
      expect(backdropCalls.last['enabled'], isFalse);
      final prismScheme = prism.Theme.of(
        tester.element(find.byType(DesktopSidebar)),
      ).colorScheme;
      prism.Surface readSidebarSurface() => tester.widget<prism.Surface>(
        find
            .descendant(
              of: find.byType(DesktopSidebar),
              matching: find.byType(prism.Surface),
            )
            .first,
      );
      expect(readSidebarSurface().color, prismScheme.chromeSurface);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        prism.SurfaceLevel.page.colorOf(prismScheme),
      );

      // Turning on desktopSidebarBlur enables the native backdrop and translucent chrome.
      await container
          .read(settingsProvider.notifier)
          .setDesktopSidebarBlur(true);
      await tester.pumpAndSettle();
      expect(backdropCalls.last['enabled'], isTrue);
      expect(
        readSidebarSurface().color,
        prismScheme.chromeSurface.withValues(alpha: 0.5),
      );
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        Colors.transparent,
      );

      // Turning it back off restores opaque chromeSurface immediately.
      await container
          .read(settingsProvider.notifier)
          .setDesktopSidebarBlur(false);
      await tester.pumpAndSettle();
      expect(backdropCalls.last['enabled'], isFalse);
      expect(readSidebarSurface().color, prismScheme.chromeSurface);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
        prism.SurfaceLevel.page.colorOf(prismScheme),
      );

      // Selected glyph fills to 1.0 while unselected glyph stays 0.0.
      double fillOf(Glyph glyph) {
        final glyphFinder = find.byWidgetPredicate(
          (w) => w is AnimatedGlyph && w.glyph == glyph,
        );
        final paint = tester.widget<CustomPaint>(
          find.descendant(of: glyphFinder, matching: find.byType(CustomPaint)),
        );
        return (paint.painter! as GlyphPainter).fill;
      }

      expect(fillOf(MusicActionGlyphs.sidebarSongs), 1.0);
      expect(fillOf(MusicActionGlyphs.sidebarDiscover), 0.0);

      // Record expanded width and icon horizontal center, then collapse with Ctrl+B.
      final sidebarFinder = find.byType(prism.NavigationSidebar);
      expect(tester.getSize(sidebarFinder).width, 220);
      final songsIconCenterX = tester
          .getCenter(
            find.byWidgetPredicate(
              (w) =>
                  w is AnimatedGlyph &&
                  w.glyph == MusicActionGlyphs.sidebarSongs,
            ),
          )
          .dx;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(tester.getSize(sidebarFinder).width, 48);
      final collapsedSongsIconCenterX = tester
          .getCenter(
            find.byWidgetPredicate(
              (w) =>
                  w is AnimatedGlyph &&
                  w.glyph == MusicActionGlyphs.sidebarSongs,
            ),
          )
          .dx;
      expect(collapsedSongsIconCenterX, closeTo(songsIconCenterX, 0.01));

      // Expand again and navigate across both dividers to the user playlist.
      await tester.tap(find.byTooltip('展开侧栏 (Ctrl+B)'));
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebarFinder).width, 220);

      final playlistFinder = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-night'),
      );
      await tester.tap(playlistFinder);
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/playlists/pl-night',
      );

      // Selection indicator aligns vertically with the playlist row past two dividers.
      final indicatorFinder = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is ShapeDecoration &&
            (w.decoration as ShapeDecoration).color == prismScheme.primary,
      );
      expect(indicatorFinder, findsOneWidget);
      final indicatorRect = tester.getRect(indicatorFinder);
      final playlistRect = tester.getRect(playlistFinder);
      expect(indicatorRect.center.dy, closeTo(playlistRect.center.dy, 0.5));

      // Compact window (< 960px): rail stays 48dp and toggle opens elevated overlay pane.
      tester.view.physicalSize = const Size(900, 700);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebarFinder).width, 48);
      final contentBefore = tester.getSize(find.text('playlist:pl-night')).width;

      await tester.tap(find.byTooltip('展开侧栏 (Ctrl+B)'));
      await tester.pumpAndSettle();

      final overlayPane = find.byWidgetPredicate(
        (w) => w is prism.Surface && w.elevation > 0,
      );
      expect(overlayPane, findsOneWidget);
      expect(tester.getSize(sidebarFinder).width, 48);
      expect(
        tester.getSize(find.text('playlist:pl-night')).width,
        contentBefore,
      );

      // Escape dismisses the overlay pane cleanly.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(overlayPane, findsNothing);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppearanceThemeSettings exposes sidebar background blur toggle defaulting to off on Windows',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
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
            theme: AppTheme.light(),
            builder: buildPrismTestEnvironment,
            home: const Scaffold(
              body: SingleChildScrollView(child: AppearanceThemeSettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).desktopSidebarBlur, isFalse);
      final blurRow = find.byKey(const ValueKey('desktop-sidebar-blur-switch'));
      expect(blurRow, findsOneWidget);
      expect(find.text('侧边栏'), findsOneWidget);
      expect(find.text('背景模糊'), findsOneWidget);

      await tester.ensureVisible(blurRow);
      await tester.tap(blurRow);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).desktopSidebarBlur, isTrue);
    },
  );

  testWidgets(
    'desktop title bar shows logo only without title or back button, and sidebar shows playlist cover thumbnails with mouse drag-to-reorder',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.utc(2026, 12, 10);
      final playlists = [
        LocalPlaylist(
          id: 'pl-1',
          name: '流行指数榜',
          tracks: const [],
          createdAt: now,
          updatedAt: now,
          originPlaylistId: 'chart-1',
          originSourceCode: 'tx',
        ),
        LocalPlaylist(
          id: 'pl-2',
          name: '深夜歌单',
          tracks: const [],
          createdAt: now,
          updatedAt: now,
        ),
        LocalPlaylist(
          id: 'pl-3',
          name: '通勤必备',
          tracks: const [],
          createdAt: now,
          updatedAt: now,
        ),
      ];
      SharedPreferences.setMockInitialValues({
        localPlaylistsStorageKey: [
          for (final playlist in playlists) jsonEncode(playlist.toJson()),
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      final router = GoRouter(
        initialLocation: '/songs',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/songs',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/songs',
                builder: (_, _) => const SizedBox(key: ValueKey('page-songs')),
              ),
              GoRoute(
                path: '/playlists/:id',
                builder: (_, state) =>
                    Text('playlist:${state.pathParameters['id']}'),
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

      // Push a route so GoRouter.canPop() is true; title bar must still omit
      // both the back button and the "CyshineMusic" label, keeping only the logo.
      unawaited(router.push('/playlists/pl-1'));
      await tester.pumpAndSettle();
      expect(router.canPop(), isTrue);

      final titleBarFinder = find.byType(DesktopTitleBar);
      final sidebarDragHeaderFinder = find.byKey(
        const ValueKey('desktop-sidebar-drag-header'),
      );
      expect(
        find.descendant(of: titleBarFinder, matching: find.text('CyshineMusic')),
        findsNothing,
      );
      expect(
        find.descendant(of: titleBarFinder, matching: find.byTooltip('返回')),
        findsNothing,
      );
      final logoFinder = find.descendant(
        of: sidebarDragHeaderFinder,
        matching: find.byType(Image),
      );
      expect(logoFinder, findsOneWidget);
      final logoCenterX = tester.getCenter(logoFinder).dx;
      final songsIconCenterX = tester
          .getCenter(
            find.byWidgetPredicate(
              (w) =>
                  w is AnimatedGlyph &&
                  w.glyph == MusicActionGlyphs.sidebarSongs,
            ),
          )
          .dx;
      expect(logoCenterX, closeTo(songsIconCenterX, 0.5));

      // Playlists render PlaylistCover thumbnails instead of AppGlyphs.star.
      expect(
        find.byWidgetPredicate(
          (w) => w is AnimatedGlyph && w.glyph == prism_glyphs.AppGlyphs.star,
        ),
        findsNothing,
      );
      final coverFinders = find.descendant(
        of: find.byType(DesktopSidebar),
        matching: find.byType(PlaylistCover),
      );
      expect(coverFinders, findsNWidgets(3));
      expect(
        tester.getCenter(coverFinders.first).dx,
        closeTo(songsIconCenterX, 0.5),
      );

      // Small mouse click jitter (2px) on a draggable playlist still navigates
      // cleanly instead of initiating a reorder drag.
      final pl2Finder = find.byKey(const ValueKey('desktop-sidebar-playlist-pl-2'));
      final clickGesture = await tester.startGesture(
        tester.getCenter(pl2Finder),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      );
      await clickGesture.moveBy(const Offset(0, 2));
      await clickGesture.up();
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/playlists/pl-2');

      // Right-click on a draggable playlist still opens the context menu.
      await tester.tapAt(
        tester.getCenter(pl2Finder),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      await tester.tapAt(const Offset(1000, 500));
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsNothing);

      // Drag the selected first/second playlist ("pl-2" at index 1) to top (index 0)
      // using a primary mouse drag and verify order + persistence + indicator.
      final pl1Finder = find.byKey(const ValueKey('desktop-sidebar-playlist-pl-1'));
      final pl3Finder = find.byKey(const ValueKey('desktop-sidebar-playlist-pl-3'));
      final startPos = tester.getCenter(pl1Finder);
      final targetPos = tester.getCenter(pl3Finder) + const Offset(0, 12);

      final drag = await tester.startGesture(
        startPos,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryButton,
      );
      await tester.pump(const Duration(milliseconds: 16));
      const steps = 10;
      for (var i = 1; i <= steps; i++) {
        await drag.moveTo(Offset.lerp(startPos, targetPos, i / steps)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await tester.pumpAndSettle();

      expect(
        container.read(localPlaylistsProvider).map((p) => p.id).toList(),
        ['pl-2', 'pl-3', 'pl-1'],
      );
      expect(
        tester.getCenter(pl2Finder).dy,
        lessThan(tester.getCenter(pl3Finder).dy),
      );
      expect(
        tester.getCenter(pl3Finder).dy,
        lessThan(tester.getCenter(pl1Finder).dy),
      );

      // Selection indicator tracks the moved selected playlist ("pl-2") cleanly.
      final prismScheme = prism.Theme.of(
        tester.element(find.byType(DesktopSidebar)),
      ).colorScheme;
      final indicatorFinder = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is ShapeDecoration &&
            (w.decoration as ShapeDecoration).color == prismScheme.primary,
      );
      expect(indicatorFinder, findsOneWidget);
      expect(
        tester.getCenter(indicatorFinder).dy,
        closeTo(tester.getCenter(pl2Finder).dy, 0.5),
      );

      // Verify persisted order in SharedPreferences.
      final storedIds = (prefs.getStringList(localPlaylistsStorageKey) ?? [])
          .map((raw) => (jsonDecode(raw) as Map<String, dynamic>)['id'])
          .toList();
      expect(storedIds, ['pl-2', 'pl-3', 'pl-1']);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop sidebar replaces 歌单管理 with 新建歌单 popup menu (create / online import / LX import) and supports updating playlists and leaderboards via context menu',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.utc(2026, 12, 10);
      final playlists = [
        LocalPlaylist(
          id: 'pl-local',
          name: '自建歌单',
          tracks: const [],
          createdAt: now,
          updatedAt: now,
        ),
        LocalPlaylist(
          id: 'pl-online',
          name: '收藏歌单',
          tracks: [
            PlaylistTrack.fromMusicInfo(_testMusic('old-1', '旧歌', MusicSource.kw)),
          ],
          createdAt: now,
          updatedAt: now,
          originPlaylistId: '1082685104',
          originSourceCode: MusicSource.kw.code,
          onlineTrackIds: const ['music:kw:old-1'],
        ),
        LocalPlaylist(
          id: 'pl-board',
          name: '流行指数榜',
          tracks: [
            PlaylistTrack.fromMusicInfo(_testMusic('b-old', '旧榜歌', MusicSource.tx)),
          ],
          createdAt: now,
          updatedAt: now,
          originPlaylistId: 'leaderboard:4',
          originSourceCode: MusicSource.tx.code,
          onlineTrackIds: const ['music:tx:b-old'],
        ),
      ];
      SharedPreferences.setMockInitialValues({
        localPlaylistsStorageKey: [
          for (final playlist in playlists) jsonEncode(playlist.toJson()),
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final fakeApi = _FakeDesktopPlaylistApi();
      final lxPayload = {
        'type': 'playListPart_v2',
        'data': {
          'id': 'lx-test',
          'name': '洛雪导入歌单',
          'list': [
            {
              'id': 'lx-1',
              'name': '洛雪曲目',
              'singer': '测试歌手',
              'source': 'kw',
              'interval': '03:10',
              'meta': {
                'songId': 'lx-1',
                'albumName': '测试专辑',
                'qualitys': [
                  {'type': '320k', 'size': '4M'},
                ],
              },
            },
          ],
        },
      };
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          musicApiProvider.overrideWithValue(fakeApi),
          lxPlaylistFilePickerProvider.overrideWithValue(
            () async => LxPlaylistPickedFile(
              name: 'test.json',
              bytes: utf8.encode(jsonEncode(lxPayload)),
            ),
          ),
        ],
      );
      final router = GoRouter(
        initialLocation: '/songs',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/songs',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/songs',
                builder: (_, _) => const SizedBox(key: ValueKey('page-songs')),
              ),
              GoRoute(
                path: '/playlists/import',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-playlists-import')),
              ),
              GoRoute(
                path: '/playlists/:id',
                builder: (_, state) =>
                    Text('playlist:${state.pathParameters['id']}'),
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

      // 歌单管理 is removed; 新建歌单 takes its place.
      expect(find.text('歌单管理'), findsNothing);
      final createAction = find.byKey(
        const ValueKey('desktop-sidebar-create-playlist'),
      );
      expect(createAction, findsOneWidget);
      expect(find.text('新建歌单'), findsOneWidget);

      // Clicking 新建歌单 opens the menu without changing the current route.
      await tester.tap(createAction);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/songs');
      expect(find.byType(prism.PopupMenu), findsOneWidget);
      expect(find.text('新建空歌单'), findsOneWidget);
      expect(find.text('在线导入'), findsOneWidget);
      expect(find.text('洛雪导入'), findsOneWidget);

      // Choose 新建空歌单 -> create dialog -> creates and navigates to playlist.
      await tester.tap(find.text('新建空歌单'));
      await tester.pumpAndSettle();
      expect(find.byType(prism.FloatingDialog), findsOneWidget);
      await tester.enterText(find.byType(prism.TextField), '桌面新建');
      await tester.pump();
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();

      final created = container
          .read(localPlaylistsProvider)
          .firstWhere((p) => p.name == '桌面新建');
      expect(
        router.routeInformationProvider.value.uri.path,
        '/playlists/${created.id}',
      );

      // Choose 在线导入 -> navigates to /playlists/import.
      await tester.tap(createAction);
      await tester.pumpAndSettle();
      await tester.tap(find.text('在线导入'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/playlists/import',
      );

      // Choose 洛雪导入 -> imports playlist file and navigates to it.
      await tester.tap(createAction);
      await tester.pumpAndSettle();
      await tester.tap(find.text('洛雪导入'));
      await tester.pumpAndSettle();
      final importedLx = container
          .read(localPlaylistsProvider)
          .firstWhere((p) => p.name == '洛雪导入歌单');
      expect(importedLx.tracks, hasLength(1));
      expect(
        router.routeInformationProvider.value.uri.path,
        '/playlists/${importedLx.id}',
      );

      // Right-clicking a local-only playlist hides update action.
      final localItem = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-local'),
      );
      await tester.tapAt(
        tester.getCenter(localItem),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('更新歌单'), findsNothing);
      expect(find.text('更新榜单'), findsNothing);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tapAt(const Offset(1000, 500));
      await tester.pumpAndSettle();

      // Right-clicking an online playlist shows 更新歌单 and refreshes tracks.
      final onlineItem = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-online'),
      );
      await tester.tapAt(
        tester.getCenter(onlineItem),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('更新歌单'), findsOneWidget);
      expect(find.text('更新榜单'), findsNothing);
      await tester.tap(find.text('更新歌单'));
      await tester.pumpAndSettle();

      final refreshedOnline = container
          .read(localPlaylistsProvider)
          .firstWhere((p) => p.id == 'pl-online');
      expect(refreshedOnline.tracks.map((t) => t.name), ['新歌 1', '新歌 2']);
      expect(fakeApi.parsedInputs, contains('1082685104'));

      // Right-clicking a saved leaderboard shows 更新榜单 and refreshes tracks via getLeaderboard.
      final boardItem = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-board'),
      );
      await tester.tapAt(
        tester.getCenter(boardItem),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('更新榜单'), findsOneWidget);
      expect(find.text('更新歌单'), findsNothing);
      await tester.tap(find.text('更新榜单'));
      await tester.pumpAndSettle();

      final refreshedBoard = container
          .read(localPlaylistsProvider)
          .firstWhere((p) => p.id == 'pl-board');
      expect(refreshedBoard.tracks.map((t) => t.name), ['新榜歌 1', '新榜歌 2']);
      expect(fakeApi.leaderboardCalls, [(MusicSource.tx, '4')]);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop router redirects /playlists to /songs',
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
      final audioHandler = PlayerAudioHandler();
      final router = createAppRouter(initialLocation: '/playlists');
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
            builder: buildPrismTestEnvironment,
            routerConfig: router,
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(router.routeInformationProvider.value.uri.path, '/songs');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop shell defaults to minimize-on-exit, syncs tray menu/settings, and handles tray actions',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const desktopWindowChannel = MethodChannel(
        'cy_shine_music/desktop_window',
      );
      final minimizeOnExitCalls = <bool>[];
      final trayUpdates = <Map<Object?, Object?>>[];
      final invokedMethods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, (call) async {
            invokedMethods.add(call.method);
            if (call.method == 'setMinimizeOnExit') {
              minimizeOnExitCalls.add(call.arguments as bool);
            } else if (call.method == 'updateTray') {
              trayUpdates.add(Map<Object?, Object?>.from(call.arguments as Map));
            } else if (call.method == 'enableFrameless') {
              return true;
            } else if (call.method == 'isMaximized') {
              return false;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopWindowChannel, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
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

      // Default is minimize-on-exit ON (matching FlClash) and tray icon initialized.
      expect(container.read(settingsProvider).desktopMinimizeOnExit, isTrue);
      expect(minimizeOnExitCalls, [true]);
      expect(trayUpdates, isNotEmpty);
      expect(trayUpdates.last['tooltip'], 'CyShineMusic');
      final trayItems = (trayUpdates.last['items'] as List)
          .cast<Map<Object?, Object?>>();
      expect(trayItems.any((item) => item['id'] == 'show'), isTrue);
      expect(trayItems.any((item) => item['id'] == 'exit'), isTrue);

      // SettingsPage exposes the 退出时最小化 toggle and syncs updates natively.
      final minimizeRow = find.byKey(
        const ValueKey('desktop-minimize-on-exit-switch'),
      );
      expect(minimizeRow, findsOneWidget);
      expect(find.text('退出时最小化'), findsOneWidget);
      expect(find.text('关闭窗口时缩小到系统托盘'), findsOneWidget);
      await tester.ensureVisible(minimizeRow);
      await tester.tap(minimizeRow);
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).desktopMinimizeOnExit, isFalse);
      expect(prefs.getBool('desktop_minimize_on_exit'), isFalse);
      expect(minimizeOnExitCalls.last, isFalse);

      // Incoming native tray actions dispatch back to DesktopWindowService.
      Future<void> sendNativeTrayAction(String action) async {
        const codec = StandardMethodCodec();
        final data = codec.encodeMethodCall(MethodCall('trayAction', action));
        final completer = Completer<void>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(desktopWindowChannel.name, data, (_) {
              completer.complete();
            });
        await completer.future;
        await tester.pump();
      }

      await sendNativeTrayAction('show');
      expect(invokedMethods, contains('show'));
      await sendNativeTrayAction('exit');
      expect(invokedMethods, contains('exitApp'));

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop shell syncs Alt+Tab window title, taskbar progress state, and thumbnail playback controls',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        DesktopWindowService.setWindowVisibleForTesting(true);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const desktopWindowChannel = MethodChannel(
        'cy_shine_music/desktop_window',
      );
      final titles = <String>[];
      final taskbarUpdates = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopWindowChannel, (call) async {
            if (call.method == 'setWindowTitle') {
              titles.add(call.arguments as String);
            } else if (call.method == 'updateTaskbarPlayback') {
              taskbarUpdates.add(
                Map<Object?, Object?>.from(call.arguments as Map),
              );
            } else if (call.method == 'enableFrameless') {
              return true;
            } else if (call.method == 'isMaximized') {
              return false;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopWindowChannel, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      late _FakeTaskbarPlayerController fakePlayer;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith((ref) {
            fakePlayer = _FakeTaskbarPlayerController(ref);
            return fakePlayer;
          }),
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

      // Idle state uses CyShineMusic as window title and clears taskbar progress.
      expect(titles, isNotEmpty);
      expect(titles.last, 'CyShineMusic');
      expect(taskbarUpdates, isNotEmpty);
      expect(taskbarUpdates.last['hasTrack'], isFalse);
      expect(taskbarUpdates.last['playing'], isFalse);

      // Start playing a song -> window title shows song - artist and taskbar progress updates.
      const track = PlayerTrack(
        id: 'tx:1:remote',
        kind: PlayerTrackKind.remote,
        title: 'time machine (feat. aren park)',
        artist: 'mj apanay/aren park',
        album: 'time machine',
        sourceLabel: 'QQ音乐',
        qualityLabel: 'flac',
      );
      fakePlayer.setTestState(
        const PlayerState(
          track: track,
          playing: true,
          position: Duration(seconds: 30),
          duration: Duration(seconds: 200),
          canPlayPrevious: true,
          canPlayNext: true,
        ),
      );
      await tester.pump();

      expect(titles.last, 'time machine (feat. aren park) - mj apanay/aren park');
      expect(taskbarUpdates.last['hasTrack'], isTrue);
      expect(taskbarUpdates.last['playing'], isTrue);
      expect(taskbarUpdates.last['canPlayPrevious'], isTrue);
      expect(taskbarUpdates.last['canPlayNext'], isTrue);
      expect(taskbarUpdates.last['positionMs'], 30000);
      expect(taskbarUpdates.last['durationMs'], 200000);

      // Pause -> taskbar progress preserves position with playing=false (yellow paused bar).
      fakePlayer.setTestState(
        const PlayerState(
          track: track,
          playing: false,
          position: Duration(seconds: 45),
          duration: Duration(seconds: 200),
          canPlayPrevious: true,
          canPlayNext: false,
        ),
      );
      await tester.pump();

      expect(taskbarUpdates.last['playing'], isFalse);
      expect(taskbarUpdates.last['positionMs'], 45000);
      expect(taskbarUpdates.last['canPlayNext'], isFalse);

      // Minimizing pauses Flutter UI rendering (windowVisible=false), yet
      // playback toggles triggered from desktop lyrics or tray must still sync
      // the Windows taskbar progress color/state without waiting for a build.
      DesktopWindowService.setWindowVisibleForTesting(false);
      await tester.pumpAndSettle();

      fakePlayer.setTestState(
        const PlayerState(
          track: track,
          playing: true,
          position: Duration(seconds: 60),
          duration: Duration(seconds: 200),
          canPlayPrevious: true,
          canPlayNext: true,
        ),
      );
      expect(taskbarUpdates.last['playing'], isTrue);
      expect(taskbarUpdates.last['positionMs'], 60000);

      fakePlayer.setTestState(
        const PlayerState(
          track: track,
          playing: false,
          position: Duration(seconds: 75),
          duration: Duration(seconds: 200),
          canPlayPrevious: true,
          canPlayNext: true,
        ),
      );
      expect(taskbarUpdates.last['playing'], isFalse);
      expect(taskbarUpdates.last['positionMs'], 75000);

      DesktopWindowService.setWindowVisibleForTesting(true);
      await tester.pump();

      // Native taskbar thumbnail toolbar clicks dispatch to PlayerController.
      Future<void> sendNativeTaskbarAction(String action) async {
        const codec = StandardMethodCodec();
        final data = codec.encodeMethodCall(
          MethodCall('taskbarAction', action),
        );
        final completer = Completer<void>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(desktopWindowChannel.name, data, (_) {
              completer.complete();
            });
        await completer.future;
        await tester.pump();
      }

      await sendNativeTaskbarAction('previous');
      await sendNativeTaskbarAction('toggle_play');
      await sendNativeTaskbarAction('next');
      expect(fakePlayer.actions, ['previous', 'toggle', 'next']);

      // Clearing track restores CyShineMusic title and clears taskbar progress.
      fakePlayer.setTestState(const PlayerState());
      await tester.pump();
      expect(titles.last, 'CyShineMusic');
      expect(taskbarUpdates.last['hasTrack'], isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop sidebar places 新建歌单 below 设置 with dividers above and below, pins it while playlists scroll, and keeps indicator aligned',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 720);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.utc(2026, 12, 11);
      final playlists = [
        for (var i = 1; i <= 25; i++)
          LocalPlaylist(
            id: 'pl-$i',
            name: '测试歌单 $i',
            tracks: const [],
            createdAt: now,
            updatedAt: now,
          ),
      ];
      SharedPreferences.setMockInitialValues({
        localPlaylistsStorageKey: [
          for (final playlist in playlists) jsonEncode(playlist.toJson()),
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      final audioHandler = PlayerAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
        ],
      );
      final router = GoRouter(
        initialLocation: '/playlists/pl-1',
        routes: [
          ShellRoute(
            builder: (context, state, child) => DesktopAppShell(
              location: state.uri.path,
              routeLocation: state.uri.toString(),
              playerReturnLocation: '/songs',
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/songs',
                builder: (_, _) => const SizedBox(key: ValueKey('page-songs')),
              ),
              GoRoute(
                path: '/settings',
                builder: (_, _) =>
                    const SizedBox(key: ValueKey('page-settings')),
              ),
              GoRoute(
                path: '/playlists/:id',
                builder: (_, state) =>
                    Text('playlist:${state.pathParameters['id']}'),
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

      final sidebarFinder = find.byType(DesktopSidebar);
      final downloadsRect = tester.getRect(
        find.descendant(of: sidebarFinder, matching: find.text('下载管理')),
      );
      final settingsRect = tester.getRect(
        find.descendant(of: sidebarFinder, matching: find.text('设置')),
      );
      final createRect = tester.getRect(
        find.byKey(const ValueKey('desktop-sidebar-create-playlist')),
      );
      final firstPlaylistRect = tester.getRect(
        find.byKey(const ValueKey('desktop-sidebar-playlist-pl-1')),
      );

      // Order: 下载管理 < 设置 < 新建歌单 < 第一个歌单.
      expect(downloadsRect.bottom, lessThan(settingsRect.top));
      expect(settingsRect.bottom, lessThan(createRect.top));
      expect(createRect.bottom, lessThan(firstPlaylistRect.top));

      // Three dividers in the sidebar: above 设置, between 设置 and 新建歌单,
      // and between 新建歌单 and the playlist list.
      final dividerFinder = find.descendant(
        of: sidebarFinder,
        matching: find.byType(prism.Divider),
      );
      expect(dividerFinder, findsNWidgets(3));
      final dividerCenters = [
        for (var i = 0; i < 3; i++) tester.getCenter(dividerFinder.at(i)).dy,
      ]..sort();
      expect(dividerCenters[0], greaterThan(downloadsRect.bottom));
      expect(dividerCenters[0], lessThan(settingsRect.top));
      expect(dividerCenters[1], greaterThan(settingsRect.bottom));
      expect(dividerCenters[1], lessThan(createRect.top));
      expect(dividerCenters[2], greaterThan(createRect.bottom));
      expect(dividerCenters[2], lessThan(firstPlaylistRect.top));

      // Scroll the playlist section via mouse wheel; 设置 and 新建歌单 stay pinned.
      final sidebarScrollable = find.descendant(
        of: sidebarFinder,
        matching: find.byType(Scrollable),
      );
      expect(sidebarScrollable, findsOneWidget);
      final scrollableState = tester.state<ScrollableState>(sidebarScrollable);
      scrollableState.position.jumpTo(440);
      await tester.pumpAndSettle();

      expect(
        tester
            .getRect(
              find.byKey(const ValueKey('desktop-sidebar-create-playlist')),
            )
            .top,
        closeTo(createRect.top, 0.01),
      );
      expect(
        tester
            .getRect(
              find.descendant(of: sidebarFinder, matching: find.text('设置')),
            )
            .top,
        closeTo(settingsRect.top, 0.01),
      );

      // Playlist 12 scrolled into view; tapping it aligns the indicator to it.
      final pl12Finder = find.byKey(
        const ValueKey('desktop-sidebar-playlist-pl-12'),
      );
      expect(pl12Finder, findsOneWidget);
      await tester.tap(pl12Finder);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/playlists/pl-12');

      final prismScheme = prism.Theme.of(
        tester.element(sidebarFinder),
      ).colorScheme;
      final indicatorFinder = find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is ShapeDecoration &&
            (w.decoration as ShapeDecoration).color == prismScheme.primary,
      );
      expect(indicatorFinder, findsOneWidget);
      expect(
        tester.getCenter(indicatorFinder).dy,
        closeTo(tester.getCenter(pl12Finder).dy, 0.5),
      );

      // Switching from a scrolled playlist back to pinned 设置 aligns indicator
      // cleanly with 设置 (unaffected by playlist scroll offset).
      final settingsItem = find.descendant(
        of: sidebarFinder,
        matching: find.text('设置'),
      );
      await tester.tap(settingsItem);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/settings');
      expect(
        tester.getCenter(indicatorFinder).dy,
        closeTo(tester.getCenter(settingsItem).dy, 0.5),
      );

      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeTaskbarPlayerController extends PlayerController {
  _FakeTaskbarPlayerController(super.ref);

  final List<String> actions = <String>[];

  void setTestState(PlayerState next) {
    state = next;
  }

  @override
  Future<void> toggle() async {
    actions.add('toggle');
  }

  @override
  Future<void> playPrevious() async {
    actions.add('previous');
  }

  @override
  Future<void> playNext() async {
    actions.add('next');
  }
}

MusicInfo _testMusic(String id, String name, MusicSource source) {
  return MusicInfo.fromJson({
    'id': id,
    'name': name,
    'singer': '歌手',
    'source': source.code,
    'interval': '03:00',
    'meta': {
      'songId': id,
      'albumName': '专辑',
      'qualitys': [
        {'type': Quality.k320.code, 'size': '4M'},
      ],
    },
  });
}

class _FakeDesktopPlaylistApi extends MusicApi {
  final List<String> parsedInputs = <String>[];
  final List<(MusicSource, String)> leaderboardCalls = <(MusicSource, String)>[];

  @override
  Future<PlaylistInfo> parsePlaylist({
    required String input,
    MusicSource source = MusicSource.all,
    int? maxTracks,
  }) async {
    if (input.startsWith('leaderboard:')) {
      return super.parsePlaylist(
        input: input,
        source: source,
        maxTracks: maxTracks,
      );
    }
    parsedInputs.add(input);
    return PlaylistInfo(
      id: input,
      name: '更新后的歌单',
      source: source,
      tracks: [
        _testMusic('new-1', '新歌 1', source),
        _testMusic('new-2', '新歌 2', source),
      ],
    );
  }

  @override
  Future<PlaylistInfo> getLeaderboard({
    required MusicSource source,
    required String boardId,
    int? maxTracks,
  }) async {
    leaderboardCalls.add((source, boardId));
    return PlaylistInfo(
      id: boardId,
      name: '流行指数榜',
      source: source,
      tracks: [
        _testMusic('b-new-1', '新榜歌 1', source),
        _testMusic('b-new-2', '新榜歌 2', source),
      ],
    );
  }
}
