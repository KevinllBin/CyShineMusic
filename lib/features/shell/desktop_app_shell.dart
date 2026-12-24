import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:file_picker/file_picker.dart';

import '../../core/app_info.dart';
import '../../core/services/app_font_service.dart';
import '../../core/services/desktop_window_service.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_toast.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../player/desktop_lyrics.dart';
import '../player/desktop_smtc_sync.dart';
import '../player/player_controller.dart';
import '../player/widgets/desktop_player_controls.dart';
import '../player/widgets/player_control_color.dart';
import '../playlists/lx_playlist_import.dart';
import '../playlists/online_playlist_updater.dart';
import '../playlists/playlist_cover_resolver.dart';
import '../playlists/playlist_models.dart';
import '../playlists/playlist_name_dialog.dart';
import '../playlists/playlist_store.dart';
import '../search/search_toolbar_state.dart';
import '../songs/local_song_scan_cache.dart';
import 'desktop_shortcuts.dart';
import 'desktop_volume_provider.dart';
import 'player_pull_scope.dart';
import 'player_transition.dart';
import 'shell_bottom_area.dart';
import 'shell_navigation.dart';
import 'shell_route_utils.dart';
import 'widgets/desktop_floating_player_capsule.dart';
import 'widgets/desktop_bottom_player_bar.dart';
import 'widgets/desktop_player_transition_layer.dart';
import 'widgets/desktop_sidebar.dart';
import 'widgets/desktop_title_bar.dart';
import 'widgets/desktop_window_visibility.dart';
import 'widgets/periodic_turns_animation.dart';

const _desktopTitleBarHeight = 36.0;
const _windowsLightPage = Color(0xFFF8F8F8);
const _windowsLightSidebar = Color(0xFFF3F3F3);
const _taskbarProgressSteps = 400;
const _kCapsuleDiscInterval = Duration(
  milliseconds: 50,
); // 20 FPS for 48dp disc
const _kStageDiscInterval = Duration(milliseconds: 25); // 40 FPS for stage disc
const _kFlightDiscInterval = Duration(milliseconds: 16); // 60 FPS during flight

/// Minimalist FlClash-inspired Prism UI desktop shell for Windows / macOS /
/// Linux.
///
/// Features a full-height Prism [prism.NavigationSidebar] on `chromeSurface`
/// (with native Windows Mica/Blur backdrop when available, draggable top logo
/// strip, elastic selection indicator, animated vector glyphs, and
/// compact-window overlay mode) paired side-by-side with a full-height
/// `SurfaceLevel.page` content canvas whose seamless top bar hosts the Windows
/// 11 caption glyphs, a selectable bottom player bar, and an immersive flowing
/// light player overlay.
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
    with TickerProviderStateMixin, WidgetsBindingObserver {
  bool? _sidebarUserExpanded;
  bool _canExpandSidebar = true;
  bool _playerLayerMounted = false;
  bool _windowVisible = DesktopWindowService.isWindowVisibleSync;
  bool _appLifecycleVisible = true;
  bool _disableAnimations = false;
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
  bool? _lastAudioFileAssociation;
  ProviderSubscription<PlayerState>? _lyricsPlayer;
  late final _desktopLyrics = DesktopLyricsSync((message) {
    if (!mounted) return;
    ref.read(desktopLyricsProvider.notifier).update(enabled: false);
    showAppToast(context, message, type: AppToastType.error);
  });
  late final _smtcSync = DesktopSmtcSync();
  String? _lastWindowTitle;
  (bool, bool, bool, bool, int, int)? _lastTaskbarSignature;
  String _playerReturnLocation = '/songs';
  final _playerBarKey = GlobalKey<DesktopFloatingPlayerCapsuleState>();
  final _sidebarKey = GlobalKey<prism.NavigationSidebarState>();

  late final AnimationController _playerReveal;
  late final AnimationController _lyricsReveal;
  late final PeriodicTurnsAnimation _coverRotation;
  late final PlayerTransition _transition;
  late final PlayerPullGestures _pullGestures;
  bool _lyricsRevealPending = false;
  int _revealGeneration = 0;
  double? _settleTarget;

  bool get _uiActive => _windowVisible && _appLifecycleVisible;

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appLifecycleVisible = _isLifecycleVisible(
      WidgetsBinding.instance.lifecycleState,
    );
    _windowVisible = DesktopWindowService.isWindowVisibleSync;
    DesktopWindowService.windowVisibleListenable.addListener(
      _handleWindowVisibilityChanged,
    );
    unawaited(DesktopWindowService.enableFrameless());
    unawaited(DesktopWindowService.isWindowVisible());
    ref.read(desktopShortcutsProvider);
    DesktopWindowService.onHotKey = _handleGlobalShortcut;
    DesktopWindowService.onMediaKey = _handleMediaKey;
    DesktopWindowService.onMediaSeek = _handleMediaSeek;
    DesktopWindowService.addTrayActionListener(_handleTrayAction);
    DesktopWindowService.addTaskbarActionListener(_handleTrayAction);
    if (DesktopWindowService.isSupported) {
      DesktopWindowService.onLyricsAction = _handleLyricsAction;
      ref.listenManual(
        playerControllerProvider,
        (_, player) => _syncSmtc(player),
        fireImmediately: true,
      );
      ref.listenManual(
        playerArtworkProvider,
        (_, artwork) => _syncSmtc(ref.read(playerControllerProvider), artwork),
      );
      // The tray, taskbar, and overlay must update without a Flutter build when
      // the main window is minimized or hidden.
      ref.listenManual(
        playerControllerProvider.select(
          (s) => (
            s.playing,
            s.hasTrack,
            s.canPlayPrevious,
            s.canPlayNext,
            s.track?.title,
            s.track?.artist,
          ),
        ),
        (_, _) => _syncTray(),
      );
      ref.listenManual(
        playerControllerProvider.select(_selectTaskbarPlayback),
        (_, _) => _syncTaskbarPlayback(ref.read(playerControllerProvider)),
        fireImmediately: true,
      );
      ref.listenManual(
        appFontSettingsProvider.select((s) => (s.preset, s.systemFontFamily)),
        (_, _) => _syncLyrics(),
      );
      ref.listenManual(desktopLyricsProvider, (previous, next) {
        if (previous?.enabled != next.enabled ||
            previous?.locked != next.locked) {
          _syncTray();
        }
        if (next.enabled) {
          _lyricsPlayer ??= ref.listenManual(
            playerControllerProvider,
            (_, player) => _syncLyrics(player),
          );
          _syncLyrics();
        } else {
          _lyricsPlayer?.close();
          _lyricsPlayer = null;
          _desktopLyrics.close();
        }
      }, fireImmediately: true);
    }
    final startsOnPlayer = widget.location == '/player';
    // Keep the full player stage laid out from the first desktop frame. The
    // startup gate keeps it offscreen while its artwork, lyrics and transition
    // endpoints settle, so opening the capsule never mounts that tree on the
    // click frame.
    _playerLayerMounted = true;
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
    _coverRotation = PeriodicTurnsAnimation(
      period: const Duration(seconds: 24),
    );
    _transition = PlayerTransition(
      progress: _playerReveal,
      rotation: _coverRotation.animation,
      translateMiniCoverWithProgress: false,
    );
    _syncCoverRotation();
    _pullGestures = PlayerPullGestures(
      onWarm: _warmPlayerLayer,
      onStart: ({bool fromPlayer = false}) {},
      onUpdate: (_) {},
      onEnd: (_) {},
      onCancel: _cancelPlayerWarmup,
      onOpen: _openPlayer,
      onClose: _dismissPlayer,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_disableAnimations != disableAnimations) {
      _disableAnimations = disableAnimations;
      _syncCoverRotation();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isLifecycleVisible(state);
    if (_appLifecycleVisible == visible) return;
    setState(() => _appLifecycleVisible = visible);
    _syncCoverRotation();
  }

  void _handleWindowVisibilityChanged() {
    final visible = DesktopWindowService.isWindowVisibleSync;
    if (_windowVisible == visible) return;
    if (!mounted) return;
    setState(() => _windowVisible = visible);
    _syncCoverRotation();
    if (visible) {
      _lastTaskbarSignature = null;
      _syncTaskbarPlayback(ref.read(playerControllerProvider));
    }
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
    WidgetsBinding.instance.removeObserver(this);
    DesktopWindowService.windowVisibleListenable.removeListener(
      _handleWindowVisibilityChanged,
    );
    if (DesktopWindowService.onHotKey == _handleGlobalShortcut) {
      DesktopWindowService.onHotKey = null;
    }
    if (DesktopWindowService.onMediaKey == _handleMediaKey) {
      DesktopWindowService.onMediaKey = null;
    }
    if (DesktopWindowService.onMediaSeek == _handleMediaSeek) {
      DesktopWindowService.onMediaSeek = null;
    }
    _smtcSync.dispose();
    if (DesktopWindowService.onLyricsAction == _handleLyricsAction) {
      DesktopWindowService.onLyricsAction = null;
      _desktopLyrics.close();
    }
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
      await cache.refresh(directories: directories, forceReloadMetadata: true);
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
        showAppToast(context, '音乐库已刷新（共 $count 首）', type: AppToastType.success);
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
        _uiActive &&
        !_disableAnimations &&
        ref.read(playerControllerProvider).playing &&
        !ref.read(settingsProvider).squareAlbumCoverEnabled;
    final reveal = _playerReveal.value;
    final Duration interval;
    if (reveal > 0 && reveal < 1) {
      interval = _kFlightDiscInterval;
    } else if (reveal >= 1) {
      interval = _kStageDiscInterval;
    } else {
      interval = _kCapsuleDiscInterval;
    }
    _coverRotation.sync(active: rotate, interval: interval);
  }

  void _warmPlayerLayer() {
    if (_playerLayerMounted || !_uiActive || _settleTarget != null) return;
    // Only the capsule's open target requests this. Its press gives the
    // hidden, ticker-disabled stage a head start before the click completes.
    setState(() => _playerLayerMounted = true);
  }

  void _cancelPlayerWarmup() {
    if (_playerLayerMounted &&
        _settleTarget == null &&
        _playerReveal.isDismissed) {
      setState(() => _playerLayerMounted = false);
    }
  }

  void _openPlayer() {
    unawaited(_commitOpen());
  }

  void _dismissPlayer([String? target]) {
    unawaited(_commitClose(destination: target));
  }

  void _handlePlayerRevealChanged() {
    _syncCoverRotation();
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
    // For a click shorter than a frame, measure after the spring's initial
    // zero-progress layout. The first moving frame will have both endpoints.
    if (needsMount || _transition.fullCoverKey.currentContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _revealGeneration) {
          _transition.capture(refreshSource: true);
        }
      });
    } else {
      _transition.capture(refreshSource: true);
    }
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
    setState(() {
      _playerLayerMounted = false;
      _settleTarget = null;
    });
    _syncCoverRotation();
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

  Future<void> _exportLxPlaylist(LocalPlaylist playlist) async {
    try {
      final result = encodeLxPlaylistFile(playlist);
      final bytes = Uint8List.fromList(result.bytes);
      var path = await FilePicker.platform.saveFile(
        dialogTitle: '导出洛雪歌单',
        fileName: '${playlist.name}.lxmc',
        type: FileType.custom,
        allowedExtensions: const ['lxmc'],
        bytes: Platform.isAndroid || Platform.isIOS ? bytes : null,
      );
      if (path == null || path.isEmpty || !mounted) return;
      if (!Platform.isAndroid && !Platform.isIOS) {
        if (!path.toLowerCase().endsWith('.lxmc')) path = '$path.lxmc';
        await File(path).writeAsBytes(bytes, flush: true);
      }
      if (!mounted) return;
      final skipped = result.skippedTrackCount;
      final suffix = skipped > 0 ? '，跳过 $skipped 首本地歌曲' : '';
      showAppToast(
        context,
        '已导出“${playlist.name}”，共 ${result.exportedTrackCount} 首$suffix',
        type: AppToastType.success,
      );
    } on LxPlaylistImportException catch (error) {
      if (mounted) {
        showAppToast(context, error.message, type: AppToastType.warning);
      }
    } catch (error) {
      if (mounted) {
        showAppToast(context, '导出洛雪歌单失败：$error', type: AppToastType.error);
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

  void _handleGlobalShortcut(int code) {
    if (!mounted) return;
    final action = ref
        .read(desktopShortcutsProvider.notifier)
        .globalAction(code);
    if (action != null) _runShortcut(action);
  }

  void _handleMediaKey(String key) {
    if (!mounted) return;
    switch (key) {
      case 'previous':
        _runShortcut(DesktopAction.previous);
      case 'playPause':
        _runShortcut(DesktopAction.playPause);
      case 'play':
        if (!ref.read(playerControllerProvider).playing) {
          _runShortcut(DesktopAction.playPause);
        }
      case 'pause':
        if (ref.read(playerControllerProvider).playing) {
          _runShortcut(DesktopAction.playPause);
        }
      case 'next':
        _runShortcut(DesktopAction.next);
      case 'stop':
        _runShortcut(DesktopAction.stop);
    }
  }

  void _handleMediaSeek(int positionMs) {
    if (!mounted) return;
    final playerState = ref.read(playerControllerProvider);
    if (!playerState.hasTrack || playerState.duration <= Duration.zero) return;
    final targetMs = positionMs.clamp(0, playerState.duration.inMilliseconds);
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .seek(Duration(milliseconds: targetMs)),
    );
  }

  void _syncSmtc([PlayerState? player, ImageProvider? artwork]) {
    _smtcSync.sync(
      player ?? ref.read(playerControllerProvider),
      artwork: artwork ?? ref.read(playerArtworkProvider),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event.synthesized ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final mediaAction = switch (event.logicalKey) {
      LogicalKeyboardKey.mediaTrackPrevious => DesktopAction.previous,
      LogicalKeyboardKey.mediaPlayPause => DesktopAction.playPause,
      LogicalKeyboardKey.mediaPlay => DesktopAction.playPause,
      LogicalKeyboardKey.mediaPause => DesktopAction.playPause,
      LogicalKeyboardKey.mediaTrackNext => DesktopAction.next,
      LogicalKeyboardKey.mediaStop => DesktopAction.stop,
      _ => null,
    };
    final key = DesktopKey.fromEvent(event);
    if (key == null) {
      if (mediaAction == null || DesktopWindowService.isSupported) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent) _runShortcut(mediaAction);
      return KeyEventResult.handled;
    }
    final slot = ref.read(desktopShortcutsProvider).owner(key);
    if (slot != null) {
      if (slot.global || _isTextInputFocused()) {
        return KeyEventResult.ignored;
      }
      if (event is KeyRepeatEvent && !slot.action.repeat) {
        return KeyEventResult.handled;
      }
      return _runShortcut(slot.action)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    // On Windows, leave unbound media keys unhandled so WM_KEYDOWN/WM_KEYUP
    // bubbles to DefWindowProc -> WM_APPCOMMAND -> Windows Shell SMTC OSD.
    if (mediaAction == null || DesktopWindowService.isSupported) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      _runShortcut(mediaAction);
    }
    return KeyEventResult.handled;
  }

  bool _runShortcut(DesktopAction action) {
    switch (action) {
      case DesktopAction.playPause:
        final controller = ref.read(playerControllerProvider.notifier);
        final ended =
            ref.read(playerControllerProvider).processingState ==
            PlayerProcessingState.completed;
        unawaited(ended ? controller.replay() : controller.toggle());
      case DesktopAction.previous:
        unawaited(ref.read(playerControllerProvider.notifier).playPrevious());
      case DesktopAction.next:
        unawaited(ref.read(playerControllerProvider.notifier).playNext());
      case DesktopAction.stop:
        unawaited(ref.read(playerControllerProvider.notifier).stopPlayback());
      case DesktopAction.forward:
        _seekRelative(const Duration(seconds: 5));
      case DesktopAction.rewind:
        _seekRelative(const Duration(seconds: -5));
      case DesktopAction.volumeUp:
        ref.read(desktopVolumeProvider.notifier).adjustVolume(0.05);
      case DesktopAction.volumeDown:
        ref.read(desktopVolumeProvider.notifier).adjustVolume(-0.05);
      case DesktopAction.mute:
        ref.read(desktopVolumeProvider.notifier).toggleMute();
      case DesktopAction.window:
        unawaited(
          DesktopWindowService.isWindowVisibleSync
              ? DesktopWindowService.hideToTray()
              : DesktopWindowService.showWindow(),
        );
      case DesktopAction.lyrics:
        final hidden = ref.read(desktopPlayerHideLyricsProvider.notifier);
        hidden.state = !hidden.state;
      case DesktopAction.desktopLyrics:
        ref.read(desktopLyricsProvider.notifier).toggle();
      case DesktopAction.desktopLyricsLock:
        ref.read(desktopLyricsProvider.notifier).toggleLock();
      case DesktopAction.back:
        if (widget.location == '/player') {
          _dismissPlayer();
        } else if (_sidebarKey.currentState?.isOverlayOpen == true) {
          _sidebarKey.currentState?.closeOverlay();
        } else if (context.canPop()) {
          context.pop();
        } else {
          return false;
        }
      case DesktopAction.search:
        _navigateTo('/search');
        ref.read(desktopSearchFocusTickProvider.notifier).state++;
      case DesktopAction.refresh:
        unawaited(_refreshLocalLibrary());
      case DesktopAction.sidebar:
        if (_canExpandSidebar) {
          setState(
            () => _sidebarUserExpanded = !(_sidebarUserExpanded ?? true),
          );
        } else {
          _sidebarKey.currentState?.toggle();
        }
      case DesktopAction.queue:
        _playerBarKey.currentState?.toggleQueuePopup();
    }
    return true;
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

  void _syncLyrics([PlayerState? player]) {
    final options = ref.read(desktopLyricsProvider);
    if (!options.enabled) return;
    final font = ref.read(appFontSettingsProvider);
    _desktopLyrics.sync(
      player ?? ref.read(playerControllerProvider),
      options,
      font.preset == AppFontPreset.systemInstalled
          ? font.systemFontFamily ?? ''
          : '',
      artwork: ref.read(playerArtworkProvider),
    );
  }

  void _handleLyricsAction(String action) {
    if (!mounted) return;
    final notifier = ref.read(desktopLyricsProvider.notifier);
    if (action.startsWith('size:')) {
      final size = int.tryParse(action.substring(5));
      if (size != null) notifier.update(fontSize: size);
      return;
    }
    switch (action) {
      case 'progress_on':
      case 'progress_off':
        _desktopLyrics.setNeedsProgress(action == 'progress_on');
      case 'close':
        notifier.update(enabled: false);
      case 'lock':
        notifier.update(locked: true);
      case 'unlock':
        notifier.update(locked: false);
      case 'color':
        notifier.cycleColor();
      case 'align':
        notifier.cycleAlignment();
      case 'stroke':
        notifier.toggleStroke();
      case 'smaller':
      case 'larger':
        final size = ref.read(desktopLyricsProvider).fontSize;
        notifier.update(fontSize: size + (action == 'larger' ? 2 : -2));
      case 'toggle_play':
        _runShortcut(DesktopAction.playPause);
      case 'previous':
      case 'next':
        _handleTrayAction(action);
    }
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
      case 'desktop_lyrics':
        _runShortcut(DesktopAction.desktopLyrics);
      case 'desktop_lyrics_lock':
        _runShortcut(DesktopAction.desktopLyricsLock);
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

  void _syncAudioFileAssociation(bool enabled) {
    if (!DesktopWindowService.isSupported ||
        _lastAudioFileAssociation == enabled) {
      return;
    }
    _lastAudioFileAssociation = enabled;
    unawaited(DesktopWindowService.setAudioFileAssociation(enabled));
  }

  void _syncTray() {
    final player = ref.read(playerControllerProvider);
    final lyrics = ref.read(desktopLyricsProvider);
    final cleanTitle = player.track?.title.trim() ?? '';
    final cleanArtist = player.track?.artist.trim() ?? '';

    final summary = !player.hasTrack || cleanTitle.isEmpty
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
        label: player.playing ? '暂停' : '播放',
        enabled: player.hasTrack,
      ),
      DesktopTrayMenuItem(
        id: 'previous',
        label: '上一首',
        enabled: player.canPlayPrevious,
      ),
      DesktopTrayMenuItem(
        id: 'next',
        label: '下一首',
        enabled: player.canPlayNext,
      ),
      const DesktopTrayMenuItem.separator(),
      DesktopTrayMenuItem(
        id: 'desktop_lyrics',
        label: lyrics.enabled ? '隐藏桌面歌词' : '显示桌面歌词',
      ),
      if (lyrics.enabled)
        DesktopTrayMenuItem(
          id: 'desktop_lyrics_lock',
          label: lyrics.locked ? '解锁桌面歌词' : '锁定桌面歌词（鼠标穿透）',
        ),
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

    final showPlayerBar = ref.watch(
      playerControllerProvider.select((s) => s.hasTrack || s.loading),
    );
    final useDesktopBottomPlayerBar = ref.watch(
      settingsProvider.select(
        (settings) => settings.navigationMode == AppNavigationMode.native,
      ),
    );
    final barInset = useDesktopBottomPlayerBar ? 0.0 : 24.0;
    final bottomExtent = !showPlayerBar
        ? 20.0
        : useDesktopBottomPlayerBar
        ? kDesktopBottomPlayerBarHeight
        : 104.0;
    final sidebarBlur = ref.watch(
      settingsProvider.select((s) => s.desktopSidebarBlur),
    );
    final minimizeOnExit = ref.watch(
      settingsProvider.select((s) => s.desktopMinimizeOnExit),
    );
    final audioFileAssociation = ref.watch(
      settingsProvider.select((s) => s.desktopAudioFileAssociation),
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
    final prismTheme = prism.Theme.of(context);
    final prismScheme = prismTheme.colorScheme;
    final capsuleFillColor = DesktopFloatingPlayerCapsule.shellFill(
      prismScheme,
      docked: useDesktopBottomPlayerBar,
    );
    _syncBackdrop(prismScheme, enabled: sidebarBlur);
    _syncMinimizeOnExit(minimizeOnExit);
    _syncAudioFileAssociation(audioFileAssociation);
    final effectiveBackdropOpacity = sidebarBlur ? _backdropOpacity : null;
    final pageBg = prism.SurfaceLevel.page.colorOf(prismScheme);
    final theme = Theme.of(context);
    final windowsLight =
        theme.platform == TargetPlatform.windows &&
        theme.brightness == Brightness.light;
    // The header reads surface while Search and Downloads use the scaffold.
    final workspaceTheme = windowsLight
        ? theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(surface: _windowsLightPage),
            scaffoldBackgroundColor: _windowsLightPage,
          )
        : theme;
    // Only the sidebar (including its compact overlay) needs lighter chrome.
    final sidebarTheme = windowsLight
        ? prismTheme.copyWith(
            colorScheme: prismScheme.copyWith(
              surfaceContainerHighest: _windowsLightSidebar,
            ),
          )
        : prismTheme;
    final materialScheme = workspaceTheme.colorScheme;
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

    final sidebarKey = ref.watch(
      desktopShortcutsProvider.select((s) => s.local(DesktopAction.sidebar)),
    );
    return DesktopWindowVisibility(
      visible: _uiActive,
      child: TickerMode(
        enabled: _uiActive,
        child: Focus(
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: PlayerTransitionScope(
            transition: _transition,
            child: PlayerPullScope(
              gestures: _pullGestures,
              child: ShellBottomArea(
                navigationMode: useDesktopBottomPlayerBar
                    ? AppNavigationMode.native
                    : AppNavigationMode.floatingCapsule,
                extent: bottomExtent,
                floatingExtent: bottomExtent,
                child: Scaffold(
                  backgroundColor: effectiveBackdropOpacity != null
                      ? Colors.transparent
                      : pageBg,
                  body: LayoutBuilder(
                    builder: (context, constraints) {
                      final canExpand =
                          constraints.maxWidth >=
                          kDesktopSidebarExpandBreakpoint;
                      _canExpandSidebar = canExpand;
                      final sidebarExpanded =
                          canExpand && (_sidebarUserExpanded ?? true);
                      final workspace = Row(
                        key: const ValueKey('desktop-shell-workspace'),
                        children: [
                          prism.Theme(
                            data: sidebarTheme,
                            child: DesktopSidebar(
                              sidebarKey: _sidebarKey,
                              toggleShortcut: sidebarKey?.label(compact: true),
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
                              bottomPadding: !showPlayerBar
                                  ? 0
                                  : useDesktopBottomPlayerBar
                                  ? kDesktopBottomPlayerBarHeight
                                  : 96,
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
                              onExportLxPlaylist: (playlist) =>
                                  unawaited(_exportLxPlaylist(playlist)),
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
                                              ? DesktopTitleBar
                                                    .windowControlsWidth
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
                                              ? DesktopTitleBarButton(
                                                  key: const ValueKey(
                                                    'desktop-refresh-library-button',
                                                  ),
                                                  tooltip: '刷新当前音乐库',
                                                  onPressed: _refreshingLibrary
                                                      ? null
                                                      : () => unawaited(
                                                          _refreshLocalLibrary(),
                                                        ),
                                                  child: _refreshingLibrary
                                                      ? SizedBox(
                                                          width: 12,
                                                          height: 12,
                                                          child: CircularProgressIndicator(
                                                            strokeWidth: 1.3,
                                                            color:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .colorScheme
                                                                    .onSurface,
                                                          ),
                                                        )
                                                      : const DesktopTitleBarIcon(
                                                          DesktopTitleBarGlyph
                                                              .refresh,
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
                      );
                      return Stack(
                        key: _transition.rootKey,
                        fit: StackFit.expand,
                        children: [
                          AnimatedBuilder(
                            animation: _playerReveal,
                            child: Theme(
                              data: workspaceTheme,
                              child: workspace,
                            ),
                            builder: (context, child) {
                              final covered = _playerReveal.value >= 1.0;
                              return TickerMode(
                                enabled: _uiActive && !covered,
                                child: IgnorePointer(
                                  ignoring: covered,
                                  child: Opacity(
                                    opacity: covered ? 0.0 : 1.0,
                                    child: child,
                                  ),
                                ),
                              );
                            },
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
                          if (showPlayerBar)
                            Positioned(
                              key: ValueKey(
                                useDesktopBottomPlayerBar
                                    ? 'desktop-shell-bottom-player-bar'
                                    : 'desktop-shell-capsule',
                              ),
                              left: barInset,
                              right: barInset,
                              bottom: barInset,
                              child: Center(
                                child: RepaintBoundary(
                                  child: DesktopFloatingPlayerCapsule(
                                    key: _playerBarKey,
                                    docked: useDesktopBottomPlayerBar,
                                    inFullPlayer: isPlayer,
                                    onOpenPlayer: _openPlayer,
                                    onDismissPlayer: _dismissPlayer,
                                  ),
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
      ),
    );
  }
}
