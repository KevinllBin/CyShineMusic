import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/music_sources/music_source_controller.dart';
import '../../core/music_sources/music_source_models.dart';
import '../../core/music_sources/music_source_runtime.dart';
import '../../core/music_sources/music_source_updates.dart';
import '../../core/ui/app_dialog.dart';
import '../../core/ui/app_toast.dart';

class MusicSourceUpdatePrompt extends ConsumerStatefulWidget {
  const MusicSourceUpdatePrompt({
    super.key,
    required this.navigatorKey,
    required this.ready,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final bool ready;
  final Widget child;

  @override
  ConsumerState<MusicSourceUpdatePrompt> createState() =>
      _MusicSourceUpdatePromptState();
}

class _MusicSourceUpdatePromptState
    extends ConsumerState<MusicSourceUpdatePrompt>
    with WidgetsBindingObserver {
  bool _scheduled = false;
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedulePrompt();
  }

  bool get _canShow {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        widget.ready &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  void _schedulePrompt() {
    if (!_canShow ||
        _scheduled ||
        _showing ||
        ref.read(musicSourceUpdatesProvider).isEmpty) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_showNext());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _showNext() async {
    if (!_canShow || _showing) return;
    final sources = ref.read(musicSourceControllerProvider).valueOrNull;
    if (sources == null || sources.activatingId != null) return;
    final context = widget.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;

    final updates = ref.read(musicSourceUpdatesProvider.notifier);
    for (final notice in ref.read(musicSourceUpdatesProvider)) {
      MusicSourceRecord? record;
      for (final candidate in sources.records) {
        if (notice.matches(candidate)) {
          record = candidate;
          break;
        }
      }
      if (record == null) {
        // Ignore events from a script that was removed or replaced meanwhile.
        updates.dismiss(notice);
        continue;
      }
      _showing = true;
      try {
        final updated = await showAppDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              _MusicSourceUpdateDialog(record: record!, notice: notice),
        );
        if (mounted && context.mounted && updated != null) {
          showAppToast(
            context,
            updated ? '已更新 ${record.name}' : '脚本内容无变化，已保留当前版本',
            type: AppToastType.success,
          );
        }
      } finally {
        if (mounted) updates.dismiss(notice);
        _showing = false;
        if (mounted) _schedulePrompt();
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(musicSourceUpdatesProvider);
    ref.watch(musicSourceControllerProvider);
    _schedulePrompt();
    return widget.child;
  }
}

class _MusicSourceUpdateDialog extends ConsumerStatefulWidget {
  const _MusicSourceUpdateDialog({required this.record, required this.notice});

  final MusicSourceRecord record;
  final MusicSourceUpdateNotice notice;

  @override
  ConsumerState<_MusicSourceUpdateDialog> createState() =>
      _MusicSourceUpdateDialogState();
}

class _MusicSourceUpdateDialogState
    extends ConsumerState<_MusicSourceUpdateDialog> {
  bool _updating = false;

  Future<void> _copyUrl() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.notice.updateUrl));
      if (mounted) showAppToast(context, '已复制更新 URL');
    } catch (_) {
      if (mounted) {
        showAppToast(context, '复制失败，请稍后重试', type: AppToastType.error);
      }
    }
  }

  Future<void> _update() async {
    if (_updating) return;
    _updating = true;
    final controller = ref.read(musicSourceControllerProvider.notifier);
    final toastContext = Navigator.of(context, rootNavigator: true).context;
    final notice = widget.notice;
    final sourceName = widget.record.name;
    Navigator.of(context).pop();
    if (toastContext.mounted) {
      showAppToast(toastContext, '已开始后台更新 $sourceName');
    }
    unawaited(
      _updateInBackground(controller, toastContext, notice, sourceName),
    );
  }

  Future<void> _updateInBackground(
    MusicSourceController controller,
    BuildContext toastContext,
    MusicSourceUpdateNotice notice,
    String sourceName,
  ) async {
    try {
      final updated = await controller.updateScript(notice);
      if (!toastContext.mounted) return;
      showAppToast(
        toastContext,
        updated ? '已更新 $sourceName' : '脚本内容无变化，已保留当前版本',
        type: AppToastType.success,
      );
    } catch (error) {
      if (!toastContext.mounted) return;
      final message = switch (error) {
        MusicSourceRuntimeException() => error.message,
        FormatException() => '更新脚本格式无效：${error.message}',
        _ => '更新失败，请稍后重试',
      };
      showAppToast(toastContext, message, type: AppToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: true,
      child: AppDialog(
        icon: Icons.system_update_alt_rounded,
        title: '音源有更新',
        actions: [
          TextButton(
            onPressed: _updating ? null : () => Navigator.of(context).pop(),
            child: const Text('稍后'),
          ),
          OutlinedButton.icon(
            onPressed: _updating ? null : _copyUrl,
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('复制 URL'),
          ),
          FilledButton(
            onPressed: _updating ? null : _update,
            child: _updating
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('更新中…'),
                    ],
                  )
                : const Text('后台更新'),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.record.name, style: theme.textTheme.titleMedium),
            if (widget.record.version.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '当前版本：${widget.record.version}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SelectableText(
              widget.notice.log.isEmpty ? '作者未提供更新说明' : widget.notice.log,
            ),
          ],
        ),
      ),
    );
  }
}
