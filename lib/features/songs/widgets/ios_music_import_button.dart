import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/services/ios_files.dart';
import '../../../core/ui/app_toast.dart';
import '../local_song_scan_cache.dart';

class IosMusicImportButton extends ConsumerStatefulWidget {
  const IosMusicImportButton({super.key});

  @override
  ConsumerState<IosMusicImportButton> createState() =>
      _IosMusicImportButtonState();
}

class _IosMusicImportButtonState extends ConsumerState<IosMusicImportButton> {
  bool _busy = false;

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final result = await IosFiles.importAudio();
      if (!mounted || result == null) return;
      if (result.imported > 0) await refreshIosImports(ref);
      if (!mounted) return;
      final message = result.failed == 0
          ? '已导入 ${result.imported} 首歌曲到 CyShine/Music'
          : '已导入 ${result.imported} 首，${result.failed} 个文件无法读取或格式不支持';
      showAppToast(
        context,
        message,
        type: result.failed == 0 ? AppToastType.success : AppToastType.warning,
      );
    } catch (_) {
      if (mounted) {
        showAppToast(context, '导入失败，请确认文件可用且空间充足', type: AppToastType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
        child: prism.FilledButton.icon(
          style: prism.ButtonStyle.from(
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
          ),
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.note_add_outlined, size: 19),
          label: Text(_busy ? '正在导入…' : '从“文件”导入音乐'),
        ),
      ),
    );
  }
}
