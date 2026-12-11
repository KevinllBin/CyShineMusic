import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/icons/glyph_icon.dart';
import 'package:prism_ui/icons/prism_glyphs.dart' as prism_glyphs;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/app_info.dart';
import '../../core/services/desktop_window_service.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_toast.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../player/player_controller.dart';
import '../player/widgets/player_control_color.dart';
import '../playlists/lx_playlist_import.dart';
import '../playlists/online_playlist_updater.dart';
import '../playlists/playlist_cover_resolver.dart';
import '../playlists/playlist_models.dart';
import '../playlists/playlist_name_dialog.dart';
import '../playlists/playlist_store.dart';
import '../songs/local_song_scan_cache.dart';
import 'desktop_volume_provider.dart';
import 'player_pull_scope.dart';
import 'player_transition.dart';
import 'shell_bottom_area.dart';
import 'shell_navigation.dart';
import 'shell_route_utils.dart';
import 'widgets/desktop_floating_player_capsule.dart';
import 'widgets/desktop_player_transition_layer.dart';
import 'widgets/desktop_sidebar.dart';
import 'widgets/desktop_title_bar.dart';

const _desktopTitleBarHeight = 36.0;
const _taskbarProgressSteps = 400;

/// Minimalist FlClash-inspired Prism UI desktop shell for Windows / macOS /
/// Linux.
///
/// Features a full-height Prism [prism.NavigationSidebar] on `chromeSurface`
/// (with native Windows Mica/Blur backdrop when available, draggable top logo
/// strip, elastic selection indicator, animated vector glyphs, and
/// compact-window overlay mode) paired side-by-side with a full-height
/// `SurfaceLevel.page` content canvas whose seamless top bar hosts the Windows
/// 11 caption glyphs, a centered floating bottom player capsule, and an
/// immersive flowing light player overlay.
class DesktopAppShell extends ConsumerStatefulWidget {
  const DesktopAppShell({
    super.key,
    required this.child,
    required this.location,
    required this.routeLocation,
    required this.playerReturnLocation,
  });

  final Widget child;
  final String location;
  final String routeLocation;
  final String playerReturnLocation;

  @override
  ConsumerState<DesktopAppShell> createState() => _DesktopAppShellState();
}

class _DesktopAppShellState extends ConsumerState<DesktopAppShell>
    with TickerProviderStateMixin {
  bool? _sidebarUserExpanded;
  bool _canExpandSidebar = true;
  bool _playerLayerMounted = false;
  bool _refreshingLibrary = false;
  bool _importingLx = false;
  String? _lxImportProgress;
  final Set<String> _updatingPlaylistIds = <String>{};
  double? _backdropOpacity;
  int _backdropRevision = 0;
  bool? _lastBackdropEnabled;
  bool? _lastBackdropDark;
  int? _lastBackdropTint;
  bool? _lastMinimizeOnExit;
  (bool, bool, bool, bool, String, String)? _lastTraySignature;
  String? _lastWindowTitle;
  (bool, bool, bool, bool, int, int)? _lastTaskbarSignature;
  String _playerReturnLocation = '/songs';
  final _desktopCapsuleKey = GlobalKey<DesktopFloatingPlayerCapsuleState>();
  final _sidebarKey = GlobalKey<prism.NavigationSidebarState>();

  late final AnimationController _playerReveal;
  late final AnimationController _lyricsReveal;
  late final AnimationController _coverRotation;
  late final PlayerTransition _transition;
  late final PlayerPullGestures _pullGestures;
  bool _lyricsRevealPending = false;
  int _revealGeneration = 0;
  double? _settleTarget;

  @override
  void initState() {
    super.initState();
    unawaited(DesktopWindowService.enableFrameless());
    DesktopWindowService.addTrayActionListener(_handleTrayAction);
    DesktopWindowService.addTaskbarActionListener(_handleTrayAction);
    final startsOnPlayer = widget.location == '/player';
    _playerLayerMounted = startsOnPlayer;
    _playerReturnLocation = normalizedPlayerReturnLocation(
      startsOnPlayer ? widget.playerReturnLocation : widget.routeLocation,
      '/songs',
    );
    _playerReveal = AnimationController(
      vsync: this,
      value: startsOnPlayer ? 1 : 0,
      duration: AppMotion.medium,
    )..addListener(_handlePlayerRevealChanged);
    _lyricsReveal = AnimationController(
      vsync: this,
      value: startsOnPlayer ? 1 : 0,
      duration: const Duration(milliseconds: 360),
      reverseDuration: const Duration(milliseconds: 120),
    );
    _coverRotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    _transition = PlayerTransition(
      progress: _playerReveal,
      rotation: _coverRotation,
      translateMiniCoverWithProgress: false,
    );
    _syncCoverRotation();
    _pullGestures = PlayerPullGestures(
      onWarm: _warmPlayerLayer,
      onStart: ({bool fromPlayer = false}) {},
      onUpdate: (_) {},
      onEnd: (_) {},
      onCancel: () {},
      onOpen: _openPlayer,
      onClose: _dismissPlayer,
    );
  }

  @override
  void didUpdateWidget(covariant DesktopAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      if (widget.location == '/player') {
        _playerReturnLocation = normalizedPlayerReturnLocation(
          widget.playerReturnLocation,
          oldWidget.routeLocation,
        );
        if (_playerReveal.value < 1 && _settleTarget != 1) {
          unawaited(_commitOpen());
        }
      } else if (oldWidget.location == '/player') {
        if (_settleTarget != 0) {
          unawaited(_commitClose());
        }
      } else if (_settleTarget != 0) {
        _playerReturnLocation = normalizedPlayerReturnLocation(
          widget.location,
          _playerReturnLocation,
        );
      }
    }
  }

  @override
  void dispose() {
    DesktopWindowService.removeTrayActionListener(_handleTrayAction);
    DesktopWindowService.removeTaskbarActionListener(_handleTrayAction);
    _playerReveal.removeListener(_handlePlayerRevealChanged);
    _transition.dispose();
    _lyricsReveal.dispose();
    _playerReveal.dispose();
    _coverRotation.dispose();
    super.dispose();
  }

  Future<void> _refreshLocalLibrary() async {
    if (_refreshingLibrary) return;
    final directories = ref.read(settingsProvider).localMusicDirs;
    if (directories.isEmpty) {
      showAppToast(
        context,
        '请先在「设置→下载与目录」中选择本地音乐文件夹',
        type: AppToastType.warning,
      );
      return;
    }
    setState(() => _refreshingLibrary = true);
    try {
      final cache = ref.read(localSongScanCacheProvider);
      await cache.refresh(
        directories: directories,
        forceReloadMetadata: true,
      );
      if (!mounted) return;
      final snapshot = cache.snapshot;
      final scanError = snapshot?.error?.trim();
      final count = snapshot?.files.length ?? 0;
      if (scanError != null && scanError.isNotEmpty) {
        showAppToast(
          context,
          count == 0 ? scanError : '音乐库已刷新（共 $count 首），部分文件夹不可读取',
          type: count == 0 ? AppToastType.error : AppToastType.warning,
        );
      } else {
        showAppToast(
          context,
          '音乐库已刷新（共 $count 首）',
          type: AppToastType.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, '刷新失败：$e', type: AppToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _refreshingLibrary = false);
      }
    }
  }

  void _syncCoverRotation() {
    final rotate =
        ref.read(playerControllerProvider).playing &&
        !ref.read(settingsProvider).squareAlbumCoverEnabled;
    if (rotate) {
      if (!_coverRotation.isAnimating) _coverRotation.repeat();
    } else {
      _coverRotation.stop(canceled: false);
    }
  }

  void _warmPlayerLayer() {
    if (_settleTarget == 0) return;
    _transition.capture(refreshSource: true);
    if (!_playerLayerMounted) {
      setState(() => _playerLayerMounted = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _transition.capture(refreshSource: true);
    });
  }

  void _openPlayer() {
    unawaited(_commitOpen());
  }

  void _dismissPlayer([String? target]) {
    unawaited(_commitClose(destination: target));
  }

  void _handlePlayerRevealChanged() {
    if (!_lyricsRevealPending || _settleTarget != 1) return;
    if (_playerReveal.value >= 0.96) {
      _launchLyricsReveal();
    }
  }

  void _launchLyricsReveal() {
    _lyricsRevealPending = false;
    unawaited(
      _lyricsReveal.animateTo(
        1,
        duration: const Duration(milliseconds: 360),
        curve: const Cubic(0.16, 1, 0.3, 1),
      ),
    );
  }

  Future<void> _commitOpen() async {
    final generation = ++_revealGeneration;
    _lyricsRevealPending = false;
    final velocity = _playerReveal.velocity;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion && _playerReveal.value < 0.25) {
      _lyricsReveal.stop();
      _lyricsReveal.value = 0;
    }
    final needsMount = !_playerLayerMounted;
    if (needsMount || _settleTarget != 1) {
      setState(() {
        _playerLayerMounted = true;
        _settleTarget = 1;
      });
    }
    // Lay out the real stage destination before the first visible shared-disc
    // frame so the vinyl lifts off directly toward its measured landing spot.
    if (needsMount || _transition.fullCover == null) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || generation != _revealGeneration) return;
    }
    _transition.capture(refreshSource: true);
    if (widget.location != '/player') {
      _playerReturnLocation = widget.routeLocation;
      unawaited(context.push<void>('/player', extra: _playerReturnLocation));
    }
    if (reduceMotion) {
      _lyricsReveal.value = 1;
    } else if (_playerReveal.value >= 0.96) {
      _launchLyricsReveal();
    } else {
      // Stage 2: hold lyrics completely hidden until the expanding canvas and
      // flying vinyl settle (~96% reveal), then glide them smoothly upward.
      _lyricsRevealPending = true;
    }
    try {
      await _animateRevealTo(1, velocity: velocity).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted ||
        generation != _revealGeneration ||
        _playerReveal.value != 1) {
      return;
    }
    if (_lyricsRevealPending) {
      _launchLyricsReveal();
    }
    setState(() => _settleTarget = null);
  }

  Future<void> _commitClose({String? destination}) async {
    final generation = ++_revealGeneration;
    _lyricsRevealPending = false;
    final velocity = _playerReveal.velocity;
    if (_settleTarget != 0) {
      setState(() => _settleTarget = 0);
    }
    _transition.capture(refreshSource: true);
    if (MediaQuery.disableAnimationsOf(context)) {
      _lyricsReveal.value = 0;
    } else {
      unawaited(
        _lyricsReveal.animateTo(
          0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        ),
      );
    }
    // Release the `/player` route immediately so the underlying workspace stays
    // responsive while the collapse spring finishes settling into the capsule.
    if (widget.location == '/player') {
      if (destination == null && GoRouter.of(context).canPop()) {
        context.pop();
      } else {
        context.go(destination ?? _playerReturnLocation);
      }
    }
    try {
      await _animateRevealTo(0, velocity: velocity).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted ||
        generation != _revealGeneration ||
        _playerReveal.value != 0) {
      return;
    }
    setState(() => _settleTarget = null);
  }

  TickerFuture _animateRevealTo(double target, {double velocity = 0}) {
    if ((_playerReveal.value - target).abs() < 1e-9 ||
        MediaQuery.disableAnimationsOf(context)) {
      _playerReveal.value = target;
      return TickerFuture.complete();
    }
    final travel = _transition.travel;
    return _playerReveal.animateWith(
      PlayerSpringSimulation(
        _playerReveal.value,
        target,
        velocity,
        distanceTolerance:
            0.01 / (MediaQuery.devicePixelRatioOf(context) * travel),
      ),
    );
  }

  void _navigateTo(String path) {
    if (widget.location == '/player') {
      _dismissPlayer(path);
      return;
    }
    navigateShellTo(context, widget.location, path);
  }

  Future<void> _createPlaylist() async {
    final name = await showPlaylistNameDialog(
      context,
      title: '新建歌单',
      actionLabel: '创建',
    );
    if (name == null || !mounted) return;
    try {
      final playlist = await ref
          .read(localPlaylistsProvider.notifier)
          .create(name);
      if (!mounted) return;
      showAppToast(
        context,
        '歌单“${playlist.name}”已创建',
        type: AppToastType.success,
      );
      _navigateTo('/playlists/${playlist.id}');
    } on PlaylistStoreException catch (error) {
      if (mounted) {
        showAppToast(context, error.message, type: AppToastType.warning);
      }
    }
  }

  Future<void> _importLxPlaylist() async {
    if (_importingLx) return;
    setState(() => _importingLx = true);
    try {
      final picked = await ref.read(lxPlaylistFilePickerProvider)();
      if (picked == null || !mounted) return;

      final document = parseLxPlaylistFile(picked.bytes, fileName: picked.name);
      final coverResolution = await resolveLxPlaylistCovers(
        document.playlists,
        ref.read(playlistCoverResolverProvider),
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() => _lxImportProgress = '封面 $completed/$total');
        },
      );
      if (!mounted) return;
      final imported = await ref
          .read(localPlaylistsProvider.notifier)
          .importLxPlaylists(coverResolution.playlists);
      if (!mounted) return;

      final trackCount = imported.fold<int>(
        0,
        (total, playlist) => total + playlist.tracks.length,
      );
      showAppToast(
        context,
        formatLxPlaylistImportMessage(
          importedNames: [for (final playlist in imported) playlist.name],
          trackCount: trackCount,
          resolvedCoverCount: coverResolution.resolvedCount,
          skippedPlaylistCount: document.skippedPlaylistCount,
          skippedTrackCount: document.skippedTrackCount,
        ),
        type: AppToastType.success,
      );
      if (imported.length == 1) {
        _navigateTo('/playlists/${imported.single.id}');
      }
    } on LxPlaylistImportException catch (error) {
      if (mounted) {
        showAppToast(context, error.message, type: AppToastType.warning);
      }
    } catch (_) {
      if (mounted) {
        showAppToast(context, '读取洛雪歌单文件失败', type: AppToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _importingLx = false;
          _lxImportProgress = null;
        });
      }
    }
  }

  Future<void> _updatePlaylist(LocalPlaylist playlist) async {
    if (_updatingPlaylistIds.contains(playlist.id)) return;
    final isLeaderboard = playlist.isOnlineLeaderboard;
    setState(() => _updatingPlaylistIds.add(playlist.id));
    try {
      final result = await ref
          .read(onlinePlaylistUpdaterProvider)
          .update(
            playlist: playlist,
            store: ref.read(localPlaylistsProvider.notifier),
          );
      if (!mounted) return;
      showAppToast(
        context,
        onlinePlaylistUpdateMessage(result, isLeaderboard: isLeaderboard),
        type: AppToastType.success,
      );
    } catch (error) {
      if (!mounted) return;
      final label = isLeaderboard ? '榜单' : '歌单';
      showAppToast(context, '更新$label失败：$error', type: AppToastType.error);
    } finally {
      if (mounted) {
        setState(() => _updatingPlaylistIds.remove(playlist.id));
      }
    }
  }

  Future<void> _renamePlaylist(LocalPlaylist playlist) async {
    final name = await showPlaylistNameDialog(
      context,
      title: '重命名歌单',
      actionLabel: '保存',
      initialValue: playlist.name,
    );
    if (name == null || !mounted) return;
    try {
      await ref.read(localPlaylistsProvider.notifier).rename(playlist.id, name);
      if (mounted) {
        showAppToast(context, '歌单名称已更新', type: AppToastType.success);
      }
    } on PlaylistStoreException catch (error) {
      if (mounted) {
        showAppToast(context, error.message, type: AppToastType.warning);
      }
    }
  }

  Future<void> _deletePlaylist(LocalPlaylist playlist) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: const Text('删除这个歌单？'),
        content: Text('“${playlist.name}”会被删除，本地音乐文件和下载记录不会受到影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final deleted = await ref
        .read(localPlaylistsProvider.notifier)
        .delete(playlist.id);
    if (!deleted || !mounted) return;
    final playlistPath = '/playlists/${playlist.id}';
    if (_playerReturnLocation == playlistPath ||
        _playerReturnLocation.startsWith('$playlistPath?')) {
      _playerReturnLocation = '/songs';
    }
    if (widget.location == playlistPath) {
      _navigateTo('/songs');
    }
    showAppToast(context, '歌单已删除', type: AppToastType.success);
  }

  bool _isTextInputFocused() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    return focusContext.widget is EditableText ||
        focusContext.findAncestorWidgetOfExactType<EditableText>() != null ||
        focusContext.findAncestorStateOfType<EditableTextState>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final hardware = HardwareKeyboard.instance;
    final hasModifier =
        hardware.isControlPressed ||
        hardware.isAltPressed ||
        hardware.isMetaPressed ||
        hardware.isShiftPressed;

    if (key == LogicalKeyboardKey.escape && !hasModifier) {
      if (event is KeyRepeatEvent) return KeyEventResult.ignored;
      if (widget.location == '/player') {
        _dismissPlayer();
        return KeyEventResult.handled;
      }
      if (_sidebarKey.currentState?.isOverlayOpen == true) {
        _sidebarKey.currentState?.closeOverlay();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (hasModifier || _isTextInputFocused()) {
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.space) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      unawaited(ref.read(playerControllerProvider.notifier).toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekRelative(const Duration(seconds: -5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekRelative(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _seekRelative(Duration delta) {
    final playerState = ref.read(playerControllerProvider);
    if (!playerState.hasTrack || playerState.duration <= Duration.zero) return;
    final targetMs = (playerState.position + delta).inMilliseconds.clamp(
      0,
      playerState.duration.inMilliseconds,
    );
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: targetMs)),
    );
  }

  void _handleTrayAction(String action) {
    if (!mounted) return;
    switch (action) {
      case 'show':
        unawaited(DesktopWindowService.showWindow());
      case 'toggle_play':
        unawaited(ref.read(playerControllerProvider.notifier).toggle());
      case 'previous':
        unawaited(ref.read(playerControllerProvider.notifier).playPrevious());
      case 'next':
        unawaited(ref.read(playerControllerProvider.notifier).playNext());
      case 'exit':
        unawaited(DesktopWindowService.exitApp());
    }
  }

  void _syncMinimizeOnExit(bool enabled) {
    if (!DesktopWindowService.isSupported || _lastMinimizeOnExit == enabled) {
      return;
    }
    _lastMinimizeOnExit = enabled;
    unawaited(DesktopWindowService.setMinimizeOnExit(enabled));
  }

  void _syncTray({
    required bool playing,
    required bool hasTrack,
    required bool canPlayPrevious,
    required bool canPlayNext,
    required String title,
    required String artist,
  }) {
    if (!DesktopWindowService.isSupported) return;
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    final signature = (
      playing,
      hasTrack,
      canPlayPrevious,
      canPlayNext,
      cleanTitle,
      cleanArtist,
    );
    if (_lastTraySignature == signature) return;
    _lastTraySignature = signature;

    final summary = !hasTrack || cleanTitle.isEmpty
        ? ''
        : (cleanArtist.isNotEmpty ? '$cleanTitle - $cleanArtist' : cleanTitle);
    final windowTitle = summary.isNotEmpty ? summary : appDisplayName;
    if (_lastWindowTitle != windowTitle) {
      _lastWindowTitle = windowTitle;
      unawaited(DesktopWindowService.setWindowTitle(windowTitle));
    }
    final tooltip = summary.isNotEmpty
        ? '$summary - $appDisplayName'
        : appDisplayName;
    final items = <DesktopTrayMenuItem>[
      const DesktopTrayMenuItem(id: 'show', label: '显示主窗口'),
      const DesktopTrayMenuItem.separator(),
      if (summary.isNotEmpty)
        DesktopTrayMenuItem(
          id: 'now_playing',
          label: _truncateTrayLabel(summary, maxLength: 34),
          enabled: false,
        ),
      DesktopTrayMenuItem(
        id: 'toggle_play',
        label: playing ? '暂停' : '播放',
        enabled: hasTrack,
      ),
      DesktopTrayMenuItem(
        id: 'previous',
        label: '上一首',
        enabled: canPlayPrevious,
      ),
      DesktopTrayMenuItem(id: 'next', label: '下一首', enabled: canPlayNext),
      const DesktopTrayMenuItem.separator(),
      const DesktopTrayMenuItem(id: 'exit', label: '退出'),
    ];
    unawaited(DesktopWindowService.updateTray(tooltip: tooltip, items: items));
  }

  static ({
    bool hasTrack,
    bool playing,
    bool canPlayPrevious,
    bool canPlayNext,
    int durationMs,
    int bucket,
  })
  _selectTaskbarPlayback(PlayerState s) {
    final durationMs = s.duration.inMilliseconds;
    final positionMs = s.position.inMilliseconds;
    final bucket = s.hasTrack && durationMs > 0
        ? ((positionMs.clamp(0, durationMs) * _taskbarProgressSteps) ~/
              durationMs)
        : -1;
    return (
      hasTrack: s.hasTrack,
      playing: s.playing,
      canPlayPrevious: s.canPlayPrevious,
      canPlayNext: s.canPlayNext,
      durationMs: durationMs,
      bucket: bucket,
    );
  }

  void _syncTaskbarPlayback(PlayerState playerState) {
    if (!DesktopWindowService.isSupported) return;
    final selected = _selectTaskbarPlayback(playerState);
    final signature = (
      selected.hasTrack,
      selected.playing,
      selected.canPlayPrevious,
      selected.canPlayNext,
      selected.durationMs,
      selected.bucket,
    );
    if (_lastTaskbarSignature == signature) return;
    _lastTaskbarSignature = signature;
    final positionMs = selected.durationMs > 0
        ? playerState.position.inMilliseconds.clamp(0, selected.durationMs)
        : 0;
    unawaited(
      DesktopWindowService.updateTaskbarPlayback(
        hasTrack: selected.hasTrack,
        playing: selected.playing,
        canPlayPrevious: selected.canPlayPrevious,
        canPlayNext: selected.canPlayNext,
        positionMs: positionMs,
        durationMs: selected.durationMs,
      ),
    );
  }

  static String _truncateTrayLabel(String text, {required int maxLength}) {
    final runes = text.runes;
    if (runes.length <= maxLength) return text;
    return '${String.fromCharCodes(runes.take(maxLength - 1))}…';
  }

  void _syncBackdrop(prism.ColorScheme prismScheme, {required bool enabled}) {
    if (!DesktopWindowService.isSupported) return;
    final dark = prismScheme.brightness == Brightness.dark;
    final tintArgb = prismScheme.surfaceContainer
        .withValues(alpha: 0.5)
        .toARGB32();
    if (_lastBackdropEnabled == enabled &&
        _lastBackdropDark == dark &&
        _lastBackdropTint == tintArgb) {
      return;
    }
    _lastBackdropEnabled = enabled;
    _lastBackdropDark = dark;
    _lastBackdropTint = tintArgb;
    final revision = ++_backdropRevision;
    if (!enabled && _backdropOpacity != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || revision != _backdropRevision) return;
        if (_backdropOpacity != null) {
          setState(() => _backdropOpacity = null);
        }
      });
    }
    unawaited(
      DesktopWindowService.setBackdrop(
        enabled: enabled,
        dark: dark,
        tintArgb: tintArgb,
      ).then((opacity) {
        if (!mounted || revision != _backdropRevision) return;
        final next = enabled ? opacity : null;
        if (_backdropOpacity != next) {
          setState(() => _backdropOpacity = next);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playerArtworkColorsProvider, (_, _) {});
    ref.listen(
      playerControllerProvider.select((s) => s.playing),
      (_, _) => _syncCoverRotation(),
    );
    ref.listen(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
      (_, _) => _syncCoverRotation(),
    );
    ref.listen(
      playerControllerProvider.select(_selectTaskbarPlayback),
      (_, _) => _syncTaskbarPlayback(ref.read(playerControllerProvider)),
    );

    final showPlayerBar = ref.watch(
      playerControllerProvider.select((s) => s.hasTrack || s.loading),
    );
    final sidebarBlur = ref.watch(
      settingsProvider.select((s) => s.desktopSidebarBlur),
    );
    final minimizeOnExit = ref.watch(
      settingsProvider.select((s) => s.desktopMinimizeOnExit),
    );
    final traySnapshot = ref.watch(
      playerControllerProvider.select(
        (s) => (
          playing: s.playing,
          hasTrack: s.hasTrack,
          canPlayPrevious: s.canPlayPrevious,
          canPlayNext: s.canPlayNext,
          title: s.track?.title ?? '',
          artist: s.track?.artist ?? '',
        ),
      ),
    );
    final playlists = ref.watch(localPlaylistsProvider);
    final viewport = MediaQuery.sizeOf(context);
    _transition.devicePixelRatio = View.of(context).devicePixelRatio;
    if (_transition.viewport != viewport) {
      _transition.viewport = viewport;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _transition.capture(refreshSource: true);
      });
    }
    final isPlayer = widget.location == '/player';
    final prismScheme = prism.Theme.of(context).colorScheme;
    final capsuleFillColor = prism.SurfaceLevel.floatingOf(
      prismScheme,
    ).colorOf(prismScheme);
    _syncBackdrop(prismScheme, enabled: sidebarBlur);
    _syncMinimizeOnExit(minimizeOnExit);
    _syncTray(
      playing: traySnapshot.playing,
      hasTrack: traySnapshot.hasTrack,
      canPlayPrevious: traySnapshot.canPlayPrevious,
      canPlayNext: traySnapshot.canPlayNext,
      title: traySnapshot.title,
      artist: traySnapshot.artist,
    );
    if (_lastTaskbarSignature == null) {
      _syncTaskbarPlayback(ref.read(playerControllerProvider));
    }
    final effectiveBackdropOpacity = sidebarBlur ? _backdropOpacity : null;
    final pageBg = prism.SurfaceLevel.page.colorOf(prismScheme);
    final materialScheme = Theme.of(context).colorScheme;
    final contentSurfaceBg =
        widget.location.startsWith('/settings') || widget.location == '/debug'
        ? materialScheme.appSettingsSurface
        : widget.location == '/discover'
        ? materialScheme.appDiscoverySurface
        : materialScheme.surface;
    final showLibraryRefresh = isSongsLibraryLocation(widget.location);
    final immersiveDetailTopBar = isImmersivePlaylistDetailLocation(
      widget.location,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true): () {
          unawaited(ref.read(playerControllerProvider.notifier).playPrevious());
        },
        const SingleActivator(
          LogicalKeyboardKey.arrowRight,
          control: true,
        ): () {
          unawaited(ref.read(playerControllerProvider.notifier).playNext());
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () {
          ref.read(desktopVolumeProvider.notifier).adjustVolume(0.05);
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown, control: true): () {
          ref.read(desktopVolumeProvider.notifier).adjustVolume(-0.05);
        },
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): () {
          ref.read(desktopVolumeProvider.notifier).toggleMute();
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          _navigateTo('/search');
        },
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
          if (_canExpandSidebar) {
            setState(() {
              final current = _sidebarUserExpanded ?? true;
              _sidebarUserExpanded = !current;
            });
          } else {
            _sidebarKey.currentState?.toggle();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
          _desktopCapsuleKey.currentState?.toggleQueuePopup();
        },
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: PlayerTransitionScope(
          transition: _transition,
          child: PlayerPullScope(
            gestures: _pullGestures,
            child: ShellBottomArea(
              navigationMode: AppNavigationMode.floatingCapsule,
              extent: showPlayerBar ? 104 : 20,
              floatingExtent: showPlayerBar ? 104 : 20,
              child: Scaffold(
                backgroundColor: effectiveBackdropOpacity != null
                    ? Colors.transparent
                    : pageBg,
                body: LayoutBuilder(
                  builder: (context, constraints) {
                    final canExpand =
                        constraints.maxWidth >= kDesktopSidebarExpandBreakpoint;
                    _canExpandSidebar = canExpand;
                    final sidebarExpanded =
                        canExpand && (_sidebarUserExpanded ?? true);
                    return Stack(
                      key: _transition.rootKey,
                      fit: StackFit.expand,
                      children: [
                        Row(
                          key: const ValueKey('desktop-shell-workspace'),
                          children: [
                          DesktopSidebar(
                            sidebarKey: _sidebarKey,
                            topHeaderHeight: _desktopTitleBarHeight,
                            topHeaderLeading: IgnorePointer(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: Image.asset(
                                  'logo.png',
                                  width: 20,
                                  height: 20,
                                ),
                              ),
                            ),
                            expanded: sidebarExpanded,
                            location: widget.location,
                            playlists: playlists,
                            backdropOpacity: effectiveBackdropOpacity,
                            bottomPadding: showPlayerBar ? 96 : 0,
                            onToggle: canExpand
                                ? () => setState(
                                    () => _sidebarUserExpanded =
                                        !sidebarExpanded,
                                  )
                                : null,
                            onNavigate: _navigateTo,
                            onCreatePlaylist: () =>
                                unawaited(_createPlaylist()),
                            onImportOnlinePlaylist: () =>
                                _navigateTo('/playlists/import'),
                            onImportLxPlaylist: _importingLx
                                ? null
                                : () => unawaited(_importLxPlaylist()),
                            lxImportLabel: _importingLx
                                ? _lxImportProgress ?? '正在导入'
                                : '洛雪导入',
                            onUpdatePlaylist: (playlist) =>
                                unawaited(_updatePlaylist(playlist)),
                            updatingPlaylistIds: _updatingPlaylistIds,
                            onRenamePlaylist: (playlist) =>
                                unawaited(_renamePlaylist(playlist)),
                            onDeletePlaylist: (playlist) =>
                                unawaited(_deletePlaylist(playlist)),
                            onReorderPlaylists: (oldIndex, newIndex) =>
                                unawaited(
                                  ref
                                      .read(localPlaylistsProvider.notifier)
                                      .reorder(oldIndex, newIndex),
                                ),
                          ),
                          Expanded(
                            child: ColoredBox(
                              key: const ValueKey('desktop-content-surface'),
                              color: contentSurfaceBg,
                                child: immersiveDetailTopBar
                                    ? Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          ClipRect(
                                            child: DesktopShellDepthContent(
                                              progress: _playerReveal,
                                              child: RepaintBoundary(
                                                child: widget.child,
                                              ),
                                            ),
                                          ),
                                          Positioned(
                                            top: 0,
                                            right: 0,
                                            width:
                                                DesktopWindowService.isSupported
                                                ? 138
                                                : 0,
                                            height: _desktopTitleBarHeight,
                                            child: const DesktopTitleBar(
                                              height: _desktopTitleBarHeight,
                                            ),
                                          ),
                                        ],
                                      )
                                    : Column(
                                        children: [
                                          DesktopTitleBar(
                                            height: _desktopTitleBarHeight,
                                            trailing: showLibraryRefresh
                                                ? Tooltip(
                                                    message: '刷新当前音乐库',
                                                    waitDuration:
                                                        const Duration(
                                                          milliseconds: 500,
                                                        ),
                                                    child: IconButton(
                                                      key: const ValueKey(
                                                        'desktop-refresh-library-button',
                                                      ),
                                                      icon: _refreshingLibrary
                                                          ? SizedBox(
                                                              width: 14,
                                                              height: 14,
                                                              child: CircularProgressIndicator(
                                                                strokeWidth:
                                                                    1.8,
                                                                color: Theme.of(
                                                                  context,
                                                                ).colorScheme.onSurface,
                                                              ),
                                                            )
                                                          : GlyphIcon(
                                                              prism_glyphs
                                                                  .AppGlyphs
                                                                  .refresh,
                                                              size: 16,
                                                              color:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .colorScheme
                                                                      .onSurface
                                                                      .withValues(
                                                                        alpha:
                                                                            0.78,
                                                                      ),
                                                            ),
                                                      constraints:
                                                          const BoxConstraints.tightFor(
                                                            width: 30,
                                                            height: 30,
                                                          ),
                                                      padding: EdgeInsets.zero,
                                                      onPressed:
                                                          _refreshingLibrary
                                                          ? null
                                                          : () => unawaited(
                                                              _refreshLocalLibrary(),
                                                            ),
                                                    ),
                                                  )
                                                : null,
                                          ),
                                          Expanded(
                                            child: ClipRect(
                                              child: DesktopShellDepthContent(
                                                progress: _playerReveal,
                                                child: RepaintBoundary(
                                                  child: widget.child,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ],
                        ),
                        DesktopShellDepthScrim(
                          progress: _playerReveal,
                          dark: prismScheme.brightness == Brightness.dark,
                        ),
                        DesktopPlayerSurfaceOverlay(
                          mounted: _playerLayerMounted,
                          transition: _transition,
                          lyricsProgress: _lyricsReveal,
                          isPlayer: isPlayer,
                          settlingClosed: _settleTarget == 0,
                          returnLocation: _playerReturnLocation,
                          titleBarHeight: _desktopTitleBarHeight,
                          capsuleFillColor: capsuleFillColor,
                          onDismissRequested: _dismissPlayer,
                        ),
                        // Single unified floating bottom player capsule shared
                        // by both the main shell and the immersive full player.
                        if (showPlayerBar)
                          Positioned(
                            key: const ValueKey('desktop-shell-capsule'),
                            left: 24,
                            right: 24,
                            bottom: 24,
                            child: Center(
                              child: DesktopFloatingPlayerCapsule(
                                key: _desktopCapsuleKey,
                                inFullPlayer: isPlayer,
                                onOpenPlayer: _openPlayer,
                                onDismissPlayer: _dismissPlayer,
                              ),
                            ),
                          ),
                        DesktopPlayerSharedDiscLayer(transition: _transition),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
