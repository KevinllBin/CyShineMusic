import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../core/models/apple_music_service.dart';
import '../../../core/storage/apple_music_card_store.dart';
import '../../../core/ui/app_toast.dart';
import '../../../core/ui/widgets/app_confirmation_buttons.dart';
import 'settings_action.dart';
import 'settings_sheet.dart';

const _services = [AppleMusicService.ikun, AppleMusicService.ceru];

class AppleMusicSettingsAction extends ConsumerWidget {
  const AppleMusicSettingsAction({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(appleMusicServiceProvider);
    return SettingsAction(
      icon: Icons.library_music_outlined,
      title: 'Apple Music',
      value: service.when(
        data: (value) =>
            value == AppleMusicService.directory ? '未导入卡密' : value.label,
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
  final _inputs = {
    for (final service in _services) service: TextEditingController(),
  };
  AppleMusicService? _selection;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> _save(AppleMusicService? service) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    if (service == null) {
      setState(() => _error = '请选择使用的服务');
      return;
    }
    setState(() {
      _selection = service;
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(appleMusicServiceProvider.notifier)
          .save(
            service,
            cards: _inputs.map(
              (service, input) => MapEntry(service, input.text),
            ),
          );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AppleMusicException ? error.message : '保存失败，请重试';
        _saving = false;
      });
      return;
    }
    if (!mounted) return;
    showAppToast(context, '已使用 ${service.label}', type: AppToastType.success);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(
      appleMusicServiceProvider.select((state) => state.valueOrNull),
    );
    final hasCard = {
      for (final service in _services)
        service: ref.watch(
          appleMusicCardFor(service).select((card) => card.valueOrNull != null),
        ),
    };
    final available = [
      for (final service in _services)
        if (hasCard[service]! || _inputs[service]!.text.trim().isNotEmpty)
          service,
    ];
    final selected =
        _selection ??
        (_services.contains(current)
            ? current
            : available.length == 1
            ? available.single
            : null);

    return PopScope(
      canPop: !_saving,
      child: prism.AlertDialog(
        title: 'Apple Music',
        hasFields: true,
        actions: [
          AppConfirmationButtons(
            onCancel: _saving ? null : () => Navigator.of(context).pop(),
            onConfirm: _saving || available.isEmpty
                ? null
                : () => _save(selected),
            confirmChild: Text(_saving ? '正在保存…' : '保存'),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            for (final service in _services)
              _cardField(service, hasCard: hasCard[service]!),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                const Text('使用的服务'),
                ExcludeFocus(
                  excluding: _saving,
                  child: AbsorbPointer(
                    absorbing: _saving,
                    child: prism.SegmentedControl<AppleMusicService>(
                      segments: [
                        for (final service in _services)
                          (service, service.label),
                      ],
                      value: selected ?? AppleMusicService.directory,
                      onChanged: (service) => setState(() {
                        _selection = service;
                        _error = null;
                      }),
                    ),
                  ),
                ),
              ],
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

  Widget _cardField(AppleMusicService service, {required bool hasCard}) {
    final label = '${service.label} 卡密';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(label),
        Semantics(
          label: label,
          child: prism.TextField(
            controller: _inputs[service],
            enabled: !_saving,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            autofillHints: null,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: service == AppleMusicService.ikun
                ? TextInputAction.next
                : TextInputAction.done,
            maxLength: 4096,
            decoration: prism.InputDecoration(
              hintText: hasCard ? '已导入，留空保留' : '输入卡密',
              counterText: '',
            ),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
      ],
    );
  }
}
