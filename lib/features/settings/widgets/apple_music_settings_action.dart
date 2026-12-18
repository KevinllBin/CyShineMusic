import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/apple_music_service.dart';
import '../../../core/storage/apple_music_card_store.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/widgets/app_confirmation_buttons.dart';
import 'settings_action.dart';
import 'settings_sheet.dart';

class AppleMusicSettingsAction extends ConsumerWidget {
  const AppleMusicSettingsAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(ceruAppleMusicCardProvider);
    return SettingsAction(
      icon: Icons.library_music_outlined,
      title: 'Apple Music',
      value: card.when(
        data: (value) => value == null ? '未导入聆澜卡密' : '聆澜',
        loading: () => '正在读取',
        error: (_, _) => '读取失败',
      ),
      trailing: Icons.chevron_right_rounded,
      onTap: () => showSettingsDialog<void>(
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

  @override
  Widget build(BuildContext context) {
    final hasCard = ref.watch(
      ceruAppleMusicCardProvider.select((card) => card.valueOrNull != null),
    );

    return PopScope(
      canPop: !_saving,
      child: prism.AlertDialog(
        title: 'Apple Music',
        hasFields: true,
        actions: [
          AppConfirmationButtons(
            onCancel: _saving ? null : () => Navigator.of(context).pop(),
            onConfirm: _saving || _input.text.trim().isEmpty ? null : _save,
            confirmChild: Text(_saving ? '正在保存…' : '保存'),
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
