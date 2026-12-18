import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:prism_ui/icons/prism_glyphs.dart';
import 'package:prism_ui/icons/icons.dart' as prism_glyph;

import '../../downloads/download_progress.dart';
import '../../../core/ui/music_action_glyphs.dart';

/// The action sets used by local songs, saved playlists and online results.
class SongActionsMenu extends StatelessWidget {
  const SongActionsMenu._({super.key, required this.items});

  factory SongActionsMenu.local({
    Key? key,
    required VoidCallback onDelete,
    required VoidCallback onAddToPlaylist,
    required VoidCallback onAddNext,
  }) => SongActionsMenu._(
    key: key,
    items: localItems(
      onDelete: onDelete,
      onAddToPlaylist: onAddToPlaylist,
      onAddNext: onAddNext,
    ),
  );

  static List<prism.PopupMenuItem> localItems({
    VoidCallback? onPlay,
    required VoidCallback onDelete,
    VoidCallback? onAddToPlaylist,
    VoidCallback? onOpenInExplorer,
    List<prism.PopupMenuItem> addToPlaylistSubItems = const [],
    required VoidCallback onAddNext,
  }) => [
    if (onPlay != null) _play(onPlay),
    _addNext(onAddNext, label: '下一首播放'),
    _addToPlaylist(onAddToPlaylist, subItems: addToPlaylistSubItems),
    if (onOpenInExplorer != null)
      prism.PopupMenuItem(
        label: '在资源管理器中打开',
        leading: const Icon(Icons.folder_open_rounded, size: 18),
        executeImmediately: true,
        onPressed: onOpenInExplorer,
      ),
    prism.PopupMenuItem(
      label: '删除',
      glyph: MusicActionGlyphs.trash,
      section: onPlay != null ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: onDelete,
      danger: true,
    ),
  ];

  factory SongActionsMenu.playlist({
    Key? key,
    required VoidCallback onRemove,
    required VoidCallback? onAddNext,
    required VoidCallback? onDownload,
    DownloadTask? downloadTask,
    bool downloaded = false,
  }) => SongActionsMenu._(
    key: key,
    items: playlistItems(
      onRemove: onRemove,
      onAddNext: onAddNext,
      onDownload: onDownload,
      downloadTask: downloadTask,
      downloaded: downloaded,
    ),
  );

  static List<prism.PopupMenuItem> playlistItems({
    VoidCallback? onPlay,
    required VoidCallback onRemove,
    required VoidCallback? onAddNext,
    required VoidCallback? onDownload,
    DownloadTask? downloadTask,
    bool downloaded = false,
  }) => [
    if (onPlay != null) _play(onPlay),
    _addNext(onAddNext),
    _download(onDownload, downloadTask, downloaded: downloaded),
    prism.PopupMenuItem(
      label: '移出歌单',
      glyph: MusicActionGlyphs.playlistRemove,
      section: onPlay != null ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: onRemove,
      danger: true,
    ),
  ];

  factory SongActionsMenu.online({
    Key? key,
    required VoidCallback onDownload,
    required VoidCallback onAddToPlaylist,
    DownloadTask? downloadTask,
  }) => SongActionsMenu._(
    key: key,
    items: onlineItems(
      onDownload: onDownload,
      onAddToPlaylist: onAddToPlaylist,
      downloadTask: downloadTask,
    ),
  );

  static List<prism.PopupMenuItem> onlineItems({
    VoidCallback? onPlay,
    VoidCallback? onAddNext,
    required VoidCallback onDownload,
    VoidCallback? onAddToPlaylist,
    List<prism.PopupMenuItem> addToPlaylistSubItems = const [],
    DownloadTask? downloadTask,
  }) => [
    if (onPlay != null) _play(onPlay),
    if (onAddNext != null) _addNext(onAddNext, label: '下一首播放'),
    _download(onDownload, downloadTask),
    _addToPlaylist(onAddToPlaylist, subItems: addToPlaylistSubItems),
  ];

  static List<prism.PopupMenuItem> batchItems({
    VoidCallback? onPlaySelected,
    VoidCallback? onDownloadSelected,
    VoidCallback? onAddSelectedToPlaylist,
    List<prism.PopupMenuItem> addToPlaylistSubItems = const [],
    VoidCallback? onDeleteSelected,
    String deleteLabel = '删除选中歌曲',
  }) => [
    if (onPlaySelected != null)
      prism.PopupMenuItem(
        label: '播放选中歌曲',
        leading: const Icon(Icons.play_arrow_rounded, size: 18),
        executeImmediately: true,
        onPressed: onPlaySelected,
      ),
    if (onDownloadSelected != null)
      prism.PopupMenuItem(
        label: '下载选中歌曲',
        glyph: MusicActionGlyphs.download,
        executeImmediately: true,
        onPressed: onDownloadSelected,
      ),
    if (onAddSelectedToPlaylist != null || addToPlaylistSubItems.isNotEmpty)
      _addToPlaylist(
        onAddSelectedToPlaylist,
        subItems: addToPlaylistSubItems,
      ),
    if (onDeleteSelected != null)
      prism.PopupMenuItem(
        label: deleteLabel,
        glyph: MusicActionGlyphs.trash,
        section: const prism.PopupMenuSection(),
        executeImmediately: true,
        onPressed: onDeleteSelected,
        danger: true,
      ),
  ];

  final List<prism.PopupMenuItem> items;

  static prism.PopupMenuItem _play(VoidCallback onPressed) =>
      prism.PopupMenuItem(
        label: '立即播放',
        leading: const Icon(Icons.play_arrow_rounded, size: 18),
        executeImmediately: true,
        onPressed: onPressed,
      );

  static prism.PopupMenuItem _addToPlaylist(
    VoidCallback? onPressed, {
    List<prism.PopupMenuItem> subItems = const [],
  }) => prism.PopupMenuItem(
    label: '添加到歌单',
    glyph: MusicActionGlyphs.playlistAdd,
    executeImmediately: subItems.isEmpty,
    onPressed: subItems.isEmpty ? onPressed : null,
    subItems: subItems,
  );

  static prism.PopupMenuItem _addNext(
    VoidCallback? onPressed, {
    String label = '添加到下一首播放',
  }) => prism.PopupMenuItem(
    label: label,
    glyph: MusicActionGlyphs.playNext,
    executeImmediately: true,
    onPressed: onPressed,
  );

  static prism.PopupMenuItem _download(
    VoidCallback? onPressed,
    DownloadTask? task, {
    bool downloaded = false,
  }) {
    final busy = task?.isBusy ?? false;
    final done = downloaded || task?.stage == DownloadStage.done;
    final fraction = task?.fraction;
    return prism.PopupMenuItem(
      label: done
          ? '已下载'
          : busy
          ? fraction == null
                ? '正在下载'
                : '正在下载 ${(fraction * 100).round()}%'
          : '下载',
      glyph: done ? MusicActionGlyphs.downloaded : MusicActionGlyphs.download,
      executeImmediately: true,
      onPressed: busy || done ? null : onPressed,
    );
  }

  @override
  Widget build(BuildContext context) => prism.PopupAnchor(
    targetBuilder: (open) => prism.IconButton(
      tooltip: '歌曲操作',
      onPressed: open,
      icon: const prism_glyph.GlyphIcon(AppGlyphs.more),
    ),
    popupBuilder: (_) => prism.PopupMenu(items: items),
  );
}
