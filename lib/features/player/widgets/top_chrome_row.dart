import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/music_player_glyphs.dart';
import '../../downloads/download_progress.dart';
import '../../shell/player_pull_scope.dart';
import '../player_controller.dart';
import '../sleep_timer_controller.dart';
import 'player_palette.dart';
import 'player_sleep_timer_sheet.dart';
import 'track_change_switcher.dart';

class TopChromeRow extends ConsumerWidget {
  const TopChromeRow({super.key, required this.onOpenSongs});

  final VoidCallback onOpenSongs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = ref.watch(downloadProgressProvider.select((p) => p.isBusy));
    final trackMetadata = ref.watch(
      playerControllerProvider.select(
        (s) =>
            (id: s.track?.id, title: s.track?.title, artist: s.track?.artist),
      ),
    );
    return PlayerPullHandle(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 8, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: ClipRect(
                child: TrackChangeSwitcher(
                  transitionKey:
                      'top-title:${trackMetadata.id ?? 'loading'}:'
                      '${trackMetadata.title ?? ''}:'
                      '${trackMetadata.artist ?? ''}',
                  alignment: Alignment.centerLeft,
                  incomingOffset: const Offset(1, 0),
                  fade: false,
                  child:
                      trackMetadata.title != null &&
                          trackMetadata.title!.trim().isNotEmpty
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              key: const ValueKey('player-header-title'),
                              trackMetadata.title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: playerInk(context),
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                                height: 1.05,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              key: const ValueKey('player-header-artist'),
                              trackMetadata.artist?.trim().isNotEmpty == true
                                  ? trackMetadata.artist!.trim()
                                  : '未知歌手',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: playerMuted(
                                  context,
                                ).withValues(alpha: 0.78),
                                fontSize: 13,
                                fontWeight: FontWeight.w400,
                                height: 1.05,
                              ),
                            ),
                          ],
                        )
                      : const SizedBox(height: 36),
                ),
              ),
            ),
            const SizedBox(width: 12),
            const _SleepTimerButton(),
            const SizedBox(width: 8),
            _ChromeIconButton(
              icon: const GlyphIcon(MusicActionGlyphs.musicLibrary),
              tooltip: '本地歌曲',
              onPressed: onOpenSongs,
              badge: busy,
            ),
          ],
        ),
      ),
    );
  }
}

class _SleepTimerButton extends ConsumerWidget {
  const _SleepTimerButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remaining = ref.watch(sleepTimerProvider);
    final countdown = remaining == null
        ? null
        : formatSleepTimerRemaining(remaining);
    return _ChromeIconButton(
      key: const ValueKey('player-sleep-timer-button'),
      icon: const GlyphIcon(MusicPlayerGlyphs.sleepTimer, fill: 0),
      tooltip: countdown == null ? '定时关闭音乐' : '定时关闭音乐 · 剩余 $countdown',
      onPressed: () => showPlayerSleepTimerSheet(context, ref),
      countdown: countdown,
    );
  }
}

class _ChromeIconButton extends StatelessWidget {
  const _ChromeIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.badge = false,
    this.countdown,
  });

  final Widget icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool badge;
  final String? countdown;

  @override
  Widget build(BuildContext context) {
    const size = prism.TonalButtonSize.section;
    final scheme = Theme.of(context).colorScheme;
    final countdown = this.countdown;
    final Widget content;
    if (countdown != null) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 4),
          ExcludeSemantics(child: Text(countdown)),
        ],
      );
    } else if (badge) {
      content = SizedBox.square(
        dimension: size.button,
        child: Stack(
          alignment: Alignment.center,
          children: [
            icon,
            const Positioned(
              top: 6,
              right: 6,
              child: SizedBox.square(
                dimension: 7,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFFF6B57),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      content = icon;
    }

    return prism.TonalButtonTheme(
      size: size,
      child: prism.ElasticPress(
        child: prism.IconButton(
          onPressed: onPressed,
          tooltip: tooltip,
          style: countdown == null
              ? prism.ButtonStyle.from(
                  foregroundColor: playerInk(context),
                  backgroundColor: Colors.white.withValues(alpha: 0.28),
                )
              : prism.ButtonStyle.from(
                  foregroundColor: scheme.onPrimaryContainer,
                  backgroundColor: scheme.primaryContainer,
                  iconSize: 18,
                  fixedSize: Size(double.infinity, size.button),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
          icon: content,
        ),
      ),
    );
  }
}
