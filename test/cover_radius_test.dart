import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/core/models/music_info.dart';
import 'package:cy_shine_music/core/ui/cover_radius.dart';
import 'package:cy_shine_music/features/downloads/download_history_entry.dart';
import 'package:cy_shine_music/features/playlists/playlist_models.dart';
import 'package:cy_shine_music/features/playlists/widgets/desktop_playlist_track_row.dart';
import 'package:cy_shine_music/features/playlists/widgets/playlist_artwork.dart';
import 'package:cy_shine_music/features/search/widgets/search_result_tile.dart';
import 'package:cy_shine_music/features/shell/widgets/desktop_sidebar.dart';
import 'package:cy_shine_music/features/songs/widgets/song_row.dart';

import 'helpers/prism_test_environment.dart';

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    builder: buildPrismTestEnvironment,
    home: Scaffold(body: child),
  ),
);

DownloadHistoryEntry _sampleEntry() => DownloadHistoryEntry(
  id: 'song-1',
  musicId: 'm-1',
  name: '触不可及',
  singer: '周深',
  albumName: '触不可及',
  sourceCode: MusicSource.wy.code,
  qualityCode: 'flac',
  status: DownloadHistoryStatus.completed,
  createdAt: DateTime.utc(2026, 12, 11),
);

MusicInfo _sampleMusic() => const MusicInfo(
  id: 'm-1',
  name: '触不可及',
  singer: '周深',
  source: MusicSource.wy,
  interval: '04:01',
  meta: MusicMeta(
    songId: 'm-1',
    albumName: '触不可及',
    qualitys: [],
    raw: {},
  ),
  raw: {},
);

void main() {
  testWidgets(
    'SongRow uses compact 4dp cover radius on Windows',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          SongRow(
            entry: _sampleEntry(),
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

      final coverContainer = tester
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (container) =>
                container.constraints?.maxWidth == 52 &&
                container.constraints?.maxHeight == 52,
          );
      final decoration = coverContainer.decoration! as BoxDecoration;
      expect(
        decoration.borderRadius,
        BorderRadius.circular(CoverRadius.desktopTrack),
      );
    },
  );

  testWidgets(
    'SongRow keeps 10dp cover radius on Android',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          SongRow(
            entry: _sampleEntry(),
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

      final coverContainer = tester
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (container) =>
                container.constraints?.maxWidth == 52 &&
                container.constraints?.maxHeight == 52,
          );
      final decoration = coverContainer.decoration! as BoxDecoration;
      expect(decoration.borderRadius, BorderRadius.circular(10));
    },
  );

  testWidgets(
    'SearchResultTile uses 4dp cover radius on Windows and 8dp on Android',
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          SearchResultTile(
            music: _sampleMusic(),
            onDownload: () {},
            onPlay: () {},
            onAddToPlaylist: () {},
          ),
        ),
      );

      final coverContainer = tester
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (container) =>
                container.constraints?.maxWidth == 44 &&
                container.constraints?.maxHeight == 44,
          );
      final decoration = coverContainer.decoration! as BoxDecoration;
      final expected = CoverRadius.isDesktop ? 4.0 : 8.0;
      expect(decoration.borderRadius, BorderRadius.circular(expected));
    },
  );

  testWidgets(
    'DesktopPlaylistTrackRow uses 4dp cover radius',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          DesktopPlaylistTrackRow(
            rank: 1,
            cover: const ColoredBox(color: Colors.blue),
            title: '爱人错过',
            artist: '告五人',
            album: '我肯定在几百年前就说过爱你',
          ),
        ),
      );

      final clip = tester.widget<ClipRRect>(find.byType(ClipRRect));
      expect(
        clip.borderRadius,
        BorderRadius.circular(CoverRadius.desktopTrack),
      );
    },
  );

  testWidgets(
    'DesktopSidebar playlist and leaderboard thumbnails use 3dp cover radius',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final now = DateTime.utc(2026, 12, 11);
      final playlist = LocalPlaylist(
        id: 'pl-1',
        name: '飙升榜',
        tracks: const [],
        createdAt: now,
        updatedAt: now,
      );
      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 240,
            height: 600,
            child: DesktopSidebar(
              expanded: true,
              location: '/songs',
              playlists: [playlist],
              onToggle: () {},
              onNavigate: (_) {},
              onCreatePlaylist: () {},
              onImportOnlinePlaylist: () {},
              onUpdatePlaylist: (_) {},
              onRenamePlaylist: (_) {},
              onDeletePlaylist: (_) {},
            ),
          ),
        ),
      );

      final cover = tester.widget<PlaylistCover>(find.byType(PlaylistCover));
      expect(cover.radius, CoverRadius.desktopCompact);
    },
  );
}
