import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/music_info.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/cover_radius.dart';
import '../../downloads/download_history_entry.dart';
import '../playlist_models.dart';
import '../playlist_name_dialog.dart';
import '../playlist_store.dart';
import 'playlist_artwork.dart';

/// Builds cascading submenu items for「添加到歌单」: every local playlist
/// (with its cover thumbnail) followed by a「新建歌单」action.
List<prism.PopupMenuItem> buildAddToPlaylistSubmenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required Future<int> Function(LocalPlaylist playlist) onAddToPlaylist,
  String? singleDuplicateMessage,
  String? emptySelectionMessage,
  bool Function()? hasTargets,
}) {
  final playlists = ref.read(localPlaylistsProvider);
  final scheme = Theme.of(context).colorScheme;

  Future<void> addAndNotify(LocalPlaylist playlist) async {
    if (hasTargets != null && !hasTargets()) {
      if (context.mounted && emptySelectionMessage != null) {
        showAppToast(context, emptySelectionMessage, type: AppToastType.info);
      }
      return;
    }
    try {
      final added = await onAddToPlaylist(playlist);
      if (!context.mounted) return;
      showAppToast(
        context,
        added == 0
            ? (singleDuplicateMessage ?? '歌曲已在「${playlist.name}」中')
            : '已添加 $added 首到「${playlist.name}」',
        type: added == 0 ? AppToastType.info : AppToastType.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      showAppToast(context, '添加到歌单失败：$error', type: AppToastType.error);
    }
  }

  Future<void> createAndAdd() async {
    if (hasTargets != null && !hasTargets()) {
      if (context.mounted && emptySelectionMessage != null) {
        showAppToast(context, emptySelectionMessage, type: AppToastType.info);
      }
      return;
    }
    final name = await showPlaylistNameDialog(
      context,
      title: '新建歌单',
      actionLabel: '创建',
    );
    if (name == null || !context.mounted) return;
    try {
      final playlist = await ref
          .read(localPlaylistsProvider.notifier)
          .create(name);
      if (!context.mounted) return;
      await addAndNotify(playlist);
    } on PlaylistStoreException catch (error) {
      if (context.mounted) {
        showAppToast(context, error.message, type: AppToastType.warning);
      }
    }
  }

  return [
    for (final playlist in playlists)
      prism.PopupMenuItem(
        label: playlist.name,
        leading: PlaylistCover(
          playlist: playlist,
          size: 20,
          radius: CoverRadius.desktopCompact,
          placeholder: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(CoverRadius.desktopCompact),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.music_note_rounded,
              size: 13,
              color: scheme.onSecondaryContainer,
            ),
          ),
        ),
        executeImmediately: true,
        onPressed: () => unawaited(addAndNotify(playlist)),
      ),
    prism.PopupMenuItem(
      label: '新建歌单',
      leading: const Icon(Icons.add_circle_outline_rounded, size: 18),
      section: playlists.isNotEmpty ? const prism.PopupMenuSection() : null,
      executeImmediately: true,
      onPressed: () => unawaited(createAndAdd()),
    ),
  ];
}

List<prism.PopupMenuItem> buildAddEntriesToPlaylistSubmenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required List<DownloadHistoryEntry> Function() entriesBuilder,
}) {
  return buildAddToPlaylistSubmenuItems(
    context: context,
    ref: ref,
    emptySelectionMessage: '请先选择歌曲',
    hasTargets: () => entriesBuilder().isNotEmpty,
    onAddToPlaylist: (playlist) => ref
        .read(localPlaylistsProvider.notifier)
        .addTracks(playlist.id, entriesBuilder()),
  );
}

List<prism.PopupMenuItem> buildAddMusicsToPlaylistSubmenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required List<MusicInfo> Function() musicsBuilder,
}) {
  return buildAddToPlaylistSubmenuItems(
    context: context,
    ref: ref,
    emptySelectionMessage: '请先选择歌曲',
    hasTargets: () => musicsBuilder().isNotEmpty,
    onAddToPlaylist: (playlist) => ref
        .read(localPlaylistsProvider.notifier)
        .addMusics(playlist.id, musicsBuilder()),
  );
}
