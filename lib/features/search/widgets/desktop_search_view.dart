import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/api/music_api.dart';
import '../../../core/debug/debug_paint_guard.dart';
import '../../../core/models/catalog_result.dart';
import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/models/search_category.dart';
import '../../../core/services/local_audio_source.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/expressive_loading_status.dart';
import '../../../core/ui/music_action_glyphs.dart';
import '../../discovery/widgets/online_collection_batch_bar.dart';
import '../../downloads/download_history_entry.dart';
import '../../music_sources/music_source_action_guard.dart';
import '../../player/player_controller.dart';
import '../../playlists/playlist_models.dart';
import '../../playlists/widgets/add_music_to_playlist.dart';
import '../../playlists/widgets/playlist_submenu_items.dart';
import '../../shell/shell_bottom_area.dart';
import '../../songs/local_song_scan_cache.dart';
import '../../songs/scanned_song_file.dart';
import '../../songs/song_search.dart';
import '../search_controller.dart';
import '../search_history_store.dart';
import '../search_toolbar_state.dart';
import 'desktop_search_catalog_grid.dart';
import 'desktop_search_header.dart';
import 'desktop_search_landing.dart';
import 'desktop_search_overview.dart';
import 'desktop_search_song_table.dart';
import 'desktop_search_suggestion_popover.dart';
import 'quality_picker_sheet.dart';

/// Complete Windows / desktop Search workspace designed for widescreen aspect
/// ratios and native PrismUI surface hierarchy.
class DesktopSearchView extends ConsumerStatefulWidget {
  const DesktopSearchView({super.key});

  @override
  ConsumerState<DesktopSearchView> createState() => _DesktopSearchViewState();
}

class _DesktopSearchViewState extends ConsumerState<DesktopSearchView> {
  late final TextEditingController _queryController;
  late final FocusNode _searchFocusNode;
  late final ScrollController _scrollController;
  late final LocalSongScanCache _scanCache;

  final OverlayPortalController _popoverController = OverlayPortalController();

  Timer? _tipDebounce;
  Object? _activeTipRequest;
  List<String> _onlineTips = const <String>[];
  bool _loadingTips = false;
  bool _popoverOpen = false;
  int _highlightedIndex = -1;

  List<DownloadHistoryEntry> _localSongs = const <DownloadHistoryEntry>[];
  LocalSongScanSnapshot? _lastSnapshot;

  bool _batchMode = false;
  bool _batchBusy = false;
  final Set<String> _selectedSongKeys = <String>{};

  int _lastHandledFocusTick = 0;
  bool _pendingFocusWhenVisible = false;
  AppToastHandle? _searchErrorToast;

  @override
  void initState() {
    super.initState();
    final initialKeyword = ref.read(searchControllerProvider).keyword;
    _queryController = TextEditingController(text: initialKeyword);
    _searchFocusNode = FocusNode(debugLabel: 'desktop-search-input')
      ..addListener(_handleFocusChanged);
    _scrollController = ScrollController(keepScrollOffset: false);
    _scanCache = ref.read(localSongScanCacheProvider);
    _syncLocalSongs();
    _scanCache.addListener(_syncLocalSongs);

    final focusTick = ref.read(desktopSearchFocusTickProvider);
    if (focusTick > 0) {
      _lastHandledFocusTick = focusTick;
      _pendingFocusWhenVisible = true;
      _scheduleFocusAndSelect();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pendingFocusWhenVisible && TickerMode.valuesOf(context).enabled) {
      _scheduleFocusAndSelect();
    }
  }

  @override
  void dispose() {
    _tipDebounce?.cancel();
    _activeTipRequest = null;
    _dismissSearchErrorToast();
    _scanCache.removeListener(_syncLocalSongs);
    _searchFocusNode
      ..removeListener(_handleFocusChanged)
      ..dispose();
    _queryController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncLocalSongs() {
    final snapshot = _scanCache.snapshot;
    if (identical(snapshot, _lastSnapshot)) return;
    _lastSnapshot = snapshot;
    if (snapshot == null || snapshot.files.isEmpty) {
      if (_localSongs.isNotEmpty && mounted) {
        setState(() => _localSongs = const <DownloadHistoryEntry>[]);
      }
      return;
    }
    final items =
        <DownloadHistoryEntry>[
          for (final raw in snapshot.files)
            _entryFromScanned(ScannedSongFile.fromSnapshot(raw)),
        ]..sort(
          (a, b) => (b.modifiedAt ?? b.createdAt).compareTo(
            a.modifiedAt ?? a.createdAt,
          ),
        );
    if (!mounted) {
      _localSongs = items;
      return;
    }
    setState(
      () => _localSongs = List<DownloadHistoryEntry>.unmodifiable(items),
    );
  }

  static DownloadHistoryEntry _entryFromScanned(ScannedSongFile file) {
    final tags = file.tags;
    String pick(String? preferred, String fallback) {
      final clean = preferred?.trim() ?? '';
      return clean.isNotEmpty ? clean : fallback;
    }

    return DownloadHistoryEntry(
      id: 'file:${file.identityPath}',
      musicId: file.identityPath,
      name: pick(tags?.title, file.title),
      singer: pick(tags?.artist, file.artist),
      albumName: pick(tags?.album, ''),
      sourceCode: MusicSource.all.code,
      qualityCode: file.effectiveQualityCode,
      status: DownloadHistoryStatus.completed,
      createdAt: file.createdAt,
      modifiedAt: file.modifiedAt,
      savedPath: file.path,
      sizeBytes: file.sizeBytes,
    );
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    final focused = _searchFocusNode.hasFocus;
    _setPopoverOpen(focused);
    if (focused) {
      final query = _queryController.text.trim();
      if (query.isNotEmpty && _onlineTips.isEmpty) {
        _scheduleTipFetch(query);
      }
    }
  }

  void _setPopoverOpen(bool open) {
    if (_popoverOpen == open) return;
    setState(() {
      _popoverOpen = open;
      _highlightedIndex = -1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_popoverOpen && !_popoverController.isShowing) {
        _popoverController.show();
      } else if (!_popoverOpen && _popoverController.isShowing) {
        _popoverController.hide();
      }
    });
  }

  void _scheduleFocusAndSelect() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !TickerMode.valuesOf(context).enabled) return;
      _pendingFocusWhenVisible = false;
      _searchFocusNode.requestFocus();
      _queryController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _queryController.text.length,
      );
      _setPopoverOpen(true);
    });
  }

  void _clearSuggestions() {
    _tipDebounce?.cancel();
    _activeTipRequest = null;
    _onlineTips = const <String>[];
    _loadingTips = false;
    _highlightedIndex = -1;
  }

  void _onQueryChanged(String value) {
    final trimmed = value.trim();
    setState(_clearSuggestions);

    if (trimmed.isEmpty) {
      if (ref.read(searchControllerProvider).isSearchActive) {
        if (_batchMode || _selectedSongKeys.isNotEmpty) {
          setState(() {
            _batchMode = false;
            _selectedSongKeys.clear();
          });
        }
        _dismissSearchErrorToast();
        ref
            .read(searchControllerProvider.notifier)
            .resetToDiscovery(preserveSource: true);
      }
      _setPopoverOpen(_searchFocusNode.hasFocus);
      return;
    }

    _setPopoverOpen(true);
    _scheduleTipFetch(trimmed);
  }

  void _scheduleTipFetch(String query) {
    _tipDebounce?.cancel();
    _tipDebounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(_fetchOnlineTips(query));
    });
  }

  Future<void> _fetchOnlineTips(String query) async {
    if (!mounted || query != _queryController.text.trim() || query.isEmpty) {
      return;
    }
    final request = Object();
    _activeTipRequest = request;
    setState(() => _loadingTips = true);
    try {
      final tips = await ref
          .read(musicApiProvider)
          .searchTip(
            keyword: query,
            source: _sourceForRequest(ref.read(searchControllerProvider)),
          );
      if (!mounted ||
          !identical(request, _activeTipRequest) ||
          query != _queryController.text.trim()) {
        return;
      }
      final seen = <String>{};
      final deduped = tips
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty && seen.add(t))
          .take(8)
          .toList(growable: false);
      setState(() {
        _onlineTips = deduped;
        _loadingTips = false;
      });
    } on DioException {
      if (mounted && identical(request, _activeTipRequest)) {
        setState(() => _loadingTips = false);
      }
    } catch (_) {
      if (mounted && identical(request, _activeTipRequest)) {
        setState(() => _loadingTips = false);
      }
    }
  }

  List<DesktopSearchSuggestionEntry> _currentSuggestions(
    List<String> history, {
    required bool isSearchActive,
  }) {
    final clean = _queryController.text.trim();
    if (clean.isEmpty) {
      // On the Landing screen, recent search chips are already displayed right
      // below the search bar; don't duplicate them inside a floating dropdown.
      if (!isSearchActive) return const <DesktopSearchSuggestionEntry>[];
      return [
        for (final kw in history.take(8))
          DesktopSearchSuggestionEntry.history(kw),
      ];
    }
    final lower = clean.toLowerCase();
    final entries = <DesktopSearchSuggestionEntry>[
      for (final kw in history)
        if (kw.toLowerCase().contains(lower))
          DesktopSearchSuggestionEntry.history(kw),
    ];
    final historyCap = entries.take(2).toList(growable: false);
    final localMatches = filterSongsByQuery(_localSongs, clean).take(3);
    final seenKeywords = <String>{
      for (final h in historyCap) h.keyword.toLowerCase(),
    };
    return <DesktopSearchSuggestionEntry>[
      ...historyCap,
      for (final song in localMatches)
        DesktopSearchSuggestionEntry.localSong(song),
      for (final tip in _onlineTips)
        if (seenKeywords.add(tip.toLowerCase()))
          DesktopSearchSuggestionEntry.onlineTip(tip),
    ];
  }

  KeyEventResult _handleFieldKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final history = ref.read(searchHistoryProvider);
    final entries = _currentSuggestions(
      history,
      isSearchActive: ref.read(searchControllerProvider).isSearchActive,
    );
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowDown) {
      if (entries.isEmpty) return KeyEventResult.ignored;
      _setPopoverOpen(true);
      setState(() {
        _highlightedIndex = (_highlightedIndex + 1) % entries.length;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (entries.isEmpty) return KeyEventResult.ignored;
      _setPopoverOpen(true);
      setState(() {
        _highlightedIndex = _highlightedIndex <= 0
            ? entries.length - 1
            : _highlightedIndex - 1;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && _popoverOpen && entries.isNotEmpty) {
      final pick = entries[_highlightedIndex.clamp(0, entries.length - 1)];
      _completeTip(pick.keyword);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        _popoverOpen &&
        _highlightedIndex >= 0 &&
        _highlightedIndex < entries.length) {
      _selectSuggestionEntry(entries[_highlightedIndex]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_popoverOpen) {
        _setPopoverOpen(false);
        return KeyEventResult.handled;
      }
      if (_batchMode) {
        _exitBatchMode();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _completeTip(String tip) {
    _searchFocusNode.requestFocus();
    _queryController.text = tip;
    _queryController.selection = TextSelection.collapsed(offset: tip.length);
    _onQueryChanged(tip);
  }

  void _selectSuggestionEntry(DesktopSearchSuggestionEntry entry) {
    if (entry.kind == DesktopSuggestionKind.localSong &&
        entry.localSong != null) {
      _setPopoverOpen(false);
      _searchFocusNode.unfocus();
      unawaited(_playLocalSong(entry.localSong!));
      return;
    }
    unawaited(_runSearch(keyword: entry.keyword));
  }

  Future<void> _runSearch({String? keyword}) async {
    DebugPaintGuard.disableNow();
    final query = (keyword ?? _queryController.text).trim();
    if (query.isEmpty) {
      showAppToast(context, '请输入关键词', type: AppToastType.warning);
      return;
    }
    _clearSuggestions();
    _queryController.text = query;
    _queryController.selection = TextSelection.collapsed(offset: query.length);
    _setPopoverOpen(false);
    _searchFocusNode.unfocus();

    if (_batchMode || _selectedSongKeys.isNotEmpty) {
      setState(() {
        _batchMode = false;
        _selectedSongKeys.clear();
      });
    }

    ref.read(searchHistoryProvider.notifier).add(query);
    final requestedSource = _sourceForRequest(
      ref.read(searchControllerProvider),
    );
    await ref
        .read(searchControllerProvider.notifier)
        .search(keyword: query, source: requestedSource, page: 1);
  }

  MusicSource _sourceForRequest(SearchState state) {
    final enabled = ref.read(effectiveSearchSourcesProvider);
    return state.source == MusicSource.all || !enabled.contains(state.source)
        ? MusicSource.all
        : state.source;
  }

  String _songKey(MusicInfo music) => '${music.source.code}:${music.id}';

  Future<void> _playOnlineMusic(MusicInfo music) async {
    final replaceQueue = ref.read(settingsProvider).replaceQueueOnSearchPlay;
    final results = List<MusicInfo>.of(
      ref.read(searchControllerProvider).response?.list ?? [music],
    );
    final available = await ensureOnlineMusicSourcesAvailable(context, [
      music.source,
    ]);
    if (!available || !mounted) return;
    final entry = PlaylistTrack.fromMusicInfo(
      music,
    ).toQueueEntry(playlistId: 'search');
    if (entry == null) return;
    final player = ref.read(playerControllerProvider.notifier);
    if (!replaceQueue) {
      await player.playSingleQueueEntry(entry);
      return;
    }
    final queue = [
      for (final item in results)
        ?PlaylistTrack.fromMusicInfo(item).toQueueEntry(playlistId: 'search'),
    ];
    await player.playFromPlaylistQueue(entry, queue.isEmpty ? [entry] : queue);
  }

  Future<void> _playNextOnlineMusic(MusicInfo music) async {
    final entry = PlaylistTrack.fromMusicInfo(
      music,
    ).toQueueEntry(playlistId: 'search');
    if (entry == null) return;
    final available = await ensureQueueEntryMusicSourceAvailable(
      context,
      entry,
    );
    if (!available || !mounted) return;
    await ref.read(playerControllerProvider.notifier).enqueueNext(entry);
    if (!mounted) return;
    showAppToast(context, '已添加到下一首播放', type: AppToastType.success);
  }

  Future<void> _playLocalSong(DownloadHistoryEntry entry) async {
    final path = entry.savedPath;
    if (path == null || path.isEmpty || !isLocalAudioSourceAvailable(path)) {
      showAppToast(context, '本地音频文件不存在或已被移除', type: AppToastType.warning);
      return;
    }
    await ref
        .read(playerControllerProvider.notifier)
        .playSingleQueueEntry(entry);
  }

  void _toggleBatchMode() {
    if (_batchBusy) return;
    setState(() {
      _batchMode = !_batchMode;
      _selectedSongKeys.clear();
    });
  }

  void _exitBatchMode() {
    if (_batchBusy || !_batchMode) return;
    setState(() {
      _batchMode = false;
      _selectedSongKeys.clear();
    });
  }

  void _toggleSelectSong(MusicInfo song) {
    if (_batchBusy) return;
    final key = _songKey(song);
    setState(() {
      if (!_selectedSongKeys.add(key)) _selectedSongKeys.remove(key);
    });
  }

  void _toggleSelectAllSongs(List<MusicInfo> songs) {
    if (_batchBusy || songs.isEmpty) return;
    final allKeys = songs.map(_songKey).toSet();
    final allSelected = allKeys.every(_selectedSongKeys.contains);
    setState(() {
      _selectedSongKeys.clear();
      if (!allSelected) _selectedSongKeys.addAll(allKeys);
    });
  }

  List<MusicInfo> _selectedMusicsFrom(List<MusicInfo> songs) => [
    for (final song in songs)
      if (_selectedSongKeys.contains(_songKey(song))) song,
  ];

  Future<void> _runBatchAction(
    List<MusicInfo> songs,
    Future<bool> Function(List<MusicInfo> selected) action,
  ) async {
    if (_batchBusy) return;
    final selected = _selectedMusicsFrom(songs);
    if (selected.isEmpty) return;
    setState(() => _batchBusy = true);
    var finished = false;
    try {
      finished = await action(selected);
    } catch (error) {
      if (mounted) {
        showAppToast(context, '批量操作失败：$error', type: AppToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _batchBusy = false;
          if (finished) {
            _batchMode = false;
            _selectedSongKeys.clear();
          }
        });
      }
    }
  }

  Future<bool> _playSelectedBatch(List<MusicInfo> selected) async {
    if (selected.isEmpty) return false;
    final available = await ensureOnlineMusicSourcesAvailable(
      context,
      selected.map((m) => m.source),
    );
    if (!available || !mounted) return false;
    final queue = [
      for (final song in selected)
        ?PlaylistTrack.fromMusicInfo(song).toQueueEntry(playlistId: 'search'),
    ];
    if (queue.isEmpty) return false;
    await ref
        .read(playerControllerProvider.notifier)
        .playFromPlaylistQueue(queue.first, queue);
    return true;
  }

  String? _watchPlayingTrackId() {
    try {
      return ref.watch(playerControllerProvider.select((s) => s.track?.id));
    } on Object {
      return null;
    }
  }

  void _handleSearchStateChanged(SearchState? previous, SearchState next) {
    if (!mounted) return;
    if (previous != null && previous.source != next.source) {
      _clearSuggestions();
    }
    if (next.keyword != _queryController.text && !_searchFocusNode.hasFocus) {
      _queryController.text = next.keyword;
    }
    if (previous != null &&
        (previous.category != next.category ||
            previous.source != next.source ||
            previous.keyword != next.keyword)) {
      if (previous.category == SearchCategory.songs &&
          next.category != SearchCategory.songs &&
          _batchMode) {
        setState(() {
          _batchMode = false;
          _selectedSongKeys.clear();
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      });
    }
    if (next.error != null && next.error != previous?.error) {
      _dismissSearchErrorToast();
      _searchErrorToast = showAppToast(
        context,
        next.error!,
        type: AppToastType.error,
      );
    } else if (next.error == null && previous?.error != null) {
      _dismissSearchErrorToast();
    }
  }

  void _dismissSearchErrorToast() {
    final toast = _searchErrorToast;
    _searchErrorToast = null;
    dismissAppToast(toast, showRemoveAnimation: false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(searchControllerProvider);
    final history = ref.watch(searchHistoryProvider);
    final playingTrackId = _watchPlayingTrackId();

    ref.listen<SearchState>(
      searchControllerProvider,
      _handleSearchStateChanged,
    );
    ref.listen<Set<MusicSource>>(effectiveSearchSourcesProvider, (_, _) {
      _clearSuggestions();
    });
    ref.listen<int>(desktopSearchFocusTickProvider, (_, next) {
      if (next != _lastHandledFocusTick) {
        _lastHandledFocusTick = next;
        _pendingFocusWhenVisible = true;
        _scheduleFocusAndSelect();
      }
    });

    final songs = state.response?.list ?? const <MusicInfo>[];
    final songKeys = songs.map(_songKey).toSet();
    final selectedCount = songKeys.where(_selectedSongKeys.contains).length;
    final allSelected = songs.isNotEmpty && selectedCount == songs.length;
    final suggestions = _popoverOpen
        ? _currentSuggestions(history, isSearchActive: state.isSearchActive)
        : const <DesktopSearchSuggestionEntry>[];

    return Scaffold(
      body: RepaintBoundary(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DesktopSearchHeader(
              controller: _queryController,
              focusNode: _searchFocusNode,
              popoverController: _popoverController,
              popover: _popoverOpen && (suggestions.isNotEmpty || _loadingTips)
                  ? DesktopSearchSuggestionPopover(
                      query: _queryController.text,
                      entries: suggestions,
                      highlightedIndex: _highlightedIndex,
                      loadingTips: _loadingTips,
                      onSelectEntry: _selectSuggestionEntry,
                      onCompleteTip: _completeTip,
                      onDeleteHistory: (kw) =>
                          ref.read(searchHistoryProvider.notifier).remove(kw),
                      onClearHistory: () =>
                          ref.read(searchHistoryProvider.notifier).clear(),
                    )
                  : null,
              loading: state.loading,
              onChanged: _onQueryChanged,
              onSubmitted: () => unawaited(_runSearch()),
              onTapField: () => _setPopoverOpen(true),
              onTapOutside: () => _setPopoverOpen(false),
              onKeyEvent: _handleFieldKeyEvent,
            ),
            if (state.isSearchActive)
              DesktopSearchCategoryToolbar(
                state: state,
                batchMode: _batchMode,
                batchBusy: _batchBusy,
                selectedCount: selectedCount,
                allSelected: allSelected,
                onToggleBatch: _toggleBatchMode,
                onToggleSelectAll: () => _toggleSelectAllSongs(songs),
                onPlaySelected: () =>
                    unawaited(_runBatchAction(songs, _playSelectedBatch)),
                onDownloadSelected: () => unawaited(
                  _runBatchAction(
                    songs,
                    (selected) => startOnlineCollectionBatchDownload(
                      context,
                      ref,
                      title: '搜索：${state.keyword}',
                      selected: selected,
                    ),
                  ),
                ),
                onAddSelectedToPlaylist: () => unawaited(
                  _runBatchAction(
                    songs,
                    (selected) => addOnlineCollectionBatchToPlaylist(
                      context,
                      ref,
                      selected: selected,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _buildBody(
                context,
                state: state,
                songs: songs,
                allSelected: allSelected,
                playingTrackId: playingTrackId,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required SearchState state,
    required List<MusicInfo> songs,
    required bool allSelected,
    required String? playingTrackId,
  }) {
    if (!state.isSearchActive) {
      return DesktopSearchLanding(
        scrollController: _scrollController,
        onSelectKeyword: (kw) => unawaited(_runSearch(keyword: kw)),
        onPlayOnlineMusic: (m) => unawaited(_playOnlineMusic(m)),
      );
    }

    if (state.loading) {
      return ExpressiveLoadingStatus(
        title: '正在搜索',
        subtitle: '正在寻找与你有关的音乐',
        bottomPadding: ShellBottomArea.contentPadding(context, 108),
      );
    }

    final response = state.response;
    final hasCategoryResults = switch (state.category) {
      SearchCategory.all => response != null && response.hasResults,
      SearchCategory.songs => songs.isNotEmpty,
      _ =>
        (response?.catalog[state.category] ?? const <CatalogItem>[]).isNotEmpty,
    };

    if (!hasCategoryResults) {
      final error = state.error ?? response?.notices.firstOrNull;
      return Padding(
        padding: EdgeInsets.only(
          bottom: ShellBottomArea.contentPadding(context, 108),
        ),
        child: prism.NullStatus(
          illustration: prism.Illustration.search,
          label: error != null ? '搜索失败' : '没有找到相关结果',
          description: error,
          action: prism.TextButton(
            onPressed: () =>
                ref.read(searchControllerProvider.notifier).retry(),
            child: const Text('重新搜索'),
          ),
        ),
      );
    }

    if (state.category == SearchCategory.all) {
      return DesktopSearchOverview(
        state: state,
        scrollController: _scrollController,
        playingTrackId: playingTrackId,
        onPlayMusic: (m) => unawaited(_playOnlineMusic(m)),
        onPlayNextMusic: (m) => unawaited(_playNextOnlineMusic(m)),
        onDownloadMusic: (m) => unawaited(showQualityPickerSheet(context, m)),
        onAddToPlaylist: (m) =>
            unawaited(showAddMusicToPlaylist(context, ref, m)),
      );
    }

    if (state.category == SearchCategory.songs) {
      return DesktopSearchSongTable(
        state: state,
        scrollController: _scrollController,
        playingTrackId: playingTrackId,
        batchMode: _batchMode,
        selectedKeys: _selectedSongKeys,
        trackKeyOf: _songKey,
        onToggleSelect: _toggleSelectSong,
        onPlayMusic: (m) => unawaited(_playOnlineMusic(m)),
        onPlayNextMusic: (m) => unawaited(_playNextOnlineMusic(m)),
        onDownloadMusic: (m) => unawaited(showQualityPickerSheet(context, m)),
        onAddToPlaylist: (m) =>
            unawaited(showAddMusicToPlaylist(context, ref, m)),
        onSearchArtist: (artist) => unawaited(_runSearch(keyword: artist)),
        batchContextMenuItemsBuilder: (menuContext) {
          final selected = _selectedMusicsFrom(songs);
          return <prism.PopupMenuItem>[
            prism.PopupMenuItem(
              label: allSelected ? '取消全选' : '全选已加载曲目',
              leading: const Icon(Icons.select_all_rounded, size: 18),
              executeImmediately: true,
              onPressed: () => _toggleSelectAllSongs(songs),
            ),
            if (selected.isNotEmpty) ...[
              prism.PopupMenuItem(
                label: '播放所选 (${selected.length} 首)',
                leading: const Icon(Icons.play_arrow_rounded, size: 19),
                executeImmediately: true,
                onPressed: () =>
                    unawaited(_runBatchAction(songs, _playSelectedBatch)),
              ),
              prism.PopupMenuItem(
                label: '批量下载 (${selected.length} 首)',
                glyph: MusicActionGlyphs.download,
                executeImmediately: true,
                onPressed: () => unawaited(
                  _runBatchAction(
                    songs,
                    (items) => startOnlineCollectionBatchDownload(
                      context,
                      ref,
                      title: '搜索：${state.keyword}',
                      selected: items,
                    ),
                  ),
                ),
              ),
              prism.PopupMenuItem(
                label: '加入歌单',
                glyph: MusicActionGlyphs.playlistAdd,
                subItems: buildAddMusicsToPlaylistSubmenuItems(
                  context: menuContext,
                  ref: ref,
                  musicsBuilder: () => selected,
                ),
                onPressed: () => unawaited(
                  _runBatchAction(
                    songs,
                    (items) => addOnlineCollectionBatchToPlaylist(
                      context,
                      ref,
                      selected: items,
                    ),
                  ),
                ),
              ),
            ],
            prism.PopupMenuItem(
              label: '退出批量模式',
              leading: const Icon(Icons.close_rounded, size: 18),
              executeImmediately: true,
              onPressed: _exitBatchMode,
            ),
          ];
        },
      );
    }

    return DesktopSearchCatalogGrid(
      state: state,
      scrollController: _scrollController,
    );
  }
}
