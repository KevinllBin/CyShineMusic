import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/enums.dart';
import '../../../core/models/music_info.dart';
import '../../../core/music_sources/music_source_controller.dart';
import '../../../core/music_sources/music_url_resolver.dart';
import '../../../core/services/download_service.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/widgets/quality_option_tile.dart';
import '../../../core/ui/expressive_download_button.dart';
import '../../music_sources/music_source_action_guard.dart';

Future<void> showQualityPickerSheet(
  BuildContext context,
  MusicInfo music, {
  bool asSheet = false,
}) async {
  final available = await ensureOnlineMusicSourcesAvailable(context, [
    music.source,
  ]);
  if (!available || !context.mounted) return;
  // Only the player cover opts into the nested sheet presentation.
  if (asSheet) {
    await showAppSheet<void>(
      context: context,
      detents: prism.snapSheetDetents,
      neutralSurface: true,
      fitsContent: true,
      floating: true,
      builder: (_) => QualityPickerSheet(
        music: music,
        toastContext: context,
        asSheet: true,
      ),
    );
    return;
  }
  await showAppDialog<void>(
    context: context,
    builder: (_) => QualityPickerSheet(music: music, toastContext: context),
  );
}

class QualityPickerSheet extends ConsumerStatefulWidget {
  const QualityPickerSheet({
    super.key,
    required this.music,
    required this.toastContext,
    this.asSheet = false,
  });

  final MusicInfo music;
  final BuildContext toastContext;
  final bool asSheet;

  @override
  ConsumerState<QualityPickerSheet> createState() => _QualityPickerSheetState();
}

class _QualityPickerSheetState extends ConsumerState<QualityPickerSheet> {
  late Quality _selected;
  bool _submitting = false;
  bool _selectionWasUserChosen = false;

  @override
  void initState() {
    super.initState();
    final list = widget.music.sortedQualities;
    _selected = list.isEmpty ? widget.music.bestQuality : list.first.type;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final qualities = _availableQualities();
    final fallback = qualities.isEmpty
        ? [QualityOption(type: widget.music.bestQuality)]
        : qualities;
    if (!_selectionWasUserChosen || !fallback.any((q) => q.type == _selected)) {
      _selected = fallback.first.type;
    }

    if (widget.asSheet) {
      return AppSheetLayout(
        title: '下载音质',
        centerTitle: true,
        subtitle:
            '${widget.music.name} · '
            '${widget.music.singer.isEmpty ? '未知歌手' : widget.music.singer}',
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              prism.generateGroup([
                for (final option in fallback)
                  QualityOptionTile(
                    key: ValueKey(
                      'download-quality-option-${option.type.code}',
                    ),
                    option: option,
                    source: widget.music.source,
                    selected: false,
                    showSelection: false,
                    onPressed: _submitting
                        ? null
                        : () => _download(option.type),
                  ),
              ]),
              const prism.ListFooter(text: '轻点音质即可加入下载队列。'),
            ],
          ),
        ),
      );
    }

    return AppDialog(
      icon: Icons.download_rounded,
      title: '选择下载音质',
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).maybePop(),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: _submitting ? null : _onConfirm,
          icon: ExpressiveDownloadGlyph(
            isLoading: _submitting,
            size: 22,
            foregroundColor: _submitting ? scheme.primary : scheme.onPrimary,
            secondaryColor: _submitting ? scheme.tertiary : scheme.onPrimary,
          ),
          label: Text(_submitting ? '准备中...' : '开始下载'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.music.name,
            style: prism.AppTextStyle.callout.of(context, emphasized: true),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            [
              widget.music.singer.isEmpty ? '未知歌手' : widget.music.singer,
              if (widget.music.albumName.isNotEmpty) widget.music.albumName,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in fallback)
                ChoiceChip(
                  label: Text(_qualityLabel(q)),
                  selected: _selected == q.type,
                  selectedColor: scheme.secondaryContainer,
                  checkmarkColor: scheme.onSecondaryContainer,
                  labelStyle: TextStyle(
                    color: _selected == q.type
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                    fontWeight: _selected == q.type
                        ? FontWeight.w600
                        : FontWeight.w500,
                  ),
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() {
                          _selected = q.type;
                          _selectionWasUserChosen = true;
                        }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<QualityOption> _availableQualities() {
    final trackQualities = widget.music.sortedQualities;
    final sourceQualities = ref
        .watch(downloadCapabilitiesProvider)
        .valueOrNull
        ?.qualitiesFor(widget.music.source);
    if (trackQualities.isNotEmpty) {
      if (sourceQualities == null || sourceQualities.isEmpty) {
        return trackQualities;
      }
      final usedCanonicalQualities = <Quality>{};
      final available = <QualityOption>[];
      for (final sourceQuality in rankMusicSourceQualities(sourceQualities)) {
        final canonical = _canonicalQuality(sourceQuality);
        if (!usedCanonicalQualities.add(canonical)) continue;
        final trackOption = trackQualities
            .where((option) => _canonicalQuality(option.type) == canonical)
            .firstOrNull;
        available.add(
          QualityOption(
            type: sourceQuality,
            size: trackOption?.size,
            hash: trackOption?.hash,
            mediaInfo: trackOption?.mediaInfo,
          ),
        );
      }
      // Capability declarations can be incomplete in older source scripts.
      return available.isEmpty ? trackQualities : available;
    }

    if (sourceQualities == null || sourceQualities.isEmpty) {
      return trackQualities;
    }

    return [
      for (final quality in rankMusicSourceQualities(sourceQualities))
        QualityOption(type: quality),
    ];
  }

  Quality _canonicalQuality(Quality quality) =>
      quality == Quality.hires ? Quality.flac24bit : quality;

  String _qualityLabel(QualityOption option) {
    final size = option.size?.trim();
    final label = widget.music.source == MusicSource.am
        ? qualityName(option.type, source: MusicSource.am)
        : option.type.code;
    return size == null || size.isEmpty ? label : '$label · $size';
  }

  Future<void> _onConfirm() => _download(_selected);

  Future<void> _download(Quality quality) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final navigator = Navigator.of(context);
    final toastOverlay = Overlay.of(widget.toastContext);
    const embed = EmbedRequest();

    final capabilities = ref.read(downloadCapabilitiesProvider).valueOrNull;
    if (capabilities != null &&
        !capabilities.isAvailable(widget.music.source)) {
      navigator.pop();
      showAppToastOnOverlay(
        toastOverlay,
        '${widget.music.source.label}当前不支持下载',
        type: AppToastType.warning,
      );
      return;
    }

    final service = ref.read(downloadServiceProvider);
    navigator.pop();
    showAppToastOnOverlay(
      toastOverlay,
      '已加入下载队列：${widget.music.name}',
      type: AppToastType.info,
      duration: const Duration(seconds: 2),
    );
    try {
      final result = await service.downloadOne(
        music: widget.music,
        quality: quality,
        embed: embed,
      );
      showAppToastOnOverlay(
        toastOverlay,
        '下载完成：${result.path}',
        type: AppToastType.success,
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      showAppToastOnOverlay(toastOverlay, '下载失败：$e', type: AppToastType.error);
    }
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
