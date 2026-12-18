import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/player/player_models.dart';
import 'package:cy_shine_music/features/player/widgets/desktop_player_controls.dart';
import 'package:cy_shine_music/features/search/widgets/desktop_search_shared.dart';
import 'package:cy_shine_music/features/songs/widgets/song_row.dart';

import 'helpers/prism_test_environment.dart';

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue)),
    builder: buildPrismTestEnvironment,
    home: Scaffold(body: child),
  ),
);

DownloadHistoryEntry _entryWithQuality(String qualityCode) => DownloadHistoryEntry(
  id: 'song-$qualityCode',
  musicId: 'm-$qualityCode',
  name: '测试歌曲',
  singer: '测试歌手',
  albumName: '测试专辑',
  sourceCode: MusicSource.wy.code,
  qualityCode: qualityCode,
  status: DownloadHistoryStatus.completed,
  createdAt: DateTime.utc(2026, 12, 17),
);

Container _findQualityBadgeContainer(WidgetTester tester) {
  return tester.widget<Container>(find.byKey(const ValueKey('song-quality-badge')));
}

void main() {
  testWidgets(
    'SongRow quality badge uses crisp 2dp radius on Windows and 6dp on Android',
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          SongRow(
            entry: _entryWithQuality('flac'),
            artworkVersion: null,
            playing: false,
            batchMode: false,
            selected: false,
            onToggleSelected: () {},
            onAddNext: () {},
            onAddToPlaylist: () {},
            onPlay: () {},
            onDelete: () {},
          ),
        ),
      );

      final container = _findQualityBadgeContainer(tester);
      final decoration = container.decoration! as BoxDecoration;
      final expectedRadius =
          Theme.of(tester.element(find.byType(SongRow))).platform ==
              TargetPlatform.windows
          ? 2.0
          : 6.0;
      expect(decoration.borderRadius, BorderRadius.circular(expectedRadius));
    },
  );

  testWidgets(
    'SongRow quality badges assign Atmos/Atmos+ primary colors and ALAC/AAC tiers',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      late ColorScheme scheme;
      Widget buildBadgeRow(String code) => _wrap(
        Builder(
          builder: (context) {
            scheme = Theme.of(context).colorScheme;
            return SongRow(
              entry: _entryWithQuality(code),
              artworkVersion: null,
              playing: false,
              batchMode: false,
              selected: false,
              onToggleSelected: () {},
              onAddNext: () {},
              onAddToPlaylist: () {},
              onPlay: () {},
              onDelete: () {},
            );
          },
        ),
      );

      await tester.pumpWidget(buildBadgeRow('atmos_plus'));
      expect(find.text('Atmos+'), findsOneWidget);
      var bg =
          (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
              .color;
      expect(bg, scheme.primaryContainer);
      expect(bg, isNot(scheme.surfaceContainerHighest));

      await tester.pumpWidget(buildBadgeRow('atmos'));
      expect(find.text('Atmos'), findsOneWidget);
      bg = (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
          .color;
      expect(bg, scheme.primaryContainer);

      await tester.pumpWidget(buildBadgeRow('alac'));
      expect(find.text('ALAC'), findsOneWidget);
      bg = (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
          .color;
      expect(bg, scheme.secondaryContainer);

      await tester.pumpWidget(buildBadgeRow('flac'));
      expect(find.text('无损'), findsOneWidget);
      final losslessBg =
          (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
              .color;
      expect(bg, losslessBg);

      await tester.pumpWidget(buildBadgeRow('aac'));
      expect(find.text('AAC'), findsOneWidget);
      bg = (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
          .color;
      expect(bg, scheme.surfaceContainerHighest);

      await tester.pumpWidget(buildBadgeRow('mp3'));
      expect(find.text('MP3'), findsOneWidget);
      final mp3Bg =
          (_findQualityBadgeContainer(tester).decoration! as BoxDecoration)
              .color;
      expect(bg, mp3Bg);
    },
  );

  testWidgets(
    'DesktopQualityChip uses 3dp shape, colored Atmos/Atmos+, and Apple Music ALAC/AAC',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Column(
            children: [
              DesktopQualityChip(quality: Quality.atmosPlus),
              DesktopQualityChip(quality: Quality.atmos),
              DesktopQualityChip(
                quality: Quality.flac,
                source: MusicSource.am,
              ),
              DesktopQualityChip(
                quality: Quality.k320,
                source: MusicSource.am,
              ),
            ],
          ),
        ),
      );

      expect(find.text('Atmos+'), findsOneWidget);
      expect(find.text('Atmos'), findsOneWidget);
      expect(find.text('ALAC'), findsOneWidget);
      expect(find.text('AAC'), findsOneWidget);

      final chips = tester.widgetList<prism.TonalChip>(
        find.byType(prism.TonalChip),
      );
      for (final chip in chips) {
        expect(chip.shape, prism.AppShape.all(3));
      }
    },
  );

  testWidgets(
    'Desktop SongRow aligns titles, subtitles, badges, and row spacing uniformly across mixed Latin and CJK rows',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final rows = [
        (
          name: 'Numb',
          singer: 'Linkin Park',
          album: 'Meteora',
          quality: 'mp3',
        ),
        (
          name: 'Something to Hope For (Explicit)',
          singer: 'Phoebe Ryan',
          album: 'Something to Hope For (Explicit)',
          quality: 'flac',
        ),
        (
          name: 'time machine',
          singer: 'mj apanay、aren park',
          album: 'seen 11:23pm',
          quality: 'hires',
        ),
        (
          name: '关键词',
          singer: '林俊杰',
          album: '和自己对话',
          quality: 'alac',
        ),
        (
          name: '答案',
          singer: '杨坤、郭采洁',
          album: '今夜二十岁',
          quality: 'atmos_plus',
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          ListView(
            children: [
              for (final item in rows)
                SongRow(
                  entry: DownloadHistoryEntry(
                    id: 'row-${item.quality}',
                    musicId: 'm-${item.quality}',
                    name: item.name,
                    singer: item.singer,
                    albumName: item.album,
                    sourceCode: MusicSource.wy.code,
                    qualityCode: item.quality,
                    status: DownloadHistoryStatus.completed,
                    createdAt: DateTime.utc(2026, 12, 17),
                  ),
                  artworkVersion: null,
                  playing: false,
                  batchMode: false,
                  selected: false,
                  onToggleSelected: () {},
                  onAddNext: () {},
                  onAddToPlaylist: () {},
                  onPlay: () {},
                  onDelete: () {},
                ),
            ],
          ),
        ),
      );

      final rowFinders = find.byType(SongRow);
      expect(rowFinders, findsNWidgets(rows.length));

      double? expectedLeft;
      double? expectedGap;
      for (var i = 0; i < rows.length; i++) {
        final item = rows[i];
        final rowFinder = rowFinders.at(i);
        final titleFinder = find.descendant(
          of: rowFinder,
          matching: find.text(item.name),
        );
        final subtitleFinder = find.descendant(
          of: rowFinder,
          matching: find.text('${item.singer} · ${item.album}'),
        );
        final badgeFinder = find.descendant(
          of: rowFinder,
          matching: find.byKey(const ValueKey('song-quality-badge')),
        );

        final titleRect = tester.getRect(titleFinder);
        final subtitleRect = tester.getRect(subtitleFinder);
        final badgeRect = tester.getRect(badgeFinder);

        expectedLeft ??= titleRect.left;
        expect(titleRect.left, closeTo(expectedLeft, 0.1));
        expect(badgeRect.left, closeTo(expectedLeft, 0.1));

        expect(badgeRect.top, greaterThan(titleRect.bottom));
        expect(badgeRect.top - titleRect.bottom, greaterThanOrEqualTo(5.0));
        expect(badgeRect.height, closeTo(14.0, 0.1));
        expect(subtitleRect.left - badgeRect.right, closeTo(6.0, 0.1));
        expect(
          (badgeRect.center.dy - subtitleRect.center.dy).abs(),
          lessThanOrEqualTo(1.0),
        );

        final gap = badgeRect.top - titleRect.bottom;
        expectedGap ??= gap;
        expect(gap, closeTo(expectedGap, 0.1));
      }
    },
  );

  test('desktopQualityBadgeText formats alac/aac/atmos_plus cleanly', () {
    PlayerTrack trackWith(String label) => PlayerTrack(
      id: 't1',
      kind: PlayerTrackKind.localFile,
      title: 'Title',
      artist: 'Artist',
      album: 'Album',
      sourceLabel: '本地',
      qualityLabel: label,
    );

    expect(desktopQualityBadgeText(trackWith('atmos_plus')), 'Atmos+');
    expect(desktopQualityBadgeText(trackWith('atmos')), 'Atmos');
    expect(desktopQualityBadgeText(trackWith('alac')), 'ALAC');
    expect(desktopQualityBadgeText(trackWith('aac')), 'AAC');
    expect(desktopQualityBadgeText(trackWith('无损')), '无损');
  });
}
