import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/api/api_client.dart';
import '../../core/music_sources/music_source_controller.dart';
import '../../core/music_sources/music_source_metadata_parser.dart';
import '../../core/music_sources/music_source_models.dart';
import '../../core/services/permission_service.dart';
import '../../core/services/storage_browser_service.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_toast.dart';
import '../settings/widgets/settings_sheet.dart';
import '../settings/widgets/storage_folder_picker_sheet.dart';
import '../shell/shell_bottom_area.dart';
import '../shell/shell_toolbar_visibility.dart';
import '../shell/widgets/scrolling_page_header.dart';
import 'music_source_import_dialog.dart';
import 'widgets/music_source_card.dart';

bool get _isDesktopSourcePage =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

class MusicSourcePage extends ConsumerStatefulWidget {
  const MusicSourcePage({super.key});

  @override
  ConsumerState<MusicSourcePage> createState() => _MusicSourcePageState();
}

class _MusicSourcePageState extends ConsumerState<MusicSourcePage> {
  bool _importing = false;
  String? _checkingId;

  @override
  Widget build(BuildContext context) {
    final sourceState = ref.watch(musicSourceControllerProvider);
    final isDesktop = _isDesktopSourcePage;
    final loaded = sourceState.valueOrNull;
    final summary = loaded == null
        ? null
        : loaded.records.isEmpty
        ? '暂未导入音源'
        : '已导入 ${loaded.records.length} 个 · 已启用 ${loaded.enabledIds.length}/$kMaxEnabledMusicSourceCount';

    return SlidableAutoCloseBehavior(
      child: CustomScrollView(
        key: const PageStorageKey('music-source-scroll'),
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
          const SliverToBoxAdapter(child: ScrollHeaderSpacer()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              isDesktop ? 4 : 0,
              16,
              ShellBottomArea.contentPadding(context, 126),
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ImportToolbar(
                    isDesktop: isDesktop,
                    summary: summary,
                    busy:
                        _importing ||
                        _checkingId != null ||
                        loaded?.activatingId != null,
                    onFile: _importFile,
                    onUrl: _importUrl,
                  ),
                  const SizedBox(height: 18),
                  sourceState.when(
                    loading: () => const Center(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: CircularProgressIndicator(),
                      ),
                    ),
                    error: (error, _) => _MessagePanel(
                      icon: Icons.error_outline_rounded,
                      message: '读取音源失败：$error',
                    ),
                    data: _buildSources,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSources(MusicSourceState value) {
    if (value.records.isEmpty) {
      return const _MessagePanel(
        icon: Icons.audio_file_outlined,
        message: '还没有音源',
        subtitle: '通过本地文件或 URL 导入自定义音源脚本',
      );
    }

    final isDesktop = _isDesktopSourcePage;
    final scheme = Theme.of(context).colorScheme;
    final cardColor = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );
    final busy =
        _importing || _checkingId != null || value.activatingId != null;
    final enabledRecords = value.enabledRecords;
    final disabledRecords = [
      for (final record in value.records)
        if (!value.isEnabled(record.id)) record,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (enabledRecords.isNotEmpty) ...[
          _SectionHeader(
            title: '已启用',
            hint: enabledRecords.length > 1 ? '拖拽调整解析顺序' : null,
            trailing: '${enabledRecords.length}/$kMaxEnabledMusicSourceCount',
          ),
          const SizedBox(height: 8),
          _SourceGroupContainer(
            isDesktop: isDesktop,
            cardColor: cardColor,
            child: ReorderableListView.builder(
              key: const ValueKey('enabled-music-sources-list'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: enabledRecords.length,
              onReorderItem: (oldIndex, newIndex) =>
                  unawaited(_reorderEnabled(oldIndex, newIndex)),
              proxyDecorator: (child, index, animation) {
                return Material(
                  color: cardColor,
                  elevation: 6,
                  shadowColor: scheme.shadow.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(isDesktop ? 8 : 14),
                  clipBehavior: Clip.antiAlias,
                  child: child,
                );
              },
              itemBuilder: (context, index) {
                final record = enabledRecords[index];
                return MusicSourceCard(
                  key: ValueKey('enabled-source-${record.id}'),
                  record: record,
                  enabled: true,
                  priority: index + 1,
                  dragIndex: index,
                  canReorder: enabledRecords.length > 1,
                  showBottomDivider: index != enabledRecords.length - 1,
                  busy: busy,
                  activating:
                      value.activatingId == record.id ||
                      _checkingId == record.id,
                  onToggle: (enabled) => _toggle(record, enabled),
                  onDelete: () => _delete(record),
                  onUpdate: () => _checkUpdate(record),
                  onPromotePrimary: index > 0
                      ? () => unawaited(_promotePrimary(record))
                      : null,
                );
              },
            ),
          ),
        ],
        if (disabledRecords.isNotEmpty) ...[
          if (enabledRecords.isNotEmpty) const SizedBox(height: 18),
          _SectionHeader(
            title: '未启用',
            hint: enabledRecords.isEmpty ? '开启开关即可启用' : null,
            trailing: '${disabledRecords.length}',
          ),
          const SizedBox(height: 8),
          _SourceGroupContainer(
            isDesktop: isDesktop,
            cardColor: cardColor,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < disabledRecords.length; index++)
                  MusicSourceCard(
                    key: ValueKey('disabled-source-${disabledRecords[index].id}'),
                    record: disabledRecords[index],
                    enabled: false,
                    priority: null,
                    showBottomDivider: index != disabledRecords.length - 1,
                    busy: busy,
                    activating:
                        value.activatingId == disabledRecords[index].id ||
                        _checkingId == disabledRecords[index].id,
                    onToggle: (enabled) =>
                        _toggle(disabledRecords[index], enabled),
                    onDelete: () => _delete(disabledRecords[index]),
                    onUpdate: () => _checkUpdate(disabledRecords[index]),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _reorderEnabled(int oldIndex, int newIndex) async {
    try {
      await ref
          .read(musicSourceControllerProvider.notifier)
          .reorderEnabled(oldIndex, newIndex);
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _promotePrimary(MusicSourceRecord record) async {
    try {
      await ref
          .read(musicSourceControllerProvider.notifier)
          .promoteToPrimary(record.id);
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _importFile() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      if (!await confirmThirdPartySourceRisk(context) || !mounted) return;
      final settings = ref.read(settingsProvider);
      final browser = ref.read(storageBrowserServiceProvider);
      if (settings.useBuiltInSourceFilePicker && browser.isSupported) {
        if (!await PermissionService.hasScriptFileRead()) {
          if (!mounted) return;
          showAppToast(
            context,
            '无法打开内置目录，请在「设置→权限、下载与目录」中授予存储权限',
            type: AppToastType.warning,
          );
          return;
        }
        if (!mounted) return;
        final toolbar = ref.read(shellToolbarVisibleProvider.notifier);
        final wasToolbarVisible = ref.read(shellToolbarVisibleProvider);
        toolbar.state = false;
        String? path;
        try {
          path = await showStorageFolderPickerSheet(
            context,
            title: '选择音源脚本（.js）',
            fileExtensions: const {'js'},
            service: browser,
          );
        } finally {
          if (toolbar.mounted) toolbar.state = wasToolbarVisible;
        }
        if (path == null || !mounted) return;
        final script = await _readScriptFile(path);
        if (!mounted) return;
        await _import(script, path, alreadyBusy: true);
      } else {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: '选择音源脚本',
          type: FileType.custom,
          allowedExtensions: const ['js'],
          withData: true,
        );
        if (result == null || !mounted) return;
        final picked = result.files.single;
        if (picked.size > kMaxMusicSourceScriptBytes) {
          throw const FormatException('音源脚本不能超过 2 MB');
        }
        final bytes = picked.bytes;
        final path = picked.path;
        if (bytes == null && path == null) {
          throw const FileSystemException('无法读取所选脚本，请尝试开启音源内置文件选择器');
        }
        final script = bytes != null
            ? utf8.decode(bytes)
            : await _readScriptFile(path!);
        if (!mounted) return;
        await _import(script, path ?? picked.name, alreadyBusy: true);
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<String> _readScriptFile(String path) async {
    final file = File(path);
    if (await file.length() > kMaxMusicSourceScriptBytes) {
      throw const FormatException('音源脚本不能超过 2 MB');
    }
    return file.readAsString();
  }

  Future<void> _importUrl() async {
    final url = await showMusicSourceUrlDialog(context);
    if (url == null || !mounted) return;
    if (!await confirmThirdPartySourceRisk(context)) return;
    setState(() => _importing = true);
    try {
      final response = await ref
          .read(apiClientProvider)
          .get<String>(url, options: Options(responseType: ResponseType.plain));
      await _import(response.data ?? '', url, alreadyBusy: true);
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _import(
    String script,
    String origin, {
    bool alreadyBusy = false,
  }) async {
    if (!alreadyBusy) setState(() => _importing = true);
    try {
      final record = await ref
          .read(musicSourceControllerProvider.notifier)
          .importScript(script: script, origin: origin);
      if (!mounted) return;
      final enabled = ref
          .read(musicSourceControllerProvider)
          .valueOrNull
          ?.isEnabled(record.id);
      showAppToast(
        context,
        enabled == true
            ? '已导入并启用 ${record.name}'
            : '已导入 ${record.name}，启用数量已达上限',
        type: AppToastType.success,
      );
    } finally {
      if (!alreadyBusy && mounted) setState(() => _importing = false);
    }
  }

  Future<void> _toggle(MusicSourceRecord record, bool enabled) async {
    try {
      final controller = ref.read(musicSourceControllerProvider.notifier);
      if (enabled) {
        await controller.activate(record.id);
      } else {
        await controller.deactivate(record.id);
      }
      if (!mounted) return;
      showAppToast(
        context,
        enabled ? '已启用 ${record.name}' : '已停用 ${record.name}',
        type: AppToastType.success,
      );
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _checkUpdate(MusicSourceRecord record) async {
    if (_checkingId != null || _importing) return;
    setState(() => _checkingId = record.id);
    final progress = showAppToast(
      context,
      '正在检查音源更新…',
      duration: const Duration(seconds: 20),
    );
    try {
      final available = await ref
          .read(musicSourceControllerProvider.notifier)
          .checkForUpdate(record.id, showAgain: true);
      dismissAppToast(progress, showRemoveAnimation: false);
      if (mounted && !available) {
        showAppToast(context, '未发现可用更新');
      }
    } catch (error) {
      dismissAppToast(progress, showRemoveAnimation: false);
      _showError(error);
    } finally {
      if (mounted) setState(() => _checkingId = null);
    }
  }

  Future<void> _delete(MusicSourceRecord record) async {
    final confirmed = await showSettingsDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除音源'),
        content: Text('确定删除「${record.name}」吗？'),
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
    if (confirmed != true) return;
    await ref.read(musicSourceControllerProvider.notifier).remove(record.id);
  }

  void _showError(Object error) {
    if (!mounted) return;
    showAppToast(context, '音源操作失败：$error', type: AppToastType.error);
  }
}

class _ImportToolbar extends StatelessWidget {
  const _ImportToolbar({
    required this.isDesktop,
    required this.summary,
    required this.busy,
    required this.onFile,
    required this.onUrl,
  });

  final bool isDesktop;
  final String? summary;
  final bool busy;
  final VoidCallback onFile;
  final VoidCallback onUrl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (isDesktop) {
      return Row(
        children: [
          Expanded(
            child: Text(
              summary ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 38,
            child: FilledButton.icon(
              onPressed: busy ? null : onFile,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: const Icon(Icons.file_open_rounded, size: 18),
              label: const Text('本地导入'),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 38,
            child: OutlinedButton.icon(
              onPressed: busy ? null : onUrl,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: const Icon(Icons.link_rounded, size: 18),
              label: const Text('URL 导入'),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44,
            child: FilledButton.icon(
              onPressed: busy ? null : onFile,
              icon: const Icon(Icons.file_open_rounded, size: 20),
              label: const Text('本地导入'),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: busy ? null : onUrl,
              icon: const Icon(Icons.link_rounded, size: 20),
              label: const Text('URL 导入'),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.hint,
    required this.trailing,
  });

  final String title;
  final String? hint;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          if (hint != null) ...[
            const SizedBox(width: 8),
            Text(
              hint!,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
          const Spacer(),
          Text(
            trailing,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceGroupContainer extends StatelessWidget {
  const _SourceGroupContainer({
    required this.isDesktop,
    required this.cardColor,
    required this.child,
  });

  final bool isDesktop;
  final Color cardColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(isDesktop ? 10 : 18),
        border: Border.all(
          color: scheme.outlineVariant.withValues(
            alpha: isDesktop ? 0.28 : 0.22,
          ),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _MessagePanel extends StatelessWidget {
  const _MessagePanel({
    required this.icon,
    required this.message,
    this.subtitle,
  });

  final IconData icon;
  final String message;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 56),
      child: Column(
        children: [
          Icon(icon, size: 38, color: scheme.outline),
          const SizedBox(height: 12),
          Text(message, style: TextStyle(color: scheme.onSurfaceVariant)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(
              subtitle!,
              style: TextStyle(
                color: scheme.outline,
                fontSize: 12.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
