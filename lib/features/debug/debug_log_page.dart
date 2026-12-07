import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/services/app_logger.dart';
import '../../core/ui/app_toast.dart';
import '../../core/ui/car_display_layout.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../settings/widgets/settings_sheet.dart';
import '../shell/shell_bottom_area.dart';
import '../shell/widgets/scrolling_page_header.dart';
import 'debug_log_entry.dart';
import 'widgets/debug_log_controls.dart';
import 'widgets/debug_log_detail_sheet.dart';
import 'widgets/debug_log_header_actions.dart';
import 'widgets/debug_log_stream_view.dart';

class DebugLogPage extends ConsumerStatefulWidget {
  const DebugLogPage({super.key});

  @override
  ConsumerState<DebugLogPage> createState() => _DebugLogPageState();
}

class _DebugLogPageState extends ConsumerState<DebugLogPage> {
  static const _maxEntries = 800;

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _headerOwner = Object();
  late final _headerState = ref.read(debugLogHeaderStateProvider.notifier);

  StreamSubscription<String>? _subscription;
  List<DebugLogEntry> _entries = const [];
  List<DebugLogEntry> _filteredEntries = const [];
  int _errorCount = 0;
  int _nextEntryId = 1;
  int _loadGeneration = 0;
  var _selectedFilter = DebugLogFilter.all;
  List<String> _queryTokens = const [];
  var _loading = true;
  var _followTail = true;
  var _awayFromBottom = false;
  var _unreadCount = 0;
  var _exporting = false;

  bool get _hasActiveFilters =>
      _selectedFilter != DebugLogFilter.all || _queryTokens.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScrollPosition);
    final recent = AppLogger.recentMemoryLines;
    if (recent.isNotEmpty) {
      _entries = [
        for (final line in recent)
          DebugLogEntry.parse(line, id: _nextEntryId++),
      ];
      _rebuildFiltered();
      _loading = false;
      _scrollToTail(immediate: true);
    }
    _loadInitialLines();
    _subscription = AppLogger.liveLines.listen((line) {
      if (!mounted) return;
      final entry = DebugLogEntry.parse(line, id: _nextEntryId++);
      setState(() {
        final next = List<DebugLogEntry>.of(_entries)..add(entry);
        if (next.length > _maxEntries) {
          next.removeRange(0, next.length - _maxEntries);
        }
        _entries = next;
        _rebuildFiltered();
        if (!_followTail && entry.matches(_selectedFilter, _queryTokens)) {
          _unreadCount++;
        }
      });
      if (_followTail) _scrollToTail();
    });
  }

  @override
  void dispose() {
    final headerState = _headerState;
    scheduleMicrotask(() {
      if (headerState.mounted &&
          identical(headerState.state.owner, _headerOwner)) {
        headerState.state = const DebugLogHeaderState();
      }
    });
    _subscription?.cancel();
    _scrollController
      ..removeListener(_handleScrollPosition)
      ..dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _rebuildFiltered() {
    var errors = 0;
    final filtered = <DebugLogEntry>[];
    for (final entry in _entries) {
      if (entry.level == DebugLogLevel.error) errors++;
      if (entry.matches(_selectedFilter, _queryTokens)) {
        filtered.add(entry);
      }
    }
    _errorCount = errors;
    _filteredEntries = filtered;
  }

  void _handleScrollPosition() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final away = position.maxScrollExtent - position.pixels > 56;
    if (away != _awayFromBottom && mounted) {
      setState(() => _awayFromBottom = away);
    }
  }

  void _syncHeader() {
    final current = ref.read(debugLogHeaderStateProvider);
    final hasLogs = _filteredEntries.isNotEmpty;
    if (current.matchesView(
      owner: _headerOwner,
      followTail: _followTail,
      hasLogs: hasLogs,
      loading: _loading,
      exporting: _exporting,
    )) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _headerState.state = DebugLogHeaderState(
        owner: _headerOwner,
        followTail: _followTail,
        hasLogs: _filteredEntries.isNotEmpty,
        loading: _loading,
        exporting: _exporting,
        onToggleFollow: _toggleFollowTail,
        onRefresh: _refresh,
        onCopyAll: _copyVisible,
        onExport: _export,
        onClear: _clear,
      );
    });
  }

  Future<void> _loadInitialLines() async {
    final generation = ++_loadGeneration;
    final lines = await AppLogger.readRecentLines(limit: 500);
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _entries = [
        for (final line in lines) DebugLogEntry.parse(line, id: _nextEntryId++),
      ];
      _rebuildFiltered();
      _loading = false;
      _unreadCount = 0;
    });
    if (_followTail) _scrollToTail(immediate: true);
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    await _loadInitialLines();
  }

  void _toggleFollowTail() {
    if (_followTail) {
      setState(() => _followTail = false);
      return;
    }
    _jumpToLatest(animated: true);
  }

  void _pauseFollowTail() {
    if (!_followTail) return;
    setState(() => _followTail = false);
  }

  void _resumeFollowTail() {
    if (_followTail && _unreadCount == 0 && !_awayFromBottom) return;
    setState(() {
      _followTail = true;
      _unreadCount = 0;
      _awayFromBottom = false;
    });
  }

  void _jumpToLatest({bool animated = true}) {
    setState(() {
      _followTail = true;
      _unreadCount = 0;
      _awayFromBottom = false;
    });
    _scrollToTail(immediate: !animated);
  }

  void _onSearchChanged(String value) {
    final tokens = DebugLogEntry.tokenizeQuery(value);
    setState(() {
      _queryTokens = tokens;
      _rebuildFiltered();
    });
  }

  void _onFilterSelected(DebugLogFilter filter) {
    if (_selectedFilter == filter) return;
    setState(() {
      _selectedFilter = filter;
      _unreadCount = 0;
      _rebuildFiltered();
    });
    if (_followTail) _scrollToTail(immediate: true);
  }

  void _resetFilters() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _selectedFilter = DebugLogFilter.all;
      _queryTokens = const [];
      _unreadCount = 0;
      _rebuildFiltered();
    });
    if (_followTail) _scrollToTail(immediate: true);
  }

  Future<void> _copyVisible() async {
    final target = _filteredEntries;
    if (target.isEmpty) return;
    await Clipboard.setData(
      ClipboardData(
        text: AppLogger.exportText([for (final entry in target) entry.rawLine]),
      ),
    );
    if (!mounted) return;
    showAppToast(
      context,
      _hasActiveFilters ? '已复制 ${target.length} 条筛选日志' : '日志已复制',
      type: AppToastType.success,
    );
  }

  Future<void> _copySingleLine(DebugLogEntry entry) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: entry.rawLine));
    if (!mounted) return;
    showAppToast(context, '已复制该条日志', type: AppToastType.success);
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final path = await AppLogger.exportFile();
      if (!mounted) return;
      await showSettingsDialog<void>(
        context: context,
        builder: (dialogContext) => prism.AlertDialog(
          title: '日志已导出',
          actions: [
            prism.TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: path));
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) {
                  showAppToast(context, '导出路径已复制', type: AppToastType.success);
                }
              },
              child: const Text('复制路径'),
            ),
            prism.TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('完成'),
            ),
          ],
          child: prism.SelectableText(path),
        ),
      );
    } catch (error) {
      if (mounted) {
        showAppToast(context, '日志导出失败：$error', type: AppToastType.error);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _clear() async {
    _loadGeneration++;
    await AppLogger.clear();
    if (!mounted) return;
    setState(() {
      _entries = const [];
      _filteredEntries = const [];
      _errorCount = 0;
      _unreadCount = 0;
      _awayFromBottom = false;
      _loading = false;
    });
    showAppToast(context, '日志已清空', type: AppToastType.success);
  }

  void _scrollToTail({bool immediate = false}) {
    if (!_followTail) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (immediate || MediaQuery.disableAnimationsOf(context)) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: AppMotion.short,
          curve: AppMotion.emphasizedDecelerate,
        );
      }
    });
  }

  String _scrollbarHint(double fraction) {
    final entries = _filteredEntries;
    if (entries.isEmpty) return '';
    final index = ((entries.length - 1) * fraction).round().clamp(
      0,
      entries.length - 1,
    );
    final time = entries[index].timeLabel;
    if (time.isNotEmpty) return time.split('.').first;
    return '${index + 1}/${entries.length}';
  }

  @override
  Widget build(BuildContext context) {
    _syncHeader();
    final scheme = Theme.of(context).colorScheme;
    final area = ShellBottomArea.maybeOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final floatingOverlap = keyboardOpen ? 0.0 : (area?.floatingExtent ?? 0.0);
    final listBottomPadding = ShellBottomArea.contentPadding(
      context,
      keyboardOpen ? 16 : 24,
    );
    final showJumpPill =
        !_loading &&
        _filteredEntries.isNotEmpty &&
        (!_followTail && (_awayFromBottom || _unreadCount > 0));

    return Scaffold(
      backgroundColor: scheme.appSettingsSurface,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = CarDisplayLayout.contentConstraints(
            context,
            maxWidth: 720,
          ).maxWidth;
          final horizontalPadding = math.max(
            16.0,
            (constraints.maxWidth - maxWidth) / 2,
          );
          final contentPadding = EdgeInsets.symmetric(
            horizontal: horizontalPadding,
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScrollHeaderSpacer(),
              Padding(
                padding: contentPadding.copyWith(top: 4, bottom: 8),
                child: DebugLogControls(
                  searchController: _searchController,
                  searchFocusNode: _searchFocusNode,
                  onSearchChanged: _onSearchChanged,
                  selectedFilter: _selectedFilter,
                  onFilterSelected: _onFilterSelected,
                  errorCount: _errorCount,
                  totalCount: _entries.length,
                  visibleCount: _filteredEntries.length,
                  followTail: _followTail,
                  hasActiveFilters: _hasActiveFilters,
                  onResetFilters: _resetFilters,
                ),
              ),
              Expanded(
                child: DebugLogStreamView(
                  scrollController: _scrollController,
                  contentPadding: contentPadding,
                  floatingOverlap: floatingOverlap,
                  listBottomPadding: listBottomPadding,
                  loading: _loading,
                  hasAnyEntries: _entries.isNotEmpty,
                  entries: _filteredEntries,
                  queryTokens: _queryTokens,
                  followTail: _followTail,
                  showJumpPill: showJumpPill,
                  unreadCount: _unreadCount,
                  scrollbarHintBuilder: _scrollbarHint,
                  onPauseFollowTail: _pauseFollowTail,
                  onResumeFollowTail: _resumeFollowTail,
                  onJumpToLatest: () => _jumpToLatest(animated: true),
                  onResetFilters: _resetFilters,
                  onInspectEntry: (entry) =>
                      unawaited(showDebugLogDetailSheet(context, entry)),
                  onCopyEntry: (entry) => unawaited(_copySingleLine(entry)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
