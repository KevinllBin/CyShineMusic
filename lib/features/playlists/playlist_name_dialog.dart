import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../core/ui/app_dialog.dart';

Future<String?> showPlaylistNameDialog(
  BuildContext context, {
  required String title,
  required String actionLabel,
  String initialValue = '',
}) {
  return showAppDialog<String>(
    context: context,
    builder: (_) => _PlaylistNameDialog(
      title: title,
      actionLabel: actionLabel,
      initialValue: initialValue,
    ),
  );
}

class _PlaylistNameDialog extends StatefulWidget {
  const _PlaylistNameDialog({
    required this.title,
    required this.actionLabel,
    required this.initialValue,
  });

  final String title;
  final String actionLabel;
  final String initialValue;

  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  static const _maxLength = 40;
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialValue.length,
      );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit([String? value]) {
    final name = (value ?? _controller.text).trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AppDialog(
      icon: widget.initialValue.isEmpty
          ? Icons.playlist_add_rounded
          : Icons.edit_outlined,
      title: widget.title,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _submit,
            child: Text(widget.actionLabel),
          ),
        ),
      ],
      child: Semantics(
        label: '歌单名称',
        child: prism.TextField(
          controller: _controller,
          autofocus: true,
          maxLength: _maxLength,
          textInputAction: TextInputAction.done,
          decoration: prism.InputDecoration(
            hintText: '输入歌单名称',
            counterText: '',
            suffix: ValueListenableBuilder(
              valueListenable: _controller,
              builder: (context, value, _) {
                final length = value.text.characters.length;
                return Text(
                  '$length/$_maxLength',
                  style: prism.AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: length >= _maxLength
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                );
              },
            ),
          ),
          onSubmitted: _submit,
        ),
      ),
    );
  }
}
