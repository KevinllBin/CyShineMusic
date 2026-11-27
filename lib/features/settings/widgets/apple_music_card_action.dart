import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/sdk/catalog/apple_music_catalog.dart';
import '../../../core/storage/apple_music_card_store.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/widgets/app_confirmation_buttons.dart';
import 'settings_action.dart';
import 'settings_sheet.dart';

class AppleMusicCardAction extends ConsumerWidget {
  const AppleMusicCardAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final card = ref.watch(appleMusicCardProvider);
    return SettingsAction(
      icon: Icons.key_rounded,
      title: 'ikun 卡密导入',
      value: card.when(
        data: (value) => value == null ? '未导入' : '已导入',
        loading: () => '正在读取',
        error: (_, _) => '读取失败',
      ),
      trailing: Icons.chevron_right_rounded,
      onTap: () => showSettingsDialog<void>(
        context: context,
        builder: (_) =>
            _AppleMusicCardDialog(hasCard: card.asData?.value != null),
      ),
    );
  }
}

class _AppleMusicCardDialog extends ConsumerStatefulWidget {
  const _AppleMusicCardDialog({required this.hasCard});
  final bool hasCard;

  @override
  ConsumerState<_AppleMusicCardDialog> createState() =>
      _AppleMusicCardDialogState();
}

class _AppleMusicCardDialogState extends ConsumerState<_AppleMusicCardDialog> {
  final _input = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(appleMusicCardProvider.notifier).save(_input.text);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AppleMusicException ? error.message : '卡密保存失败，请重试';
        _busy = false;
      });
      return;
    }
    if (!mounted) return;
    showAppToast(context, 'ikun 卡密已导入，Apple Music 已启用');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: prism.AlertDialog(
      title: 'ikun 卡密导入',
      hasFields: true,
      actions: [
        AppConfirmationButtons(
          onCancel: _busy ? null : () => Navigator.of(context).pop(),
          onConfirm: _busy ? null : _submit,
          confirmChild: Text(_busy ? '正在验证…' : '验证并导入'),
        ),
      ],
      child: prism.TextField(
        controller: _input,
        enabled: !_busy,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.done,
        maxLength: 4096,
        decoration: prism.InputDecoration(
          hintText: widget.hasCard ? '输入新的卡密' : '输入卡密',
          counterText: '',
          errorText: _error,
          errorMaxLines: 3,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
    ),
  );
}
