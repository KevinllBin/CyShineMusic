import 'package:flutter/material.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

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
/// playlist cover thumbnails, drag-to-reorder playlists, and right-click
/// context menus.
class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    this.sidebarKey,
    required this.expanded,
    required this.location,
    required this.playlists,
    this.backdropOpacity,
    this.bottomPadding = 0,
    required this.onToggle,
    required this.onNavigate,
    required this.onRenamePlaylist,
    required this.onDeletePlaylist,
    this.onReorderPlaylists,
  });

  final GlobalKey<prism.NavigationSidebarState>? sidebarKey;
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
  final ValueChanged<LocalPlaylist> onRenamePlaylist;
  final ValueChanged<LocalPlaylist> onDeletePlaylist;
  final void Function(int oldIndex, int newIndex)? onReorderPlaylists;

  void _handleSelected(BuildContext context, String path) {
    final focusNode = FocusManager.instance.primaryFocus;
    final focusContext = focusNode?.context;
    final preserveNavigationFocus =
        focusContext?.findAncestorWidgetOfExactType<prism.NavigationSidebar>() !=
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

  @override
  Widget build(BuildContext context) {
    final chrome = prism.Theme.of(context).colorScheme.chromeSurface;
    final (:entries, :playlistStartIndex) = _buildEntries();
    final selectedIndex = entries.indexWhere((entry) => entry.selected);

    return prism.Surface(
      color: backdropOpacity != null
          ? chrome.withValues(alpha: backdropOpacity!)
          : chrome,
      shape: BorderDirectional(end: prism.Divider.createBorderSide(context)),
      child: MediaQuery.removePadding(
        context: context,
        removeRight: true,
        child: prism.NavigationSidebar(
          key: sidebarKey,
          destinations: [for (final entry in entries) entry.destination],
          selectedIndex: selectedIndex,
          expanded: expanded,
          bottomPadding: bottomPadding,
          expandTooltip: '展开侧栏 (Ctrl+B)',
          collapseTooltip: '收起侧栏 (Ctrl+B)',
          reorderableStartIndex: playlists.isNotEmpty
              ? playlistStartIndex
              : null,
          onReorder: onReorderPlaylists,
          onSelected: (index) => _handleSelected(context, entries[index].path),
          onToggle: onToggle,
        ),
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
        selected:
            location == '/discover' || location.startsWith('/discover/'),
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.sidebarDiscover,
          label: '发现',
        ),
      ),
      _SidebarEntry(
        path: '/search',
        selected: location == '/search' || location == '/',
        destination: const prism.SidebarDestination(
          glyph: prism_glyphs.AppGlyphs.search,
          label: '搜索',
        ),
      ),
      _SidebarEntry(
        path: '/downloads',
        selected: location == '/downloads',
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.download,
          label: '下载管理',
        ),
      ),
      _SidebarEntry(
        path: '/playlists',
        selected: location == '/playlists',
        destination: const prism.SidebarDestination(
          glyph: MusicActionGlyphs.sidebarPlaylists,
          label: '歌单管理',
        ),
      ),
      _SidebarEntry(
        path: '/settings',
        selected:
            location == '/settings' || location.startsWith('/settings/'),
        destination: const prism.SidebarDestination(
          glyph: prism_glyphs.AppGlyphs.settings,
          label: '设置',
          dividerBefore: true,
        ),
      ),
    ];

    final playlistStartIndex = entries.length;
    for (var i = 0; i < playlists.length; i++) {
      final playlist = playlists[i];
      final path = '/playlists/${playlist.id}';
      entries.add(
        _SidebarEntry(
          path: path,
          selected: location == path,
          destination: prism.SidebarDestination(
            key: ValueKey('desktop-sidebar-dest-playlist-${playlist.id}'),
            leading: _SidebarPlaylistThumbnail(playlist: playlist),
            label: playlist.name,
            dividerBefore: i == 0,
            itemWrapper: (_, child) => prism.ContextMenuArea(
              key: ValueKey('desktop-sidebar-playlist-${playlist.id}'),
              useRootNavigator: true,
              itemsBuilder: (_) => [
                prism.PopupMenuItem(
                  label: '重命名',
                  glyph: prism_glyphs.AppGlyphs.edit,
                  executeImmediately: true,
                  onPressed: () => onRenamePlaylist(playlist),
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
  const _SidebarPlaylistThumbnail({required this.playlist});

  final LocalPlaylist playlist;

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
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: 0.08),
          width: 0.75,
        ),
      ),
      child: PlaylistCover(
        playlist: playlist,
        size: 24,
        radius: 6,
        placeholder: placeholder,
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

  final String path;
  final bool selected;
  final prism.SidebarDestination destination;
}
