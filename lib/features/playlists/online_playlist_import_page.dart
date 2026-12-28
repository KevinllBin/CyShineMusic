import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/api/music_api.dart';
import '../../core/models/enums.dart';
import '../../core/models/music_info.dart';
import '../../core/models/playlist_info.dart';
import '../../core/ui/app_toast.dart';
import '../../core/ui/car_display_layout.dart';
import '../shell/shell_bottom_area.dart';
import '../shell/widgets/scrolling_page_header.dart';
import '../downloads/download_progress.dart';
import '../music_sources/music_source_action_guard.dart';
import '../player/player_controller.dart';
import '../search/widgets/quality_picker_sheet.dart';
import '../search/widgets/search_result_tile.dart';
import 'playlist_cover_image.dart';
import 'playlist_store.dart';
import 'widgets/add_music_to_playlist.dart';
import 'widgets/online_playlist_import_form.dart';

class _OnlinePlaylistDraft {
  const _OnlinePlaylistDraft({
    this.input = '',
    this.source = MusicSource.all,
    this.playlist,
  });

  final String input;
  final MusicSource source;
  final PlaylistInfo? playlist;
}

final _onlinePlaylistDraftProvider = StateProvider<_OnlinePlaylistDraft>(
  (ref) => const _OnlinePlaylistDraft(),
);

class OnlinePlaylistImportPage extends ConsumerStatefulWidget {
  const OnlinePlaylistImportPage({super.key});

  @override
  ConsumerState<OnlinePlaylistImportPage> createState() =>
      _OnlinePlaylistImportPageState();
}

class _OnlinePlaylistImportPageState
    extends ConsumerState<OnlinePlaylistImportPage> {
  final TextEditingController _inputController = TextEditingController();
  MusicSource _source = MusicSource.all;
  PlaylistInfo? _playlist;
  String? _error;
  bool _loading = false;
  bool _saving = false;
  Object? _requestToken;

  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(_onlinePlaylistDraftProvider);
    _inputController.text = draft.input;
    _source = draft.source;
    _playlist = draft.playlist;
  }

  @override
  void dispose() {
    _requestToken = null;
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playlist = _playlist;
    final constraints = CarDisplayLayout.contentConstraints(
      context,
      maxWidth: 1024,
    );
    final insets = EdgeInsets.symmetric(horizontal: _isDesktop ? 28 : 16);
    final bottom = ShellBottomArea.contentPadding(context, 120);
    Widget content(Widget child) => Center(
      child: ConstrainedBox(constraints: constraints, child: child),
    );

    return Scaffold(
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          const SliverToBoxAdapter(child: ScrollHeaderSpacer()),
          SliverPadding(
            padding: insets.copyWith(top: 4),
            sliver: SliverToBoxAdapter(
              child: content(
                OnlinePlaylistImportForm(
                  controller: _inputController,
                  source: _source,
                  loading: _loading,
                  saving: _saving,
                  onSourceChanged: (source) {
                    setState(() {
                      _source = source;
                      _playlist = null;
                      _error = null;
                    });
                    _rememberDraft();
                  },
                  onInputChanged: _handleInputChanged,
                  onPaste: _pasteInput,
                  onClear: _clearInput,
                  onParse: _parse,
                ),
              ),
            ),
          ),
          if (playlist == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottom),
                child: _ImportStatus(
                  loading: _loading,
                  error: _error,
                  onRetry: _parse,
                ),
              ),
            )
          else ...[
            SliverPadding(
              padding: insets.copyWith(top: 16),
              sliver: SliverToBoxAdapter(
                child: content(
                  _ParsedPlaylistHeader(
                    playlist: playlist,
                    saving: _saving,
                    onSave: _savePlaylist,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: insets.copyWith(top: 12, bottom: bottom),
              sliver: SliverList.builder(
                itemCount: playlist.tracks.length,
                itemBuilder: (context, index) {
                  final music = playlist.tracks[index];
                  return content(
                    _OnlineTrackTile(
                      music: music,
                      onDownload: () => showQualityPickerSheet(context, music),
                      onPlay: () => _play(music),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pasteInput() async {
    try {
      final text = (await Clipboard.getData(
        Clipboard.kTextPlain,
      ))?.text?.trim();
      if (!mounted || _inputController.text.isNotEmpty || _loading || _saving) {
        return;
      }
      if (text == null || text.isEmpty) {
        showAppToast(context, '剪贴板中没有文字', type: AppToastType.warning);
        return;
      }
      _inputController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _handleInputChanged(text);
    } on PlatformException {
      if (!mounted) return;
      showAppToast(context, '无法读取剪贴板', type: AppToastType.error);
    }
  }

  Future<void> _parse() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final input = _inputController.text.trim();
    if (input.isEmpty) {
      showAppToast(context, '请输入歌单链接或 ID', type: AppToastType.warning);
      return;
    }
    final request = Object();
    _requestToken = request;
    setState(() {
      _loading = true;
      _playlist = null;
      _error = null;
    });
    _rememberDraft();
    try {
      final playlist = await ref
          .read(musicApiProvider)
          .parsePlaylist(input: input, source: _source);
      if (!mounted || !identical(_requestToken, request)) return;
      setState(() {
        _loading = false;
        _playlist = playlist;
      });
      _rememberDraft();
    } catch (error) {
      if (!mounted || !identical(_requestToken, request)) return;
      setState(() {
        _loading = false;
        _error = describeDioError(error);
      });
      _rememberDraft();
    }
  }

  Future<void> _savePlaylist() async {
    final playlist = _playlist;
    if (playlist == null || _saving) return;
    setState(() => _saving = true);
    try {
      final local = await ref
          .read(localPlaylistsProvider.notifier)
          .importOnline(playlist);
      if (!mounted) return;
      showAppToast(context, '歌单已保存到本地', type: AppToastType.success);
      ref.read(_onlinePlaylistDraftProvider.notifier).state =
          const _OnlinePlaylistDraft();
      context.go(
        _isDesktop
            ? '/playlists/${local.id}'
            : Uri(
                path: '/playlists/${local.id}',
                queryParameters: const {'from': 'manage'},
              ).toString(),
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '保存失败：$error', type: AppToastType.error);
      setState(() => _saving = false);
    }
  }

  Future<void> _play(MusicInfo music) async {
    final available = await ensureOnlineMusicSourcesAvailable(context, [
      music.source,
    ]);
    if (!available || !mounted) return;
    await ref.read(playerControllerProvider.notifier).playFromMusic(music);
  }

  void _clearInput() {
    _requestToken = null;
    _inputController.clear();
    setState(() {
      _playlist = null;
      _error = null;
    });
    ref.read(_onlinePlaylistDraftProvider.notifier).state =
        _OnlinePlaylistDraft(source: _source);
  }

  void _handleInputChanged(String _) {
    if (_playlist != null || _error != null) {
      setState(() {
        _playlist = null;
        _error = null;
      });
    }
    _rememberDraft();
  }

  void _rememberDraft() {
    ref
        .read(_onlinePlaylistDraftProvider.notifier)
        .state = _OnlinePlaylistDraft(
      input: _inputController.text,
      source: _source,
      playlist: _playlist,
    );
  }
}

class _ParsedPlaylistHeader extends StatelessWidget {
  const _ParsedPlaylistHeader({
    required this.playlist,
    required this.saving,
    required this.onSave,
  });

  final PlaylistInfo playlist;
  final bool saving;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final summary = Row(
      spacing: 14,
      children: [
        _OnlinePlaylistCover(url: playlist.coverUrl),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                playlist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: prism.AppTextStyle.headline.of(context),
              ),
              Text(
                [
                  playlist.source.label,
                  '${playlist.tracks.length} 首',
                  if (playlist.creator?.trim().isNotEmpty == true)
                    playlist.creator!.trim(),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: prism.AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
    final save = prism.FilledButton.icon(
      onPressed: saving ? null : onSave,
      style: const prism.ButtonStyle(
        shape: prism.AppShape.md,
        minimumSize: Size(0, 48),
      ),
      icon: saving
          ? const prism.ActivityIndicator(size: 18)
          : const GlyphIcon(AppGlyphs.cloudDownload, size: 20),
      label: Text(saving ? '保存中' : '保存到本地歌单'),
    );
    return prism.Card(
      inert: true,
      shape: prism.AppShape.xl,
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final saveLabelWidth = MediaQuery.textScalerOf(context).scale(15) * 7;
          if (constraints.maxWidth >= 396 + saveLabelWidth) {
            return Row(
              spacing: 16,
              children: [
                Expanded(child: summary),
                save,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [summary, save],
          );
        },
      ),
    );
  }
}

class _OnlinePlaylistCover extends StatelessWidget {
  const _OnlinePlaylistCover({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: 76,
      height: 76,
      color: scheme.secondaryContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.queue_music_rounded,
        color: scheme.onSecondaryContainer,
        size: 32,
      ),
    );
    return PlaylistCoverImage(
      url: url,
      size: 76,
      radius: 20,
      placeholder: placeholder,
    );
  }
}

class _OnlineTrackTile extends ConsumerWidget {
  const _OnlineTrackTile({
    required this.music,
    required this.onDownload,
    required this.onPlay,
  });

  final MusicInfo music;
  final VoidCallback onDownload;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = ref.watch(
      downloadProgressProvider.select(
        (value) => value.latestTaskForMusic(music.id),
      ),
    );
    return SearchResultTile(
      music: music,
      onDownload: onDownload,
      onAddToPlaylist: () => showAddMusicToPlaylist(context, ref, music),
      onPlay: onPlay,
      downloadTask: task,
    );
  }
}

enum _ImportIllustration implements prism.Illustration {
  idle(AppGlyphs.cloudDownload, false),
  error(AppGlyphs.warning, true);

  const _ImportIllustration(this.glyph, this.isError);

  @override
  final Glyph glyph;
  @override
  final bool isError;
}

class _ImportStatus extends StatelessWidget {
  const _ImportStatus({
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Center(
        child: prism.ActivityIndicator.page(semanticLabel: '正在读取歌单'),
      );
    }
    final message = error;
    if (message == null) {
      return const prism.NullStatus(
        illustration: _ImportIllustration.idle,
        label: '粘贴歌单链接或完整分享文字',
        description: '只输入歌单 ID 时，请先选择来源平台',
      );
    }
    return prism.NullStatus(
      illustration: _ImportIllustration.error,
      label: '无法解析歌单',
      description: message,
      action: prism.TonalButton(
        onPressed: onRetry,
        glyph: AppGlyphs.refresh,
        label: '重试',
      ),
    );
  }
}
