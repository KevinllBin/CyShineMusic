import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/models/enums.dart';
import '../../core/ui/animated_empty_state.dart';
import '../../core/ui/app_scrollbar.dart';
import '../../core/ui/app_toast.dart';
import '../player/player_controller.dart';
import '../playlists/playlist_browser_sheet.dart';
import '../playlists/playlist_store.dart';
import '../shell/shell_bottom_area.dart';
import 'playback_history_store.dart';
import 'widgets/desktop_history_song_table.dart';
import 'widgets/history_collection_view.dart';
import 'widgets/history_headers.dart';
import 'widgets/history_helpers.dart';
import 'widgets/history_song_list.dart';

bool get _isDesktopHistory =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

class PlaybackHistoryPage extends ConsumerStatefulWidget {
  const PlaybackHistoryPage({super.key});

  @override
  ConsumerState<PlaybackHistoryPage> createState() =>
      _PlaybackHistoryPageState();
}

class _PlaybackHistoryPageState extends ConsumerState<PlaybackHistoryPage> {
  final _mobileScrollController = ScrollController();
  final _desktopSongScrollController = ScrollController();
  final _desktopCollectionScrollController = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  HistoryTab _tab = HistoryTab.songs;
  PlaybackHistoryType? _selectedCollectionType;
  bool _searching = false;
  String _query = '';

  @override
  void dispose() {
    _mobileScrollController.dispose();
    _desktopSongScrollController.dispose();
    _desktopCollectionScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openSearch() {
    if (_searching) return;
    setState(() => _searching = true);
  }

  void _closeSearch() {
    if (!_searching) return;
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  void _clearFilters() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searching = false;
      _query = '';
      _selectedCollectionType = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(playbackHistoryProvider);
    final playingInfo = ref.watch(
      playerControllerProvider.select(
        (s) => (trackId: s.track?.id, filePath: s.track?.localPath),
      ),
    );
    final allSongs = history
        .where((entry) => entry.type == PlaybackHistoryType.song)
        .toList(growable: false);
    final allCollections = history
        .where((entry) => entry.type != PlaybackHistoryType.song)
        .toList(growable: false);

    final lowerQuery = _query.trim().toLowerCase();
    final visibleSongs = lowerQuery.isEmpty
        ? allSongs
        : allSongs
              .where((entry) => matchesHistoryQuery(entry, lowerQuery))
              .toList(growable: false);
    final selectedType = _selectedCollectionType;
    final visibleCollections = allCollections
        .where((entry) {
          if (selectedType != null && entry.type != selectedType) return false;
          return matchesHistoryQuery(entry, lowerQuery);
        })
        .toList(growable: false);

    final playableSongs = visibleSongs
        .where(isHistorySongPlayable)
        .toList(growable: false);

    if (_isDesktopHistory) {
      return _buildDesktop(
        context,
        history: history,
        allSongs: allSongs,
        allCollections: allCollections,
        visibleSongs: visibleSongs,
        visibleCollections: visibleCollections,
        playableSongs: playableSongs,
        playingTrackId: playingInfo.trackId,
        playingFilePath: playingInfo.filePath,
      );
    }

    return _buildMobile(
      context,
      history: history,
      allSongs: allSongs,
      allCollections: allCollections,
      visibleSongs: visibleSongs,
      visibleCollections: visibleCollections,
      playableSongs: playableSongs,
      playingTrackId: playingInfo.trackId,
      playingFilePath: playingInfo.filePath,
    );
  }

  Widget _buildMobile(
    BuildContext context, {
    required List<PlaybackHistoryEntry> history,
    required List<PlaybackHistoryEntry> allSongs,
    required List<PlaybackHistoryEntry> allCollections,
    required List<PlaybackHistoryEntry> visibleSongs,
    required List<PlaybackHistoryEntry> visibleCollections,
    required List<PlaybackHistoryEntry> playableSongs,
    required String? playingTrackId,
    required String? playingFilePath,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final topInset =
        MediaQuery.paddingOf(context).top + prism.pageToolbarHeight;
    final currentEntries = _tab == HistoryTab.songs
        ? visibleSongs
        : visibleCollections;
    final groups = groupHistoryByDate(currentEntries);
    final isFiltered =
        _query.trim().isNotEmpty ||
        (_tab == HistoryTab.collections && _selectedCollectionType != null);
    final bottomPadding = ShellBottomArea.contentPadding(context, 116);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: prism.FloatingHeaderBody(
        backgroundColor: scheme.surface,
        header: HistoryMobileHeader(
          hasHistory: history.isNotEmpty,
          searching: _searching,
          searchController: _searchController,
          searchFocusNode: _searchFocusNode,
          onClear: () => unawaited(_confirmClear()),
          onOpenSearch: _openSearch,
          onCloseSearch: _closeSearch,
          onSearchChanged: (value) => setState(() => _query = value),
        ),
        body: AppScrollbar(
          controller: _mobileScrollController,
          child: CustomScrollView(
            controller: _mobileScrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: topInset + 4)),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: prism.SegmentedControl<HistoryTab>(
                    key: const ValueKey('history-tab-switcher'),
                    segments: [
                      (HistoryTab.songs, '歌曲 ${allSongs.length}'),
                      (HistoryTab.collections, '内容 ${allCollections.length}'),
                    ],
                    value: _tab,
                    onChanged: (value) => setState(() => _tab = value),
                  ),
                ),
              ),
              if (_tab == HistoryTab.songs && visibleSongs.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Text(
                          '共 ${visibleSongs.length} 首歌曲',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        FilledButton.tonalIcon(
                          key: const ValueKey('history-play-all-button'),
                          onPressed: playableSongs.isEmpty
                              ? null
                              : () => unawaited(_playAll(playableSongs)),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            textStyle: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: const Text('播放全部'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_tab == HistoryTab.collections &&
                  (allCollections.isNotEmpty ||
                      _selectedCollectionType != null))
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 4),
                    child: HistoryCollectionTypeFilter(
                      selectedType: _selectedCollectionType,
                      collections: allCollections,
                      onSelected: (type) =>
                          setState(() => _selectedCollectionType = type),
                    ),
                  ),
                ),
              if (groups.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyState(
                    isFiltered: isFiltered,
                    bottomPadding: bottomPadding,
                  ),
                )
              else if (_tab == HistoryTab.songs)
                ...buildMobileHistorySongSlivers(
                  groups: groups,
                  playingTrackId: playingTrackId,
                  playingFilePath: playingFilePath,
                  onPlay: (entry) => unawaited(_playSong(entry, visibleSongs)),
                  onAddNext: (entry) => unawaited(_addNext(entry)),
                  onAddToPlaylist: (entry) => unawaited(_addToPlaylist(entry)),
                  onRemove: (entry) => unawaited(_removeEntry(entry)),
                )
              else
                ...buildMobileHistoryCollectionSlivers(
                  groups: groups,
                  onOpen: (entry) => unawaited(_openCollection(entry)),
                  onRemove: (entry) => unawaited(_removeEntry(entry)),
                ),
              SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktop(
    BuildContext context, {
    required List<PlaybackHistoryEntry> history,
    required List<PlaybackHistoryEntry> allSongs,
    required List<PlaybackHistoryEntry> allCollections,
    required List<PlaybackHistoryEntry> visibleSongs,
    required List<PlaybackHistoryEntry> visibleCollections,
    required List<PlaybackHistoryEntry> playableSongs,
    required String? playingTrackId,
    required String? playingFilePath,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final currentEntries = _tab == HistoryTab.songs
        ? visibleSongs
        : visibleCollections;
    final groups = groupHistoryByDate(currentEntries);
    final isFiltered =
        _query.trim().isNotEmpty ||
        (_tab == HistoryTab.collections && _selectedCollectionType != null);
    final bottomPadding = ShellBottomArea.contentPadding(context, 128);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HistoryDesktopHeader(
            tab: _tab,
            songCount: allSongs.length,
            collectionCount: allCollections.length,
            collections: allCollections,
            selectedCollectionType: _selectedCollectionType,
            hasHistory: history.isNotEmpty,
            showPlayAll: _tab == HistoryTab.songs && visibleSongs.isNotEmpty,
            canPlayAll: playableSongs.isNotEmpty,
            searchController: _searchController,
            searchFocusNode: _searchFocusNode,
            onSearchChanged: (value) => setState(() => _query = value),
            onTabChanged: (value) => setState(() => _tab = value),
            onCollectionTypeSelected: (type) =>
                setState(() => _selectedCollectionType = type),
            onPlayAll: () => unawaited(_playAll(playableSongs)),
            onClear: () => unawaited(_confirmClear()),
          ),
          Expanded(
            child: groups.isEmpty
                ? _buildEmptyState(
                    isFiltered: isFiltered,
                    bottomPadding: bottomPadding,
                  )
                : _tab == HistoryTab.songs
                ? DesktopHistorySongTable(
                    groups: groups,
                    scrollController: _desktopSongScrollController,
                    playingTrackId: playingTrackId,
                    playingFilePath: playingFilePath,
                    bottomPadding: bottomPadding,
                    onPlay: (entry) =>
                        unawaited(_playSong(entry, visibleSongs)),
                    onAddNext: (entry) => unawaited(_addNext(entry)),
                    onAddToPlaylist: (entry) =>
                        unawaited(_addToPlaylist(entry)),
                    onRemove: (entry) => unawaited(_removeEntry(entry)),
                  )
                : prism.Scrollbar(
                    controller: _desktopCollectionScrollController,
                    child: CustomScrollView(
                      key: const ValueKey('desktop-history-collection-grid'),
                      controller: _desktopCollectionScrollController,
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: ClampingScrollPhysics(),
                      ),
                      slivers: [
                        ...buildDesktopHistoryCollectionSlivers(
                          context: context,
                          groups: groups,
                          onOpen: (entry) => unawaited(_openCollection(entry)),
                          onRemove: (entry) => unawaited(_removeEntry(entry)),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(height: bottomPadding),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required bool isFiltered,
    required double bottomPadding,
  }) {
    if (isFiltered) {
      return Center(
        child: AnimatedEmptyState(
          kind: EmptyStateKind.history,
          title: '没有匹配的播放记录',
          message: '换个关键词或筛选条件试试',
          actionLabel: '清除筛选',
          onAction: _clearFilters,
          bottomPadding: bottomPadding,
        ),
      );
    }
    return Center(
      child: AnimatedEmptyState(
        kind: EmptyStateKind.history,
        title: _tab == HistoryTab.songs ? '还没有听过歌曲' : '还没有浏览过内容',
        message: _tab == HistoryTab.songs
            ? '播放过的单曲会按时间自动整理在这里'
            : '播放过的专辑、歌单、榜单和歌手会显示在这里',
        bottomPadding: bottomPadding,
      ),
    );
  }

  Future<void> _playSong(
    PlaybackHistoryEntry entry,
    List<PlaybackHistoryEntry> contextEntries,
  ) async {
    if (!isHistorySongPlayable(entry)) {
      showAppToast(context, '这首歌曲暂时无法播放', type: AppToastType.warning);
      return;
    }
    final queue = [
      for (final candidate in contextEntries)
        if (isHistorySongPlayable(candidate))
          historyEntryToDownloadEntry(candidate),
    ];
    final target = historyEntryToDownloadEntry(entry);
    await ref
        .read(playerControllerProvider.notifier)
        .playFromHistoryQueue(target, queue.isEmpty ? [target] : queue);
  }

  Future<void> _playAll(List<PlaybackHistoryEntry> playableSongs) async {
    if (playableSongs.isEmpty) return;
    final queue = [
      for (final entry in playableSongs) historyEntryToDownloadEntry(entry),
    ];
    await ref
        .read(playerControllerProvider.notifier)
        .playFromHistoryQueue(queue.first, queue);
  }

  Future<void> _addNext(PlaybackHistoryEntry entry) async {
    if (!isHistorySongPlayable(entry)) {
      showAppToast(context, '这首歌曲暂时无法播放', type: AppToastType.warning);
      return;
    }
    await ref
        .read(playerControllerProvider.notifier)
        .enqueueNext(historyEntryToDownloadEntry(entry));
    if (mounted) {
      showAppToast(context, '已添加到下一首播放', type: AppToastType.success);
    }
  }

  Future<void> _addToPlaylist(PlaybackHistoryEntry entry) async {
    final destination = await showPlaylistBrowserSheet(
      context,
      mode: PlaylistBrowserMode.addSongs,
    );
    if (!mounted || destination == null) return;
    const prefix = '/playlists/';
    if (!destination.startsWith(prefix)) return;
    final playlistId = destination.substring(prefix.length);
    final added = await ref
        .read(localPlaylistsProvider.notifier)
        .addTrack(playlistId, historyEntryToDownloadEntry(entry));
    if (!mounted) return;
    showAppToast(
      context,
      added == 0 ? '歌曲已在歌单中' : '已添加到歌单',
      type: added == 0 ? AppToastType.info : AppToastType.success,
    );
  }

  Future<void> _openCollection(PlaybackHistoryEntry entry) async {
    final route = entry.route;
    if (route == null || route.isEmpty) return;
    if (entry.source == MusicSource.all &&
        entry.type == PlaybackHistoryType.playlist) {
      final exists = ref
          .read(localPlaylistsProvider)
          .any((playlist) => playlist.id == entry.itemId);
      if (!exists) {
        showAppToast(context, '这个歌单已不存在', type: AppToastType.warning);
        return;
      }
    }
    await context.push(route);
  }

  Future<void> _removeEntry(PlaybackHistoryEntry entry) async {
    await ref.read(playbackHistoryProvider.notifier).remove(entry.id);
  }

  Future<void> _confirmClear() async {
    final count = ref.read(playbackHistoryProvider).length;
    if (count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_sweep_outlined),
        title: const Text('清空播放历史？'),
        content: Text('将清空全部 $count 条歌曲及专辑、歌单、榜单和歌手的播放记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(playbackHistoryProvider.notifier).clear();
    if (mounted) {
      showAppToast(context, '播放历史已清空', type: AppToastType.success);
    }
  }
}
