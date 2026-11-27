import 'package:flutter/material.dart';

class AppConfirmationButtons extends StatelessWidget {
  const AppConfirmationButtons({
    super.key,
    required this.onCancel,
    required this.onConfirm,
    required this.confirmChild,
  });

  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;
  final Widget confirmChild;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      Expanded(
        child: OutlinedButton(onPressed: onCancel, child: const Text('取消')),
      ),
      Expanded(
        flex: 2,
        child: FilledButton(onPressed: onConfirm, child: confirmChild),
      ),
    ],
  );
}
