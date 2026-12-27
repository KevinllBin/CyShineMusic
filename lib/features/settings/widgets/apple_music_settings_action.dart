import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/apple_music_service.dart';
import '../../../core/storage/apple_music_card_store.dart';
import '../../../core/ui/app_dialog.dart';
import '../../../core/ui/app_toast.dart';
import 'settings_action.dart';

class AppleMusicSettingsAction extends ConsumerWidget {
  const AppleMusicSettingsAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(ceruAppleMusicCardProvider);
    return SettingsAction(
      icon: Icons.key_rounded,
      title: '聆澜卡密',
      value: card.when(
        data: (value) => value == null ? '未导入' : '已导入',
        loading: () => '正在读取',
        error: (_, _) => '读取失败',
      ),
      trailing: Icons.chevron_right_rounded,
      onTap: () => showAppDialog<void>(
        context: context,
        builder: (_) => const _AppleMusicSettingsDialog(),
      ),
    );
  }
}

class _AppleMusicSettingsDialog extends ConsumerStatefulWidget {
  const _AppleMusicSettingsDialog();

  @override
  ConsumerState<_AppleMusicSettingsDialog> createState() =>
      _AppleMusicSettingsDialogState();
}

class _AppleMusicSettingsDialogState
    extends ConsumerState<_AppleMusicSettingsDialog> {
  final _input = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final card = _input.text.trim();
    if (_saving || card.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(ceruAppleMusicCardProvider.notifier).save(card);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AppleMusicException ? error.message : '保存失败，请重试';
        _saving = false;
      });
      return;
    }
    if (!mounted) return;
    showAppToast(context, '已保存聆澜卡密', type: AppToastType.success);
    Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    if (_saving) return;
    await ref.read(ceruAppleMusicCardProvider.notifier).clear();
    if (!mounted) return;
    showAppToast(context, '已清除聆澜卡密', type: AppToastType.success);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final hasCard = ref.watch(
      ceruAppleMusicCardProvider.select((card) => card.valueOrNull != null),
    );
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_saving,
      child: AppDialog(
        icon: Icons.key_rounded,
        title: 'Apple Music · 聆澜',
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
          spacing: 6,
          children: [
            const Text('聆澜卡密'),
            Semantics(
              label: '聆澜卡密',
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
                  hintText: hasCard ? '已导入，可输入新卡密替换' : '输入聆澜卡密',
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
