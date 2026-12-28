import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' as prism_icons;
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/services/desktop_window_service.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/music_player_glyphs.dart';
import '../../../core/ui/music_settings_glyphs.dart';
import '../../../core/ui/widgets/quality_option_tile.dart';
import '../../playlists/widgets/add_music_to_playlist.dart';
import '../../search/widgets/quality_picker_sheet.dart';
import '../../shell/desktop_shortcuts.dart';
import '../../shell/desktop_volume_provider.dart';
import '../../shell/widgets/desktop_capsule_controls.dart';
import '../desktop_lyrics.dart';
import '../player_controller.dart';
import '../sleep_timer_controller.dart';
import 'player_cover_actions_sheet.dart';
import 'player_quality_sheet.dart';
import 'player_sleep_timer_sheet.dart';

final desktopPlayerShowTranslationProvider = StateProvider<bool>((ref) => true);
final desktopPlayerHideLyricsProvider = StateProvider<bool>((ref) => false);

String formatDesktopPlayerTime(Duration value) {
  final safe = value.isNegative ? Duration.zero : value;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

prism_icons.Glyph desktopPlaybackModeGlyph(PlayerPlaybackMode mode) =>
    switch (mode) {
      PlayerPlaybackMode.sequence => MusicPlayerGlyphs.modeRepeat,
      PlayerPlaybackMode.shuffle => MusicPlayerGlyphs.modeShuffle,
      PlayerPlaybackMode.repeatOne => MusicPlayerGlyphs.modeRepeatOne,
    };

prism_icons.Glyph desktopVolumeGlyph(double effectiveVolume) {
  if (effectiveVolume <= 0.001) return MusicPlayerGlyphs.volumeOff;
  if (effectiveVolume < 0.5) return MusicPlayerGlyphs.volumeDown;
  return MusicPlayerGlyphs.volumeUp;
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
  if (raw.isEmpty) return track.isLocal ? '本地' : '标准';
  final isAsciiToken = RegExp(r'^[a-zA-Z0-9_+. -]+$').hasMatch(raw);
  return isAsciiToken ? raw.toUpperCase() : raw;
}

/// Click-to-open PrismUI volume popover button used by both the desktop
/// floating capsule and the immersive desktop player capsule.
class DesktopVolumeButton extends ConsumerStatefulWidget {
  const DesktopVolumeButton({
    super.key,
    this.foregroundColor,
    this.labelColor,
    this.showPercentageBelow = false,
    this.onOpenChanged,
    this.avoidRectOf,
    this.useRootNavigator = true,
  });

  final Color? foregroundColor;

  /// Colour of the percentage caption when [showPercentageBelow] is set.
  final Color? labelColor;
  final bool showPercentageBelow;
  final ValueChanged<bool>? onOpenChanged;

  /// Optional rect resolver (in the target navigator's coordinates) that the
  /// popover should stay clear of, such as the enclosing player capsule.
  final Rect? Function(RenderBox navigatorBox)? avoidRectOf;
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
    final origin = anchorBox.localToGlobal(Offset.zero, ancestor: navigatorBox);
    final rect = origin & anchorBox.size;
    final avoidRect = widget.avoidRectOf?.call(navigatorBox) ?? rect;
    final route = _openRoute = prism.AnchoredPopupRoute<void>(
      barrierLabel: '关闭音量调节',
      placement: prism.PopupPlacement.belowPoint,
      elevated: prism.ElevatedSurfaceTheme.isIn(context),
      anchorOf: () => Offset(rect.center.dx, avoidRect.top - 8) & Size.zero,
      avoid: avoidRect,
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
    final (muted, percent, volumeGlyph) = ref.watch(
      desktopVolumeProvider.select(
        (s) => (
          s.muted,
          (s.effectiveVolume * 100).round(),
          desktopVolumeGlyph(s.effectiveVolume),
        ),
      ),
    );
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
        message: muted ? '已静音 · 点击调节音量' : '音量 $percent% · 点击调节',
        preferBelow: false,
        verticalOffset: widget.showPercentageBelow
            ? kDesktopCapsuleTooltipVerticalOffset
            : null,
        child: widget.showPercentageBelow
            ? DesktopCapsuleLabeledInk(
                key: _anchorKey,
                color: fg,
                onPressed: _togglePopover,
                child: DesktopCapsuleLabeledGlyph(
                  icon: prism_icons.GlyphIcon(volumeGlyph, size: 19, color: fg),
                  label: '$percent',
                  labelColor: widget.labelColor ?? fg.withValues(alpha: 0.72),
                ),
              )
            : Material(
                key: _anchorKey,
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _togglePopover,
                  child: SizedBox(
                    height: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          prism_icons.GlyphIcon(
                            volumeGlyph,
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
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
          ref.read(desktopVolumeProvider.notifier).adjustVolume(delta);
        }
      },
      child: prism.PopupGlassCard(
        key: const ValueKey('desktop-volume-popover'),
        child: const RepaintBoundary(child: _DesktopVolumePopoverContent()),
      ),
    );
  }
}

class _DesktopVolumePopoverContent extends ConsumerWidget {
  const _DesktopVolumePopoverContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final volState = ref.watch(desktopVolumeProvider);
    final effective = volState.effectiveVolume;
    final percent = (effective * 100).round();
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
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
                  tooltip: ref.watch(
                    desktopShortcutsProvider.select(
                      (s) => s.tooltip(
                        DesktopAction.mute,
                        volState.muted ? '取消静音' : '静音',
                      ),
                    ),
                  ),
                  onPressed: () =>
                      ref.read(desktopVolumeProvider.notifier).toggleMute(),
                  style: prism.ButtonStyle.from(
                    fixedSize: const Size.square(32),
                    minimumSize: const Size.square(32),
                    padding: EdgeInsets.zero,
                  ),
                  icon: prism_icons.GlyphIcon(
                    desktopVolumeGlyph(effective),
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
              onChangeEnd: (value) {
                final volume = ref.read(desktopVolumeProvider.notifier);
                volume.setVolume(value);
                unawaited(volume.commitPersistence());
              },
            ),
          ],
        ),
      ),
    );
  }
}

List<prism.PopupMenuItem> _desktopLyricsItems(WidgetRef ref) {
  if (!DesktopWindowService.isSupported) return const [];
  final options = ref.read(desktopLyricsProvider);
  final notifier = ref.read(desktopLyricsProvider.notifier);
  return [
    prism.PopupMenuItem(
      label: options.enabled ? '隐藏桌面歌词' : '显示桌面歌词',
      glyph: MusicPlayerGlyphs.lyrics,
      executeImmediately: true,
      onPressed: notifier.toggle,
    ),
    if (options.enabled)
      prism.PopupMenuItem(
        label: options.locked ? '解锁桌面歌词' : '锁定桌面歌词',
        glyph: options.locked
            ? prism_glyphs.AppGlyphs.lockOpen
            : prism_glyphs.AppGlyphs.lock,
        executeImmediately: true,
        onPressed: notifier.toggleLock,
      ),
  ];
}

/// Compact PrismUI menu items for the desktop capsule's `...` button.
///
/// Transport, mode, queue, quality, and volume already sit directly on the
/// capsule bar, so this menu exposes the lyric translation toggle (in the full
/// player), sleep timer, and song options & appearance sheet.
List<prism.PopupMenuItem> buildDesktopCapsuleMoreMenuItems({
  required BuildContext context,
  required WidgetRef ref,
  bool inFullPlayer = false,
}) {
  final track = ref.read(playerControllerProvider).track;
  final sleepRemaining = ref.read(sleepTimerProvider);
  final showTranslation = inFullPlayer
      ? ref.read(desktopPlayerShowTranslationProvider)
      : null;

  return [
    ..._desktopLyricsItems(ref),
    if (showTranslation != null)
      prism.PopupMenuItem(
        label: showTranslation ? '隐藏歌词翻译' : '显示歌词翻译',
        glyph: MusicPlayerGlyphs.translate,
        executeImmediately: true,
        onPressed: () {
          final notifier = ref.read(
            desktopPlayerShowTranslationProvider.notifier,
          );
          notifier.state = !notifier.state;
        },
      ),
    prism.PopupMenuItem(
      label: '定时关闭',
      subtitle: sleepRemaining == null
          ? null
          : '剩余 ${formatSleepTimerRemaining(sleepRemaining)}',
      glyph: MusicPlayerGlyphs.sleepTimer,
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
  ];
}

/// Anchored PrismUI popup menu items for the desktop capsule's quality button.
List<prism.PopupMenuItem> buildDesktopCapsuleQualityMenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required PlayerTrack track,
}) {
  final options = availablePlaybackQualityOptions(track);
  if (track.isLocal || options.length < 2) return const [];
  final current = Quality.tryFromCode(track.qualityLabel);
  final source = track.sourceLabel == MusicSource.am.label
      ? MusicSource.am
      : null;
  final container = ProviderScope.containerOf(context, listen: false);
  final controller = ref.read(playerControllerProvider.notifier);
  final loading = ref.read(playerControllerProvider).loading;

  return [
    for (final option in options)
      prism.PopupMenuItem(
        label: qualityName(option.type, source: source),
        subtitle: option.size?.trim().isNotEmpty == true ? option.size : null,
        checked: option.type == current,
        executeImmediately: true,
        onPressed: loading
            ? null
            : option.type == current
            ? () {}
            : () {
                if (!controller.mounted) return;
                if (container.read(playerControllerProvider).track?.id !=
                    track.id) {
                  if (context.mounted) {
                    showAppToast(context, '当前歌曲已变化，请重新选择音质');
                  }
                  return;
                }
                unawaited(controller.switchQuality(option.type));
              },
      ),
  ];
}

/// Shared PrismUI right-click menu items for the desktop floating capsule and
/// the immersive desktop player stage.
List<prism.PopupMenuItem> buildDesktopPlayerMenuItems({
  required BuildContext context,
  required WidgetRef ref,
}) {
  final state = ref.read(playerControllerProvider);
  final controller = ref.read(playerControllerProvider.notifier);
  final track = state.track;
  final music = controller.currentMusic;
  final qualityOptions = track == null
      ? const []
      : availablePlaybackQualityOptions(track);
  final currentQuality = track == null
      ? null
      : Quality.tryFromCode(track.qualityLabel);
  final hasOnlineActions = track != null && !track.isLocal && music != null;
  final sleepRemaining = ref.read(sleepTimerProvider);

  return [
    if (hasOnlineActions) ...[
      if (qualityOptions.length > 1)
        prism.PopupMenuItem(
          label: '切换音质',
          subtitle: playerQualityLabel(track),
          glyph: MusicSettingsGlyphs.audioQuality,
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
        executeImmediately: true,
        onPressed: () => unawaited(showAddMusicToPlaylist(context, ref, music)),
      ),
      prism.PopupMenuItem(
        label: '下载歌曲',
        glyph: MusicActionGlyphs.download,
        executeImmediately: true,
        onPressed: () =>
            unawaited(showQualityPickerSheet(context, music, asSheet: true)),
      ),
    ],
    prism.PopupMenuItem(
      label: '定时关闭',
      subtitle: sleepRemaining == null
          ? null
          : '剩余 ${formatSleepTimerRemaining(sleepRemaining)}',
      glyph: MusicPlayerGlyphs.sleepTimer,
      section: hasOnlineActions ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: () => unawaited(showPlayerSleepTimerSheet(context, ref)),
    ),
    ..._desktopLyricsItems(ref),
    if (track != null)
      prism.PopupMenuItem(
        label: '歌曲选项与外观',
        glyph: prism_glyphs.AppGlyphs.sliders,
        executeImmediately: true,
        onPressed: () => unawaited(
          showPlayerCoverActionsSheet(context, ref, track: track, wide: true),
        ),
      ),
  ];
}
