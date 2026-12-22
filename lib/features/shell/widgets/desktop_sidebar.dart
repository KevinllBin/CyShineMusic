import 'dart:async';

import 'package:flutter/material.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/desktop_window_service.dart';
import '../../../core/ui/cover_radius.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../playlists/playlist_models.dart';
import '../../playlists/widgets/playlist_artwork.dart';
import '../shell_route_utils.dart';

/// Breakpoint matching FlClash's desktop expansion discipline: below this width
/// the sidebar stays as a 48dp rail and its toggle opens an elevated overlay
/// pane over the content instead of squeezing the main viewport.
const kDesktopSidebarExpandBreakpoint = 960.0;

/// FlClash-inspired Prism UI desktop navigation sidebar.
///
/// Renders on Prism's `chromeSurface` (translucent when Windows Mica/Blur
/// backdrop is active) with a hairline inner border, animated
/// `Glyphs.sidebar` collapse/expand toggle, `AnimatedGlyph` destinations,
/// elastic worm-stretching selection indicator, compact-window overlay pane,
/// playlist create/import popup menu, playlist cover thumbnails,
/// drag-to-reorder playlists, and right-click context menus.
class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    this.sidebarKey,
    this.toggleShortcut,
    this.topHeaderHeight = 0,
    this.topHeaderLeading,
    required this.expanded,
    required this.location,
    required this.playlists,
    this.backdropOpacity,
    this.bottomPadding = 0,
    required this.onToggle,
    required this.onNavigate,
    required this.onCreatePlaylist,
    required this.onImportOnlinePlaylist,
    this.onImportLxPlaylist,
    this.lxImportLabel = '洛雪导入',
    this.onExportLxPlaylist,
    required this.onUpdatePlaylist,
    this.updatingPlaylistIds = const <String>{},
    required this.onRenamePlaylist,
    required this.onDeletePlaylist,
    this.onReorderPlaylists,
  });

  final GlobalKey<prism.NavigationSidebarState>? sidebarKey;
  final String? toggleShortcut;
  final double topHeaderHeight;
  final Widget? topHeaderLeading;
  final bool expanded;
  final String location;
  final List<LocalPlaylist> playlists;
  final double? backdropOpacity;
  final double bottomPadding;

  /// Non-null when the window is wide enough to widen the sidebar in place;
  /// null on compact windows so [prism.NavigationSidebar] opens its elevated
  /// overlay pane instead.
  final VoidCallback? onToggle;
  final ValueChanged<String> onNavigate;
  final VoidCallback onCreatePlaylist;
  final VoidCallback onImportOnlinePlaylist;
  final VoidCallback? onImportLxPlaylist;
  final String lxImportLabel;
  final ValueChanged<LocalPlaylist>? onExportLxPlaylist;
  final ValueChanged<LocalPlaylist> onUpdatePlaylist;
  final Set<String> updatingPlaylistIds;
  final ValueChanged<LocalPlaylist> onRenamePlaylist;
  final ValueChanged<LocalPlaylist> onDeletePlaylist;
  final void Function(int oldIndex, int newIndex)? onReorderPlaylists;

  void _handleSelected(BuildContext context, String? path) {
    if (path == null) return;
    final focusNode = FocusManager.instance.primaryFocus;
    final focusContext = focusNode?.context;
    final preserveNavigationFocus =
        focusContext
            ?.findAncestorWidgetOfExactType<prism.NavigationSidebar>() !=
        null;
    onNavigate(path);
    if (!preserveNavigationFocus || focusNode == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (focusNode.context != null && focusNode.canRequestFocus) {
        focusNode.requestFocus();
      }
    });
  }

  void _openCreatePlaylistMenu(BuildContext itemContext) {
    final box = itemContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final globalPosition = box.localToGlobal(Offset(box.size.width + 4, 0));
    unawaited(
      prism.showContextMenu(
        context: itemContext,
        globalPosition: globalPosition,
        useRootNavigator: true,
        items: [
          prism.PopupMenuItem(
            label: '新建空歌单',
            glyph: prism_glyphs.AppGlyphs.add,
            executeImmediately: true,
            onPressed: () {
              sidebarKey?.currentState?.closeOverlay();
              onCreatePlaylist();
            },
          ),
          prism.PopupMenuItem(
            label: '在线导入',
            glyph: prism_glyphs.AppGlyphs.cloudDownload,
            executeImmediately: true,
            onPressed: () {
              sidebarKey?.currentState?.closeOverlay();
              onImportOnlinePlaylist();
            },
          ),
          prism.PopupMenuItem(
            label: lxImportLabel,
            glyph: prism_glyphs.AppGlyphs.upload,
            executeImmediately: true,
            onPressed: onImportLxPlaylist == null
                ? null
                : () {
                    sidebarKey?.currentState?.closeOverlay();
                    onImportLxPlaylist!();
                  },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chrome = prism.Theme.of(context).colorScheme.chromeSurface;
    final (:entries, :playlistStartIndex) = _buildEntries();
    final selectedIndex = entries.indexWhere((entry) => entry.selected);

    final suffix = toggleShortcut == null ? '' : ' ($toggleShortcut)';
    final navigation = prism.NavigationSidebar(
      key: sidebarKey,
      destinations: [for (final entry in entries) entry.destination],
      selectedIndex: selectedIndex,
      expanded: expanded,
      bottomPadding: bottomPadding,
      expandTooltip: '展开侧栏$suffix',
      collapseTooltip: '收起侧栏$suffix',
      reorderableStartIndex: playlists.isNotEmpty ? playlistStartIndex : null,
      pinLeadingSection: true,
      onReorder: onReorderPlaylists,
      onSelected: (index) => _handleSelected(context, entries[index].path),
      onToggle: onToggle,
    );

    final Widget content = topHeaderHeight > 0
        ? Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: topHeaderHeight),
                  Expanded(child: navigation),
                ],
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: topHeaderHeight,
                child: _SidebarWindowDragHeader(leading: topHeaderLeading),
              ),
            ],
          )
        : navigation;

    return prism.Surface(
      color: backdropOpacity != null
          ? chrome.withValues(alpha: backdropOpacity!)
          : chrome,
      shape: BorderDirectional(end: prism.Divider.createBorderSide(context)),
      child: MediaQuery.removePadding(
        context: context,
        removeRight: true,
        child: content,
      ),
    );
  }

  ({List<_SidebarEntry> entries, int playlistStartIndex}) _buildEntries() {
    final entries = <_SidebarEntry>[
      _SidebarEntry(
        path: '/songs',
        selected: isSongsLibraryLocation(location),
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.sidebarSongs,
          label: '歌曲',
        ),
      ),
      _SidebarEntry(
        path: '/discover',
        selected: location == '/discover' || location.startsWith('/discover/'),
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.sidebarDiscover,
          label: '发现',
        ),
      ),
      _SidebarEntry(
        path: '/search',
        selected: location == '/search' || location == '/',
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.navSearch,
          label: '搜索',
        ),
      ),
      _SidebarEntry(
        path: '/downloads',
        selected: location == '/downloads',
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.navDownloads,
          label: '下载管理',
        ),
      ),
      _SidebarEntry(
        path: '/history',
        selected: location == '/history',
        destination: const prism.SidebarDestination(
          glyph: prism_glyphs.AppGlyphs.clock,
          label: '播放历史',
        ),
      ),
      _SidebarEntry(
        path: '/settings',
        selected: location == '/settings' || location.startsWith('/settings/'),
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.navSettings,
          label: '设置',
          dividerBefore: true,
        ),
      ),
      _SidebarEntry(
        path: null,
        selected: false,
        destination: prism.SidebarDestination(
          key: const ValueKey('desktop-sidebar-create-playlist'),
          glyph: MusicActionGlyphs.navCreatePlaylist,
          label: '新建歌单',
          dividerBefore: true,
          onTap: _openCreatePlaylistMenu,
        ),
      ),
    ];

    final playlistStartIndex = entries.length;
    for (var i = 0; i < playlists.length; i++) {
      final playlist = playlists[i];
      final path = '/playlists/${playlist.id}';
      final updating = updatingPlaylistIds.contains(playlist.id);
      entries.add(
        _SidebarEntry(
          path: path,
          selected: location == path,
          destination: prism.SidebarDestination(
            key: ValueKey('desktop-sidebar-dest-playlist-${playlist.id}'),
            leading: _SidebarPlaylistThumbnail(
              playlist: playlist,
              updating: updating,
            ),
            label: playlist.name,
            dividerBefore: i == 0,
            itemWrapper: (_, child) => prism.ContextMenuArea(
              key: ValueKey('desktop-sidebar-playlist-${playlist.id}'),
              useRootNavigator: true,
              itemsBuilder: (_) => [
                if (playlist.isOnlineImport)
                  prism.PopupMenuItem(
                    label: updating
                        ? '正在更新'
                        : playlist.isOnlineLeaderboard
                        ? '更新榜单'
                        : '更新歌单',
                    glyph: prism_glyphs.AppGlyphs.refresh,
                    executeImmediately: true,
                    onPressed: updating
                        ? null
                        : () => onUpdatePlaylist(playlist),
                  ),
                prism.PopupMenuItem(
                  label: '重命名',
                  glyph: prism_glyphs.AppGlyphs.edit,
                  executeImmediately: true,
                  onPressed: () => onRenamePlaylist(playlist),
                ),
                if (onExportLxPlaylist != null)
                  prism.PopupMenuItem(
                    label: '导出',
                    glyph: prism_glyphs.AppGlyphs.export,
                    executeImmediately: true,
                    onPressed: () => onExportLxPlaylist!(playlist),
                  ),
                prism.PopupMenuItem(
                  label: '删除',
                  glyph: MusicActionGlyphs.trash,
                  executeImmediately: true,
                  onPressed: () => onDeletePlaylist(playlist),
                  danger: true,
                ),
              ],
              child: child,
            ),
          ),
        ),
      );
    }

    return (entries: entries, playlistStartIndex: playlistStartIndex);
  }
}

class _SidebarPlaylistThumbnail extends StatelessWidget {
  const _SidebarPlaylistThumbnail({
    required this.playlist,
    this.updating = false,
  });

  final LocalPlaylist playlist;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: 24,
      height: 24,
      color: scheme.secondaryContainer,
      alignment: Alignment.center,
      child: Icon(
        playlist.isOnlineImport
            ? Icons.cloud_done_outlined
            : Icons.music_note_rounded,
        size: 14,
        color: scheme.onSecondaryContainer,
      ),
    );
    const thumbnailRadius = CoverRadius.desktopCompact;
    final cover = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(thumbnailRadius),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: 0.08),
          width: 0.75,
        ),
      ),
      child: PlaylistCover(
        playlist: playlist,
        size: 24,
        radius: thumbnailRadius,
        placeholder: placeholder,
      ),
    );
    if (!updating) return cover;
    return Stack(
      alignment: Alignment.center,
      children: [
        cover,
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(thumbnailRadius),
          ),
          alignment: Alignment.center,
          child: SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: scheme.primary,
            ),
          ),
        ),
      ],
    );
  }
}

class _SidebarWindowDragHeader extends StatelessWidget {
  const _SidebarWindowDragHeader({this.leading});

  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('desktop-sidebar-drag-header'),
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => unawaited(DesktopWindowService.startDragging()),
      onDoubleTap: () => unawaited(DesktopWindowService.maximizeOrRestore()),
      child: Align(
        alignment: Alignment.centerLeft,
        child: leading == null
            ? const SizedBox.expand()
            : Padding(padding: const EdgeInsets.only(left: 14), child: leading),
      ),
    );
  }
}

class _SidebarEntry {
  const _SidebarEntry({
    required this.path,
    required this.selected,
    required this.destination,
  });

  final String? path;
  final bool selected;
  final prism.SidebarDestination destination;
}
