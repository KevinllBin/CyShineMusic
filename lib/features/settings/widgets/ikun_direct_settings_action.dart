import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/storage/ikun_card_store.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/app_toast.dart';
import 'settings_action.dart';

class IkunDirectSettingsAction extends ConsumerWidget {
  const IkunDirectSettingsAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(ikunCardProvider);
    return SettingsAction(
      icon: Icons.link_rounded,
      title: 'ikun 直连',
      value: card.when(
        data: (value) => value == null ? '未配置卡密' : '已配置',
        loading: () => '正在读取',
        error: (_, _) => '读取失败',
      ),
      trailing: Icons.chevron_right_rounded,
      onTap: () => showAppDialog<void>(
        context: context,
        builder: (_) => const _IkunDirectSettingsDialog(),
      ),
    );
  }
}

class _IkunDirectSettingsDialog extends ConsumerStatefulWidget {
  const _IkunDirectSettingsDialog();

  @override
  ConsumerState<_IkunDirectSettingsDialog> createState() =>
      _IkunDirectSettingsDialogState();
}

class _IkunDirectSettingsDialogState
    extends ConsumerState<_IkunDirectSettingsDialog> {
  final _input = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _input.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(ikunCardProvider.notifier).save(_input.text);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is FormatException ? error.message : '保存失败，请重试';
      });
      return;
    }
    if (!mounted) return;
    showAppToast(context, '已保存卡密', type: AppToastType.success);
    Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    if (_saving) return;
    await ref.read(ikunCardProvider.notifier).clear();
    if (!mounted) return;
    showAppToast(context, '已清除卡密', type: AppToastType.success);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final hasCard = ref.watch(
      ikunCardProvider.select((state) => state.valueOrNull != null),
    );
    final colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_saving,
      child: AppDialog(
        icon: Icons.key_rounded,
        title: 'ikun 直连',
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          if (hasCard)
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.errorContainer,
                foregroundColor: colorScheme.onErrorContainer,
              ),
              onPressed: _saving ? null : _clear,
              child: const Text('清除'),
            ),
          FilledButton(
            onPressed: _saving || _input.text.trim().isEmpty ? null : _save,
            child: Text(_saving ? '正在保存…' : '保存'),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            const Text('导入卡密 获取更高音质体验'),
            Semantics(
              label: '卡密',
              child: prism.TextField(
                controller: _input,
                enabled: !_saving,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                autofillHints: null,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                maxLength: 4096,
                decoration: prism.InputDecoration(
                  hintText: hasCard ? '已配置，可输入新卡密替换' : '输入卡密',
                  counterText: '',
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),
            ),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}
