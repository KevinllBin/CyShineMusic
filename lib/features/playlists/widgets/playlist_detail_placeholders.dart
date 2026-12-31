import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../shell/shell_bottom_area.dart';

class EmptyPlaylistDetail extends StatelessWidget {
  const EmptyPlaylistDetail({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        28,
        24,
        28,
        ShellBottomArea.contentPadding(context, 108),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.playlist_add_rounded,
            color: scheme.onSurfaceVariant,
            size: 52,
          ),
          const SizedBox(height: 14),
          Text(
            '歌单还是空的',
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '在歌曲页进入批量管理，即可把本地歌曲加入这里。',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class MissingPlaylist extends StatelessWidget {
  const MissingPlaylist({super.key});

  @override
  Widget build(BuildContext context) {
    final isDesktop =
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
    return Center(
      child: prism.FilledButton.icon(
        style: prism.ButtonStyle.from(
          backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
          foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
        ),
        onPressed: () => context.go(isDesktop ? '/songs' : '/playlists'),
        icon: Icon(
          isDesktop ? Icons.library_music_rounded : Icons.queue_music_rounded,
        ),
        label: Text(isDesktop ? '前往歌曲' : '前往歌单管理'),
      ),
    );
  }
}
