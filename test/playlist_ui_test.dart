import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/api/music_api.dart';
import 'package:cy_shine_music/core/models/download_capabilities.dart';
import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/models/playlist_info.dart';
import 'package:cy_shine_music/core/music_sources/music_source_controller.dart';
import 'package:cy_shine_music/core/services/download_service.dart';
import 'package:cy_shine_music/core/services/batch_download_controller.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/downloads/download_history_store.dart';
import 'package:cy_shine_music/features/playlists/online_playlist_import_page.dart';
import 'package:cy_shine_music/features/playlists/lx_playlist_import.dart';
import 'package:cy_shine_music/features/playlists/playlist_browser_sheet.dart';
import 'package:cy_shine_music/features/playlists/playlist_detail_page.dart';
import 'package:cy_shine_music/features/playlists/playlist_detail_toolbar_state.dart';
import 'package:cy_shine_music/features/playlists/playlist_management_page.dart';
import 'package:cy_shine_music/features/playlists/playlist_models.dart';
import 'package:cy_shine_music/features/playlists/playlist_store.dart';
import 'package:cy_shine_music/features/playlists/widgets/playlist_management_menu.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('playlist browser keeps management first and lists playlists', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final playlists = [
      _playlist(id: 'commute', name: '通勤'),
      for (var index = 1; index < 24; index++)
        _playlist(id: 'list-$index', name: '歌单 $index'),
    ];
    final prefs = await _prefsWith(playlists);

    await tester.pumpWidget(
      _testApp(
        prefs,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showPlaylistBrowserSheet(context),
                child: const Text('打开歌单'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开歌单'));
    await tester.pumpAndSettle();

    expect(find.text('歌单管理'), findsOneWidget);
    expect(find.text('通勤'), findsOneWidget);
    expect(find.text('0 首歌曲'), findsWidgets);
    await tester.drag(
      find.byType(prism.PrismListView).last,
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();
    expect(find.text('歌单管理'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('add songs picker hides management and uses an action title', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith([_playlist(id: 'commute', name: '通勤')]);
    String? selected;

    await tester.pumpWidget(
      _testApp(
        prefs,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  selected = await showPlaylistBrowserSheet(
                    context,
                    mode: PlaylistBrowserMode.addSongs,
                  );
                },
                child: const Text('添加歌曲'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('添加歌曲'));
    await tester.pumpAndSettle();

    expect(find.text('添加歌曲到'), findsOneWidget);
    expect(find.text('我的歌单'), findsNothing);
    expect(find.text('歌单管理'), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsOneWidget);

    await tester.tap(find.text('通勤'));
    await tester.pumpAndSettle();
    expect(selected, '/playlists/commute');
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist browser keeps enough chrome height on a short screen', (
    tester,
  ) async {
    await _useCompactViewport(tester, size: const Size(640, 320));
    final prefs = await _prefsWith(const []);

    await tester.pumpWidget(
      _testApp(
        prefs,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showPlaylistBrowserSheet(context),
                child: const Text('打开歌单'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开歌单'));
    await tester.pumpAndSettle();

    expect(find.text('我的歌单').hitTestable(), findsOneWidget);
    expect(find.byTooltip('关闭').hitTestable(), findsOneWidget);
    final headerRect = tester.getRect(find.text('我的歌单'));
    expect(headerRect.top, greaterThanOrEqualTo(0));
    expect(headerRect.bottom, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('clearing an imported result also clears its saved draft', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith(const []);
    final parsed = PlaylistInfo(
      id: 'online-1',
      name: '已解析歌单',
      source: MusicSource.wy,
      tracks: const [],
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicApiProvider.overrideWithValue(_FakeMusicApi(parsed)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testAppWithContainer(container, const OnlinePlaylistImportPage()),
    );
    await tester.enterText(
      find.byType(prism.TextField),
      'https://music.163.com/playlist?id=1',
    );
    await tester.tap(find.text('解析歌单'));
    await tester.pumpAndSettle();
    expect(find.text('已解析歌单'), findsOneWidget);
    expect(find.text('保存到本地歌单'), findsOneWidget);

    await tester.enterText(
      find.byType(prism.TextField),
      'https://music.163.com/playlist?id=2',
    );
    await tester.pump();
    expect(find.text('已解析歌单'), findsNothing);

    await tester.tap(find.text('解析歌单'));
    await tester.pumpAndSettle();
    expect(find.text('已解析歌单'), findsOneWidget);

    await tester.tap(find.byTooltip('清空'));
    await tester.pump();
    expect(find.text('已解析歌单'), findsNothing);

    await tester.pumpWidget(_testAppWithContainer(container, const SizedBox()));
    await tester.pump();
    await tester.pumpWidget(
      _testAppWithContainer(container, const OnlinePlaylistImportPage()),
    );
    await tester.pump();

    final input = tester.widget<prism.TextField>(find.byType(prism.TextField));
    expect(input.controller?.text, isEmpty);
    expect(find.text('已解析歌单'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('import actions stack below the field for large text', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith(const []);

    await tester.pumpWidget(
      _testApp(
        prefs,
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: OnlinePlaylistImportPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final source = tester.getRect(
      find.widgetWithText(prism.TextButton, '自动识别'),
    );
    final parse = tester.getRect(
      find.widgetWithText(prism.FilledButton, '解析歌单'),
    );
    expect(
      source.top,
      greaterThan(tester.getBottomLeft(find.byType(prism.TextField)).dy),
    );
    expect(parse.top, greaterThan(source.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('import controls share a row when the field has room', (
    tester,
  ) async {
    await _useCompactViewport(tester, size: const Size(393, 852));
    final prefs = await _prefsWith(const []);

    await tester.pumpWidget(_testApp(prefs, const OnlinePlaylistImportPage()));
    await tester.pumpAndSettle();

    final source = find.widgetWithText(prism.TextButton, '自动识别');
    final parse = find.widgetWithText(prism.FilledButton, '解析歌单');
    final input = find.byType(prism.TextField);
    expect(tester.getCenter(source).dy, tester.getCenter(parse).dy);
    expect(
      tester.getBottomLeft(input).dy,
      lessThan(tester.getTopLeft(source).dy),
    );

    tester.view.physicalSize = const Size(920, 720);
    await tester.pumpAndSettle();
    expect(tester.getCenter(source).dy, tester.getCenter(input).dy);
    expect(tester.getCenter(parse).dy, tester.getCenter(input).dy);
    expect(
      tester.getTopRight(source).dx,
      lessThan(tester.getTopLeft(input).dx),
    );
    expect(tester.getTopRight(input).dx, lessThan(tester.getTopLeft(parse).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('management and import pages fit a compact viewport', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith([_playlist(id: 'night', name: '夜晚循环')]);

    await tester.pumpWidget(_testApp(prefs, _managementPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('歌单管理操作'));
    await tester.pumpAndSettle();
    expect(find.text('新建歌单'), findsOneWidget);
    expect(find.text('在线导入'), findsOneWidget);
    expect(find.text('洛雪导入'), findsOneWidget);
    expect(find.text('夜晚循环'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_testApp(prefs, const OnlinePlaylistImportPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(prism.TextButton, '自动识别'));
    await tester.pumpAndSettle();
    expect(find.byType(prism.PopupMenu), findsOneWidget);
    for (final label in ['酷我音乐', '酷狗音乐', 'QQ音乐', '网易云音乐', '咪咕音乐', '汽水音乐']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('网易云音乐'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(prism.TextButton, '网易云'), findsOneWidget);
    expect(find.text('解析歌单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('management imports a selected LX playlist file', (tester) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith(const []);
    final api = _BlockingCoverMusicApi();
    final payload = {
      'type': 'playListPart_v2',
      'data': {
        'id': 'love',
        'name': 'list__name_love',
        'list': [
          {
            'id': 'kg_1',
            'name': '导入歌曲',
            'singer': '歌手',
            'source': 'kg',
            'interval': '03:00',
            'meta': {
              'songId': '1',
              'albumName': '专辑',
              'qualitys': [
                {'type': '320k', 'size': '2048'},
              ],
            },
          },
        ],
      },
    };
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicApiProvider.overrideWithValue(api),
        lxPlaylistFilePickerProvider.overrideWithValue(
          () async => LxPlaylistPickedFile(
            name: 'love.json',
            bytes: utf8.encode(jsonEncode(payload)),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testAppWithContainer(container, _managementPage()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('歌单管理操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('洛雪导入'));
    await tester.pump();
    await tester.pump();

    expect(api.coverRequests, 1);
    expect(
      container.read(playlistManagementMenuProvider).importLabel,
      '封面 0/1',
    );
    expect(container.read(localPlaylistsProvider), isEmpty);

    api.complete('https://img.test/imported-cover.jpg');
    await tester.pump(const Duration(milliseconds: 300));

    final playlists = container.read(localPlaylistsProvider);
    expect(playlists, hasLength(1));
    expect(playlists.single.name, '我的收藏');
    expect(playlists.single.tracks.single.name, '导入歌曲');
    expect(
      playlists.single.tracks.single.picUrl,
      'https://img.test/imported-cover.jpg',
    );
    expect(
      playlists.single.tracks.single.musicInfo?.meta.picUrl,
      'https://img.test/imported-cover.jpg',
    );
    expect(find.text('我的收藏'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('empty playlist detail renders without overflow', (tester) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith([_playlist(id: 'empty', name: '空歌单')]);

    await tester.pumpWidget(
      _testApp(prefs, const PlaylistDetailPage(playlistId: 'empty')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('immersive-playlist-header')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('playlist-detail-info')), findsOneWidget);
    expect(find.byType(BackdropFilter), findsWidgets);
    expect(find.byTooltip('搜索歌单歌曲'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_drop_down_rounded), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('playlist-detail-title')))
          .data,
      '空歌单',
    );
    expect(find.text('歌单还是空的'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('visible missing playlist cover is resolved and persisted', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final track = PlaylistTrack.fromMusicInfo(
      _playlistMusic('missing-cover', '缺少封面的歌曲'),
    );
    final prefs = await _prefsWith([
      _playlist(id: 'cover-repair', name: '自动补图', tracks: [track]),
    ]);
    final api = _CoverResolvingMusicApi();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicApiProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testAppWithContainer(
        container,
        const PlaylistDetailPage(playlistId: 'cover-repair'),
      ),
    );
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 20));
      final repaired = container
          .read(localPlaylistsProvider)
          .single
          .tracks
          .single
          .picUrl;
      if (repaired != null) break;
    }

    final repaired = container
        .read(localPlaylistsProvider)
        .single
        .tracks
        .single;
    expect(api.coverRequests, 1);
    expect(api.lastPreferCached, isFalse);
    expect(repaired.picUrl, 'https://img.test/missing-cover.jpg');
    expect(
      repaired.musicInfo?.meta.picUrl,
      'https://img.test/missing-cover.jpg',
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('playlist rename dialog closes safely on cancel and save', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final prefs = await _prefsWith([_playlist(id: 'rename', name: '原歌单名')]);

    await tester.pumpWidget(_testApp(prefs, _managementPage()));
    await tester.pumpAndSettle();

    Future<void> openRenameDialog() async {
      await tester.tap(find.byTooltip('歌单选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(find.text('重命名歌单'), findsOneWidget);
    }

    await openRenameDialog();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('原歌单名'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await openRenameDialog();
    await tester.enterText(find.byType(prism.TextField), '新的歌单名');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('新的歌单名'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('management only offers update for online playlists', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final online = _playlist(
      id: 'online',
      name: '收藏的榜单',
      tracks: [PlaylistTrack.fromMusicInfo(_playlistMusic('old', '旧歌曲'))],
      originPlaylistId: '3778678',
      originSourceCode: MusicSource.wy.code,
    );
    final local = _playlist(id: 'local', name: '本地新建');
    final prefs = await _prefsWith([online, local]);
    final api = _FakeMusicApi(
      PlaylistInfo(
        id: '3778678',
        name: '线上榜单',
        source: MusicSource.wy,
        tracks: [_playlistMusic('old', '新歌名'), _playlistMusic('new', '新歌曲')],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        musicApiProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testAppWithContainer(container, _managementPage()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('歌单选项').first);
    await tester.pumpAndSettle();
    expect(find.text('更新歌单'), findsOneWidget);
    await tester.tap(find.text('更新歌单'));
    await tester.pumpAndSettle();

    final refreshed = container
        .read(localPlaylistsProvider)
        .firstWhere((playlist) => playlist.id == online.id);
    expect(refreshed.tracks, hasLength(2));
    expect(refreshed.tracks.first.name, '新歌名');

    await tester.tap(find.byTooltip('歌单选项').last);
    await tester.pumpAndSettle();
    expect(find.text('更新歌单'), findsNothing);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist batch download exits selection immediately', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final tracks = [
      PlaylistTrack.fromMusicInfo(_playlistMusic('track-1', '第一首')),
      PlaylistTrack.fromMusicInfo(_playlistMusic('track-2', '第二首')),
    ];
    final prefs = await _prefsWith([
      _playlist(id: 'batch', name: '批量歌单', tracks: tracks),
    ]);
    late _BlockingBatchDownloadService service;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        downloadServiceProvider.overrideWith(
          (ref) => service = _BlockingBatchDownloadService(ref),
        ),
        downloadCapabilitiesProvider.overrideWithValue(
          const AsyncData(
            DownloadCapabilities(
              sources: {
                MusicSource.wy: [Quality.k320],
              },
              availableSources: [MusicSource.wy],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _testAppWithContainer(
        container,
        const PlaylistDetailPage(playlistId: 'batch'),
      ),
    );
    await tester.pumpAndSettle();

    final toolbar = container.read(playlistDetailToolbarStateProvider);
    expect(toolbar.attached, isTrue);
    expect(toolbar.hasDownloadable, isTrue);
    toolbar.onToggleBatch!();
    await tester.pumpAndSettle();
    expect(find.byType(prism.Checkbox), findsNWidgets(2));

    container.read(playlistDetailToolbarStateProvider).onToggleSelectAll!();
    await tester.pump();
    expect(find.text('下载 2 首'), findsOneWidget);

    await tester.tap(find.text('下载 2 首'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(service.calls, 2);
    expect(service.musics.map((music) => music.id), ['track-1', 'track-2']);
    expect(
      container.read(playlistDetailToolbarStateProvider).batchMode,
      isFalse,
    );
    expect(find.byType(prism.Checkbox), findsNothing);
    expect(find.text('下载 2 首'), findsNothing);
    expect(service.calls, 2);

    service.completeSuccessfully();
    await tester.pumpAndSettle();
    expect(
      container.read(playlistDetailToolbarStateProvider).batchMode,
      isFalse,
    );
    expect(find.text('下载 2 首'), findsNothing);
    expect(service.calls, 2);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('playlist batch download lets local tracks stay selectable', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final tempDir = Directory.systemTemp.createTempSync(
      'playlist-local-select-',
    );
    addTearDown(() => tempDir.deleteSync(recursive: true));
    final localFile = File('${tempDir.path}${Platform.pathSeparator}local.mp3')
      ..writeAsStringSync('local');
    final localMusic = _playlistMusic('local-track', '本地歌');
    final localTrack = PlaylistTrack.fromMusicInfo(localMusic);
    final onlineTrack = PlaylistTrack.fromMusicInfo(
      _playlistMusic('online-track', '在线歌'),
    );
    final prefs = await _prefsWith([
      _playlist(id: 'mixed', name: '混合歌单', tracks: [localTrack, onlineTrack]),
    ]);
    late _BlockingBatchDownloadService service;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        downloadServiceProvider.overrideWith(
          (ref) => service = _BlockingBatchDownloadService(ref),
        ),
        downloadCapabilitiesProvider.overrideWithValue(
          const AsyncData(
            DownloadCapabilities(
              sources: {
                MusicSource.wy: [Quality.k320],
              },
              availableSources: [MusicSource.wy],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(downloadHistoryProvider.notifier)
        .addCompleted(
          music: localMusic,
          quality: Quality.k320,
          savedPath: localFile.path,
        );
    await container
        .read(settingsProvider.notifier)
        .setBatchDownloadQuality(OnlinePlaybackQuality.high);

    await tester.pumpWidget(
      _testAppWithContainer(
        container,
        const PlaylistDetailPage(playlistId: 'mixed'),
      ),
    );
    await tester.pumpAndSettle();

    container.read(playlistDetailToolbarStateProvider).onToggleBatch!();
    await tester.pumpAndSettle();
    container.read(playlistDetailToolbarStateProvider).onToggleSelectAll!();
    await tester.pump();
    expect(find.text('移出 2 首'), findsOneWidget);
    expect(find.text('播放 2 首'), findsOneWidget);
    expect(find.text('下载 1 首'), findsOneWidget);

    await tester.tap(find.text('下载 1 首'));
    await tester.pump();
    await tester.pump();
    expect(service.calls, 1);
    expect(service.musics.map((music) => music.id), ['online-track']);
    expect(
      container.read(batchDownloadProvider).single.quality,
      OnlinePlaybackQuality.high,
    );
    expect(
      container.read(playlistDetailToolbarStateProvider).batchMode,
      isFalse,
    );

    service.completeSuccessfully();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('menu removes a playlist track without confirmation', (
    tester,
  ) async {
    await _useCompactViewport(tester);
    final tracks = [
      PlaylistTrack.fromMusicInfo(_playlistMusic('track-1', '第一首')),
    ];
    final prefs = await _prefsWith([
      _playlist(id: 'swipe', name: '左滑歌单', tracks: tracks),
    ]);

    await tester.pumpWidget(
      _testApp(prefs, const PlaylistDetailPage(playlistId: 'swipe')),
    );
    await tester.pumpAndSettle();
    expect(find.text('第一首'), findsOneWidget);

    await tester.tap(find.byTooltip('歌曲操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移出歌单'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('从歌单中移除？'), findsNothing);
    expect(find.text('第一首'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
  });
}

Widget _managementPage() => Scaffold(
  appBar: AppBar(actions: const [PlaylistManagementMenu()]),
  body: const PlaylistManagementPage(),
);

Future<void> _useCompactViewport(
  WidgetTester tester, {
  Size size = const Size(320, 720),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });
}

Future<SharedPreferences> _prefsWith(List<LocalPlaylist> playlists) async {
  SharedPreferences.setMockInitialValues({
    localPlaylistsStorageKey: [
      for (final playlist in playlists) jsonEncode(playlist.toJson()),
    ],
  });
  return SharedPreferences.getInstance();
}

Widget _testApp(SharedPreferences prefs, Widget home) {
  return ProviderScope(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    child: MaterialApp(
      builder: buildPrismTestEnvironment,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: home,
    ),
  );
}

Widget _testAppWithContainer(ProviderContainer container, Widget home) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      builder: buildPrismTestEnvironment,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: home,
    ),
  );
}

class _BlockingBatchDownloadService extends DownloadService {
  _BlockingBatchDownloadService(super.ref);

  final Completer<void> _completer = Completer();
  List<MusicInfo> musics = const [];
  int calls = 0;

  @override
  Future<DownloadResult> downloadOne({
    required MusicInfo music,
    Quality? quality,
    required EmbedRequest embed,
    CancelToken? cancelToken,
    String? batchTaskId,
  }) async {
    calls += 1;
    musics = [...musics, music];
    await _completer.future;
    return DownloadResult(path: 'D:/Music/${music.id}.mp3');
  }

  void completeSuccessfully() {
    _completer.complete();
  }
}

class _FakeMusicApi extends MusicApi {
  _FakeMusicApi(this.playlist);

  final PlaylistInfo playlist;

  @override
  Future<PlaylistInfo> parsePlaylist({
    required String input,
    MusicSource source = MusicSource.all,
    int? maxTracks,
  }) async {
    return playlist;
  }
}

class _CoverResolvingMusicApi extends MusicApi {
  int coverRequests = 0;
  bool? lastPreferCached;

  @override
  Future<String?> getPicUrl({
    required MusicInfo musicInfo,
    bool preferCached = true,
  }) async {
    coverRequests++;
    lastPreferCached = preferCached;
    return 'https://img.test/${musicInfo.id}.jpg';
  }
}

class _BlockingCoverMusicApi extends MusicApi {
  final Completer<String?> _completer = Completer<String?>();
  int coverRequests = 0;

  @override
  Future<String?> getPicUrl({
    required MusicInfo musicInfo,
    bool preferCached = true,
  }) {
    coverRequests++;
    return _completer.future;
  }

  void complete(String? url) => _completer.complete(url);
}

LocalPlaylist _playlist({
  required String id,
  required String name,
  List<PlaylistTrack> tracks = const [],
  String? originPlaylistId,
  String? originSourceCode,
}) {
  final now = DateTime.utc(2026, 7, 20);
  return LocalPlaylist(
    id: id,
    name: name,
    tracks: tracks,
    createdAt: now,
    updatedAt: now,
    originPlaylistId: originPlaylistId,
    originSourceCode: originSourceCode,
  );
}

MusicInfo _playlistMusic(String id, String name) {
  return MusicInfo.fromJson({
    'id': id,
    'name': name,
    'singer': '在线歌手',
    'source': MusicSource.wy.code,
    'interval': '03:30',
    'meta': {
      'songId': id,
      'albumName': '在线专辑',
      'qualitys': [
        {'type': Quality.k320.code, 'size': '1024'},
      ],
    },
  });
}
