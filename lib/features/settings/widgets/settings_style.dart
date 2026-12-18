import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:prism_ui/icons/icons.dart';

import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/music_player_glyphs.dart';
import '../../../core/ui/music_settings_glyphs.dart';

Color selectedFill(ColorScheme scheme) => scheme.secondaryContainer;

Color selectedOnFill(ColorScheme scheme) => scheme.onSecondaryContainer;

Color choiceFill(ColorScheme scheme, bool selected) => selected
    ? selectedFill(scheme)
    : scheme.surfaceContainerHighest.withValues(alpha: 0.44);

WidgetStateProperty<Color?> choiceOverlay(ColorScheme scheme) {
  return WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.pressed)) {
      return scheme.secondaryContainer.withValues(alpha: 0.30);
    }
    if (states.contains(WidgetState.hovered) ||
        states.contains(WidgetState.focused)) {
      return scheme.secondaryContainer.withValues(alpha: 0.22);
    }
    return null;
  });
}

class SettingsSymbolBubble extends StatelessWidget {
  const SettingsSymbolBubble({super.key, required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final shape = switch (icon) {
      Icons.cloud_outlined || Icons.cable_rounded => AppGlyphs.proxies,
      Icons.cloud_sync_outlined => AppGlyphs.cloudSync,
      Icons.palette_outlined => AppGlyphs.paintbrush,
      Icons.info_outline_rounded => AppGlyphs.info,
      Icons.bug_report_outlined => AppGlyphs.cpu,
      Icons.folder_shared_outlined ||
      Icons.folder_outlined ||
      Icons.snippet_folder_outlined => AppGlyphs.resources,
      Icons.terminal_rounded => AppGlyphs.logs,
      Icons.timer_outlined => MusicPlayerGlyphs.sleepTimer,
      Icons.manage_search_rounded ||
      Icons.search_rounded => MusicActionGlyphs.navSearch,
      Icons.graphic_eq_rounded => MusicPlayerGlyphs.equalizer,
      Icons.view_day_outlined => AppGlyphs.layers,
      Icons.auto_awesome_outlined ||
      Icons.auto_awesome_rounded => AppGlyphs.sparkle,
      Icons.apps_rounded => AppGlyphs.iconTile,
      Icons.display_settings_rounded => AppGlyphs.devices,
      Icons.system_update_alt_rounded => AppGlyphs.cloudDownload,
      Icons.format_size_rounded => AppGlyphs.textSize,
      Icons.blur_on_rounded || Icons.blur_off_rounded => AppGlyphs.blur,
      Icons.gradient_outlined => AppGlyphs.palette,
      Icons.dark_mode_outlined => AppGlyphs.pureBlack,
      Icons.explore_outlined => AppGlyphs.proxies,
      Icons.picture_in_picture_alt_rounded => AppGlyphs.minimizeToTray,
      Icons.play_circle_outline_rounded => MusicSettingsGlyphs.playback,
      Icons.high_quality_rounded => MusicSettingsGlyphs.audioQuality,
      Icons.bluetooth_audio_rounded => MusicSettingsGlyphs.bluetoothAudio,
      Icons.multitrack_audio_rounded => MusicSettingsGlyphs.dualTrackAudio,
      Icons.lyrics_rounded => MusicSettingsGlyphs.lyricsBubble,
      Icons.download_for_offline_rounded => MusicSettingsGlyphs.batchDownload,
      Icons.drive_file_rename_outline_rounded => MusicSettingsGlyphs.fileRename,
      Icons.create_new_folder_outlined => MusicSettingsGlyphs.addFolder,
      Icons.file_upload_outlined => MusicSettingsGlyphs.exportConfig,
      Icons.file_download_outlined => MusicSettingsGlyphs.importConfig,
      Icons.skip_next_rounded => MusicSettingsGlyphs.skipSplash,
      Icons.crop_square_rounded => MusicSettingsGlyphs.squareCover,
      Icons.view_stream_rounded => MusicSettingsGlyphs.bottomBarMode,
      Icons.keyboard_outlined => MusicSettingsGlyphs.shortcuts,
      Icons.format_bold_rounded => MusicSettingsGlyphs.lyricWeight,
      Icons.panorama_rounded => MusicSettingsGlyphs.immersivePlayer,
      Icons.directions_car_filled_rounded => MusicSettingsGlyphs.carPadMode,
      Icons.playlist_play_rounded => MusicActionGlyphs.sidebarPlaylists,
      Icons.library_music_outlined => MusicActionGlyphs.sidebarSongs,
      Icons.swap_horiz_rounded => AppGlyphs.swap,
      Icons.sync_rounded => AppGlyphs.sync,
      Symbols.audio_file => MusicSettingsGlyphs.audioSource,
      _ => null,
    };
    return SizedBox(
      width: 24,
      height: 28,
      child: Center(
        child: shape != null
            ? GlyphIcon(shape, size: 20, color: color)
            : icon.fontFamily?.startsWith('MaterialSymbols') == true
            ? VariedIcon.varied(icon, size: 20, weight: 300, color: color)
            : Icon(icon, size: 20, color: color),
      ),
    );
  }
}
