import 'package:flutter/material.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../../theme/app_theme.dart';

/// Keeps the loaded search range visible without adding another input field.
class CollectionSearchStatus extends StatelessWidget {
  const CollectionSearchStatus({
    super.key,
    required this.caption,
    this.onSearchAll,
    this.loading = false,
    this.actionLabel = '搜索全部',
    this.fullWidth = false,
  });
  final String caption;
  final VoidCallback? onSearchAll;
  final bool loading;
  final String actionLabel;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final captionText = Text(
      caption,
      style: (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
        fontSize: fullWidth ? 12.5 : 12,
        color: scheme.onSurfaceVariant,
        fontFamilyFallback: AppTheme.fontFallback,
      ),
    );
    final actionButton = onSearchAll == null
        ? null
        : prism.TextButton(
            onPressed: loading ? null : onSearchAll,
            style: fullWidth
                ? prism.ButtonStyle.from(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: prism.VisualDensity.compact,
                    tapTargetSize: prism.TapTargetSize.shrinkWrap,
                    textStyle: (theme.textTheme.labelMedium ?? const TextStyle())
                        .copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          fontFamilyFallback: AppTheme.fontFallback,
                        ),
                  )
                : null,
            child: Text(loading ? '正在加载' : actionLabel),
          );

    if (fullWidth) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Row(
          children: [
            Flexible(child: captionText),
            if (actionButton != null) ...[
              const SizedBox(width: 8),
              actionButton,
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Row(
            children: [
              Expanded(child: captionText),
              ?actionButton,
            ],
          ),
        ),
      ),
    );
  }
}
