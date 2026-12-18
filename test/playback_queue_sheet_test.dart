import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/player_audio_handler.dart';
import 'package:cy_shine_music/features/player/player_controller.dart';
import 'package:cy_shine_music/features/player/widgets/playback_queue_sheet.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<({SharedPreferences prefs, PlayerAudioHandler audioHandler})>
  createDeps() async {
    final prefs = await SharedPreferences.getInstance();
    final audioHandler = PlayerAudioHandler();
    addTearDown(() => unawaited(audioHandler.disposeHandler()));
    return (prefs: prefs, audioHandler: audioHandler);
  }

  Future<void> pumpSheet(
    WidgetTester tester, {
    required SharedPreferences prefs,
    required PlayerAudioHandler audioHandler,
    required PlayerState initialState,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          playerAudioHandlerProvider.overrideWithValue(audioHandler),
          playerControllerProvider.overrideWith(
            (ref) => _SeededPlayerController(ref, initialState),
          ),
        ],
        child: MaterialApp(
          builder: buildPrismTestEnvironment,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showPlaybackQueueSheet(context),
                  child: const Text('打开播放列表'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开播放列表'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets(
    'multi-song queue renders borderless rows with aligned indented dividers',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final deps = await createDeps();
      final queue = [
        _entry(
          id: 'q1',
          name: '夜曲',
          singer: '周杰伦',
          albumName: '十一月的萧邦',
          qualityCode: 'flac',
        ),
        _entry(
          id: 'q2',
          name: 'Numb',
          singer: 'Linkin Park',
          albumName: 'Meteora',
          qualityCode: 'mp3',
        ),
        _entry(
          id: 'q3',
          name: 'time machine',
          singer: 'mj apanay',
          albumName: 'seen 11:23pm',
          qualityCode: 'atmos_plus',
        ),
      ];

      await pumpSheet(
        tester,
        prefs: deps.prefs,
        audioHandler: deps.audioHandler,
        initialState: PlayerState(
          track: _trackFrom(queue[0]),
          playing: false,
          duration: const Duration(minutes: 3),
          queue: queue,
          queueIndex: 0,
        ),
      );

      final listFinder = find.byKey(const ValueKey('playback-queue-list'));
      expect(listFinder, findsOneWidget);
      expect(
        find.descendant(of: listFinder, matching: find.byType(prism.Card)),
        findsNothing,
      );

      final dividers = tester
          .widgetList<Divider>(
            find.descendant(of: listFinder, matching: find.byType(Divider)),
          )
          .toList();
      expect(dividers, hasLength(queue.length - 1));

      final firstTitleRect = tester.getRect(find.text('夜曲'));
      for (final divider in dividers) {
        expect(divider.indent, 76.0);
        expect(divider.endIndent, 16.0);
        expect(divider.indent, closeTo(firstTitleRect.left, 0.5));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'queue rows vertically center mixed CJK and Latin text against cover artwork',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final deps = await createDeps();
      final queue = [
        _entry(
          id: 'q1',
          name: '夜曲',
          singer: '周杰伦',
          albumName: '十一月的萧邦',
          qualityCode: 'flac',
        ),
        _entry(
          id: 'q2',
          name: 'Something to Hope For',
          singer: 'Phoebe Ryan',
          albumName: 'Explicit',
          qualityCode: 'hires',
        ),
        _entry(
          id: 'q3',
          name: '关键词',
          singer: '林俊杰',
          albumName: '和自己对话',
          qualityCode: 'alac',
        ),
      ];

      await pumpSheet(
        tester,
        prefs: deps.prefs,
        audioHandler: deps.audioHandler,
        initialState: PlayerState(
          track: _trackFrom(queue[1]),
          playing: false,
          duration: const Duration(minutes: 3),
          queue: queue,
          queueIndex: 1,
        ),
      );

      for (var i = 0; i < queue.length; i++) {
        final item = queue[i];
        final rowFinder = find.byKey(ValueKey('playback-queue-entry-$i'));
        expect(rowFinder, findsOneWidget);

        final artworkRect = tester.getRect(
          find.descendant(
            of: rowFinder,
            matching: find.byKey(const ValueKey('queue-artwork-placeholder')),
          ),
        );
        final titleRect = tester.getRect(
          find.descendant(of: rowFinder, matching: find.text(item.name)),
        );
        final subtitleRect = tester.getRect(
          find.descendant(
            of: rowFinder,
            matching: find.text('${item.singer} · ${item.albumName}'),
          ),
        );

        expect(subtitleRect.top, greaterThan(titleRect.bottom));
        final textBlockCenterY = (titleRect.top + subtitleRect.bottom) / 2;
        expect((textBlockCenterY - artworkRect.center.dy).abs(), lessThan(1.5));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'active row highlights title in primary color with tinted container while inactive rows stay transparent',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final deps = await createDeps();
      final queue = [
        _entry(
          id: 'q1',
          name: '第一首',
          singer: '歌手甲',
          albumName: '专辑甲',
          qualityCode: 'flac',
        ),
        _entry(
          id: 'q2',
          name: '第二首',
          singer: '歌手乙',
          albumName: '专辑乙',
          qualityCode: 'mp3',
        ),
      ];

      await pumpSheet(
        tester,
        prefs: deps.prefs,
        audioHandler: deps.audioHandler,
        initialState: PlayerState(
          track: _trackFrom(queue[0]),
          playing: false,
          duration: const Duration(minutes: 3),
          queue: queue,
          queueIndex: 0,
        ),
      );

      final activeRow = find.byKey(const ValueKey('playback-queue-entry-0'));
      final inactiveRow = find.byKey(const ValueKey('playback-queue-entry-1'));
      final context = tester.element(activeRow);
      final scheme = prism.Theme.of(context).colorScheme;

      final activeContainer = tester.widget<AnimatedContainer>(
        find.descendant(
          of: activeRow,
          matching: find.byType(AnimatedContainer),
        ),
      );
      final inactiveContainer = tester.widget<AnimatedContainer>(
        find.descendant(
          of: inactiveRow,
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect(
        (activeContainer.decoration as BoxDecoration?)?.color,
        scheme.primaryContainer.withValues(alpha: 0.22),
      );
      expect(
        (inactiveContainer.decoration as BoxDecoration?)?.color,
        Colors.transparent,
      );

      final activeTitle = tester.widget<Text>(find.text('第一首'));
      final inactiveTitle = tester.widget<Text>(find.text('第二首'));
      expect(activeTitle.style?.color, scheme.primary);
      expect(inactiveTitle.style?.color, scheme.onSurface);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'standalone single-track view renders borderless and centers text against cover',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final deps = await createDeps();
      const track = PlayerTrack(
        id: 'solo-1',
        kind: PlayerTrackKind.localFile,
        title: '单曲测试',
        artist: '独立歌手',
        album: '独立专辑',
        sourceLabel: '本地',
        qualityLabel: 'FLAC',
      );

      await pumpSheet(
        tester,
        prefs: deps.prefs,
        audioHandler: deps.audioHandler,
        initialState: const PlayerState(
          track: track,
          playing: false,
          duration: Duration(minutes: 3),
        ),
      );

      expect(find.byType(prism.Card), findsNothing);
      final artworkRect = tester.getRect(
        find.byKey(const ValueKey('queue-artwork-placeholder')),
      );
      final titleRect = tester.getRect(find.text('单曲测试'));
      final subtitleRect = tester.getRect(find.text('独立歌手 · 独立专辑'));

      expect(subtitleRect.top, greaterThan(titleRect.bottom));
      final textBlockCenterY = (titleRect.top + subtitleRect.bottom) / 2;
      expect((textBlockCenterY - artworkRect.center.dy).abs(), lessThan(1.5));
      expect(tester.takeException(), isNull);
    },
  );
}

class _SeededPlayerController extends PlayerController {
  _SeededPlayerController(super.ref, PlayerState initialState) {
    state = initialState;
  }
}

DownloadHistoryEntry _entry({
  required String id,
  required String name,
  required String singer,
  required String albumName,
  required String qualityCode,
}) {
  return DownloadHistoryEntry(
    id: id,
    musicId: id,
    name: name,
    singer: singer,
    albumName: albumName,
    sourceCode: MusicSource.wy.code,
    qualityCode: qualityCode,
    status: DownloadHistoryStatus.completed,
    createdAt: DateTime.utc(2026, 12, 18),
  );
}

PlayerTrack _trackFrom(DownloadHistoryEntry entry) => PlayerTrack(
  id: entry.id,
  kind: PlayerTrackKind.remote,
  title: entry.name,
  artist: entry.singer,
  album: entry.albumName,
  sourceLabel: '网易云音乐',
  qualityLabel: entry.qualityCode.toUpperCase(),
);
