import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/widgets/quality_option_tile.dart';
import '../../playlists/widgets/add_music_to_playlist.dart';
import '../../search/widgets/quality_picker_sheet.dart';
import '../../shell/desktop_volume_provider.dart';
import '../player_controller.dart';
import '../sleep_timer_controller.dart';
import 'player_cover_actions_sheet.dart';
import 'player_quality_sheet.dart';
import 'player_sleep_timer_sheet.dart';

final desktopPlayerShowTranslationProvider = StateProvider<bool>((ref) => true);

String formatDesktopPlayerTime(Duration value) {
  final safe = value.isNegative ? Duration.zero : value;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

IconData desktopPlaybackModeIcon(PlayerPlaybackMode mode) => switch (mode) {
  PlayerPlaybackMode.sequence => Icons.repeat_rounded,
  PlayerPlaybackMode.shuffle => Icons.shuffle_rounded,
  PlayerPlaybackMode.repeatOne => Icons.repeat_one_rounded,
};

IconData desktopVolumeIcon(double effectiveVolume) {
  if (effectiveVolume <= 0.001) return Icons.volume_off_rounded;
  if (effectiveVolume < 0.5) return Icons.volume_down_rounded;
  return Icons.volume_up_rounded;
}

String desktopQualityBadgeText(PlayerTrack? track) {
  if (track == null) return '';
  final quality = Quality.tryFromCode(track.qualityLabel);
  if (quality != null) {
    return switch (quality) {
      Quality.atmosPlus => 'Atmos+',
      Quality.atmos => 'Atmos',
      Quality.master => 'Master',
      Quality.hires => 'Hi-Res',
      Quality.flac24bit => '24-bit',
      Quality.wav => 'WAV',
      Quality.ape => 'APE',
      Quality.flac => 'FLAC',
      Quality.k320 => '320K',
      Quality.k192 => '192K',
      Quality.k128 => '128K',
    };
  }
  final raw = track.qualityLabel.trim();
  return raw.isEmpty ? (track.isLocal ? '本地' : '标准') : raw;
}

/// Click-to-open PrismUI volume popover button used by both the desktop
/// floating capsule and the immersive desktop player capsule.
class DesktopVolumeButton extends ConsumerStatefulWidget {
  const DesktopVolumeButton({
    super.key,
    this.foregroundColor,
    this.showPercentageBelow = false,
    this.onOpenChanged,
    this.useRootNavigator = true,
  });

  final Color? foregroundColor;
  final bool showPercentageBelow;
  final ValueChanged<bool>? onOpenChanged;
  final bool useRootNavigator;

  @override
  ConsumerState<DesktopVolumeButton> createState() =>
      _DesktopVolumeButtonState();
}

class _DesktopVolumeButtonState extends ConsumerState<DesktopVolumeButton> {
  final _anchorKey = GlobalKey();
  prism.AnchoredPopupRoute<void>? _openRoute;

  @override
  void dispose() {
    final route = _openRoute;
    _openRoute = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isCurrent) route.navigator?.pop();
      });
    }
    super.dispose();
  }

  void _togglePopover() {
    final existing = _openRoute;
    if (existing != null && existing.isCurrent) {
      existing.navigator?.pop();
      return;
    }
    final navigator = Navigator.maybeOf(
      context,
      rootNavigator: widget.useRootNavigator,
    );
    final navigatorBox = navigator?.context.findRenderObject();
    final anchorBox = _anchorKey.currentContext?.findRenderObject();
    if (navigator == null ||
        navigatorBox is! RenderBox ||
        !navigatorBox.hasSize ||
        anchorBox is! RenderBox ||
        !anchorBox.hasSize) {
      return;
    }
    final origin = anchorBox.localToGlobal(
      Offset.zero,
      ancestor: navigatorBox,
    );
    final rect = origin & anchorBox.size;
    final route = _openRoute = prism.AnchoredPopupRoute<void>(
      barrierLabel: '关闭音量调节',
      placement: prism.PopupPlacement.belowPoint,
      elevated: prism.ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => Offset(rect.center.dx, rect.top - 8) & Size.zero,
      avoid: rect,
      builder: (_) => const _DesktopVolumePopoverCard(),
    );
    widget.onOpenChanged?.call(true);
    unawaited(
      navigator.push(route).whenComplete(() {
        if (identical(_openRoute, route)) {
          _openRoute = null;
        }
        widget.onOpenChanged?.call(false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final volState = ref.watch(desktopVolumeProvider);
    final effective = volState.effectiveVolume;
    final percent = (effective * 100).round();
    final scheme = Theme.of(context).colorScheme;
    final fg = widget.foregroundColor ?? scheme.onSurface;

    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
          ref.read(desktopVolumeProvider.notifier).adjustVolume(delta);
        }
      },
      child: Tooltip(
        message: volState.muted ? '已静音 · 点击调节音量' : '音量 $percent% · 点击调节',
        child: Material(
          key: _anchorKey,
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _togglePopover,
            child: widget.showPercentageBelow
                ? SizedBox(
                    width: 40,
                    height: 38,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(desktopVolumeIcon(effective), size: 17, color: fg),
                        const SizedBox(height: 1),
                        Text(
                          '$percent',
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.05,
                            fontWeight: FontWeight.w500,
                            color: fg.withValues(alpha: 0.72),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  )
                : SizedBox(
                    height: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            desktopVolumeIcon(effective),
                            size: 19,
                            color: fg,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '$percent',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: fg.withValues(alpha: 0.78),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _DesktopVolumePopoverCard extends ConsumerWidget {
  const _DesktopVolumePopoverCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final volState = ref.watch(desktopVolumeProvider);
    final effective = volState.effectiveVolume;
    final percent = (effective * 100).round();
    final scheme = Theme.of(context).colorScheme;

    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
          ref.read(desktopVolumeProvider.notifier).adjustVolume(delta);
        }
      },
      child: DecoratedBox(
        key: const ValueKey('desktop-volume-popover'),
        decoration: ShapeDecoration(
          color: prism.SurfaceLevel.floatingOf(
            prism.Theme.of(context).colorScheme,
          ).colorOf(prism.Theme.of(context).colorScheme),
          shape: prism.AppShape.lg,
        ),
        child: SizedBox(
          width: 224,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    prism.IconButton(
                      key: const ValueKey('desktop-volume-mute-button'),
                      tooltip: volState.muted ? '取消静音 (Ctrl+M)' : '静音 (Ctrl+M)',
                      onPressed: () =>
                          ref.read(desktopVolumeProvider.notifier).toggleMute(),
                      style: prism.ButtonStyle.from(
                        fixedSize: const Size.square(32),
                        minimumSize: const Size.square(32),
                        padding: EdgeInsets.zero,
                      ),
                      icon: Icon(
                        desktopVolumeIcon(effective),
                        size: 18,
                        color: volState.muted
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        volState.muted ? '已静音' : '音量',
                        style: prism.AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.onSurface),
                      ),
                    ),
                    Text(
                      '$percent%',
                      style: prism.AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(
                            color: scheme.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                prism.Slider(
                  key: const ValueKey('desktop-volume-slider'),
                  value: effective,
                  onChanged: (v) =>
                      ref.read(desktopVolumeProvider.notifier).setVolume(v),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared PrismUI context menu items for the desktop floating capsule and the
/// immersive desktop player capsule.
List<prism.PopupMenuItem> buildDesktopPlayerMenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required bool inFullPlayer,
  required VoidCallback onToggleQueue,
  VoidCallback? onOpenPlayer,
  VoidCallback? onDismissPlayer,
  bool? showTranslation,
  VoidCallback? onToggleTranslation,
}) {
  final state = ref.read(playerControllerProvider);
  final controller = ref.read(playerControllerProvider.notifier);
  final track = state.track;
  final music = controller.currentMusic;
  final canControl = track != null && !state.loading;
  final queueCount = state.queue.isEmpty
      ? (track == null ? 0 : 1)
      : state.queue.length;
  final qualityOptions = track == null
      ? const []
      : availablePlaybackQualityOptions(track);
  final currentQuality = track == null
      ? null
      : Quality.tryFromCode(track.qualityLabel);
  final sleepRemaining = ref.read(sleepTimerProvider);

  return [
    prism.PopupMenuItem(
      label: state.playing ? '暂停播放' : '继续播放',
      leading: Icon(
        state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        size: 18,
      ),
      executeImmediately: true,
      onPressed: canControl ? () => unawaited(controller.toggle()) : null,
    ),
    prism.PopupMenuItem(
      label: '上一首',
      leading: const Icon(Icons.skip_previous_rounded, size: 18),
      executeImmediately: true,
      onPressed: canControl ? () => unawaited(controller.playPrevious()) : null,
    ),
    prism.PopupMenuItem(
      label: '下一首',
      leading: const Icon(Icons.skip_next_rounded, size: 18),
      executeImmediately: true,
      onPressed: canControl ? () => unawaited(controller.playNext()) : null,
    ),
    prism.PopupMenuItem(
      label: '播放模式',
      subtitle: state.playbackMode.label,
      leading: Icon(desktopPlaybackModeIcon(state.playbackMode), size: 18),
      section: const prism.PopupMenuSection(),
      subItems: [
        for (final mode in PlayerPlaybackMode.values)
          prism.PopupMenuItem(
            label: mode.label,
            leading: Icon(desktopPlaybackModeIcon(mode), size: 18),
            checked: state.playbackMode == mode,
            executeImmediately: true,
            onPressed: () => controller.setPlaybackMode(mode),
          ),
      ],
    ),
    prism.PopupMenuItem(
      label: '播放队列',
      subtitle: '$queueCount 首',
      leading: const Icon(Icons.queue_music_rounded, size: 18),
      executeImmediately: true,
      onPressed: onToggleQueue,
    ),
    if (track != null && !track.isLocal && music != null) ...[
      if (qualityOptions.length > 1)
        prism.PopupMenuItem(
          label: '切换音质',
          subtitle: playerQualityLabel(track),
          leading: const Icon(Icons.high_quality_rounded, size: 18),
          section: const prism.PopupMenuSection(),
          subItems: [
            for (final option in qualityOptions)
              prism.PopupMenuItem(
                label: qualityName(
                  option.type,
                  source: track.sourceLabel == MusicSource.am.label
                      ? MusicSource.am
                      : null,
                ),
                subtitle: option.size,
                checked: option.type == currentQuality,
                executeImmediately: true,
                onPressed: state.loading
                    ? null
                    : () => unawaited(controller.switchQuality(option.type)),
              ),
          ],
        ),
      prism.PopupMenuItem(
        label: '添加到歌单',
        glyph: MusicActionGlyphs.playlistAdd,
        section: qualityOptions.length <= 1
            ? const prism.PopupMenuSection()
            : null,
        executeImmediately: true,
        onPressed: () =>
            unawaited(showAddMusicToPlaylist(context, ref, music)),
      ),
      prism.PopupMenuItem(
        label: '下载歌曲',
        glyph: MusicActionGlyphs.download,
        executeImmediately: true,
        onPressed: () =>
            unawaited(showQualityPickerSheet(context, music, asSheet: true)),
      ),
    ],
    if (showTranslation != null && onToggleTranslation != null)
      prism.PopupMenuItem(
        label: showTranslation ? '隐藏歌词翻译' : '显示歌词翻译',
        leading: const Icon(Icons.translate_rounded, size: 18),
        section: const prism.PopupMenuSection(),
        executeImmediately: true,
        onPressed: onToggleTranslation,
      ),
    prism.PopupMenuItem(
      label: '定时关闭',
      subtitle: sleepRemaining == null
          ? null
          : '剩余 ${formatSleepTimerRemaining(sleepRemaining)}',
      glyph: prism_glyphs.AppGlyphs.clock,
      section: showTranslation == null ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: () => unawaited(showPlayerSleepTimerSheet(context, ref)),
    ),
    if (track != null)
      prism.PopupMenuItem(
        label: '歌曲选项与外观',
        glyph: prism_glyphs.AppGlyphs.sliders,
        executeImmediately: true,
        onPressed: () => unawaited(
          showPlayerCoverActionsSheet(context, ref, track: track, wide: true),
        ),
      ),
    if (!inFullPlayer && onOpenPlayer != null)
      prism.PopupMenuItem(
        label: '展开全屏播放页',
        leading: const Icon(Icons.open_in_full_rounded, size: 18),
        section: const prism.PopupMenuSection(),
        executeImmediately: true,
        onPressed: onOpenPlayer,
      ),
    if (inFullPlayer && onDismissPlayer != null)
      prism.PopupMenuItem(
        label: '收起播放页',
        leading: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
        section: const prism.PopupMenuSection(),
        executeImmediately: true,
        onPressed: onDismissPlayer,
      ),
  ];
}
