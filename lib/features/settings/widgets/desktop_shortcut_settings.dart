import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../shell/desktop_shortcuts.dart';
import '../../shell/shell_bottom_area.dart';
import '../../shell/widgets/scrolling_page_header.dart';

class DesktopShortcutSettings extends ConsumerWidget {
  const DesktopShortcutSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shortcuts = ref.watch(desktopShortcutsProvider);
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final card = prism.SurfaceLevel.card.colorOf(
      prism.Theme.of(context).colorScheme,
    );

    Widget binding(DesktopAction action, {required bool global}) {
      if (global && !action.supportsGlobal) return const SizedBox.shrink();
      final slot = (action: action, global: global);
      final key = shortcuts.bindings[slot];
      final failed = shortcuts.unavailable.contains(key);
      final color = failed ? scheme.error : scheme.onSurface;
      final label = key?.label() ?? '未设置';
      return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: failed
              ? '注册失败，点击重试或更换快捷键'
              : '设置「${action.label}」的${slot.scope}',
          child: OutlinedButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _ShortcutDialog(slot),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: color,
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
              ),
              minimumSize: const Size(48, 28),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
              side: BorderSide(
                color: failed
                    ? color
                    : scheme.onSurface.withValues(alpha: 0.11),
              ),
            ),
            child: Text(
              failed ? '$label · 未生效' : label,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ScrollHeaderSpacer(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DefaultTextStyle(
              style: TextStyle(fontSize: 14, color: muted),
              child: const _Columns(
                Text('功能名称'),
                Text('应用内快捷键'),
                Text('全局快捷键'),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                ShellBottomArea.contentPadding(context, 118),
              ),
              children: [
                for (final group in ShortcutGroup.values) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
                    child: Text(
                      group.title,
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: scheme.onSurface.withValues(alpha: 0.07),
                      ),
                    ),
                    child: Column(
                      children: [
                        for (final action in DesktopAction.values)
                          if (action.group == group)
                            _Columns(
                              Text(
                                action.label,
                                style: const TextStyle(fontSize: 14),
                              ),
                              binding(action, global: false),
                              binding(action, global: true),
                            ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Columns extends StatelessWidget {
  const _Columns(this.action, this.local, this.global);

  final Widget action;
  final Widget local;
  final Widget global;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 50),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Row(
      spacing: 12,
      children: [
        Expanded(flex: 4, child: action),
        Expanded(flex: 3, child: local),
        Expanded(flex: 3, child: global),
      ],
    ),
  );
}

class _ShortcutDialog extends ConsumerStatefulWidget {
  const _ShortcutDialog(this.slot);

  final ShortcutSlot slot;

  @override
  ConsumerState<_ShortcutDialog> createState() => _ShortcutDialogState();
}

class _ShortcutDialogState extends ConsumerState<_ShortcutDialog> {
  late final DesktopShortcutNotifier _controller;
  DesktopKey? _key;
  String? _error;
  String? _modifiers;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(desktopShortcutsProvider.notifier);
    _controller.recorder = _record;
    _key = ref.read(desktopShortcutsProvider).bindings[widget.slot];
  }

  @override
  void dispose() {
    if (_controller.recorder == _record) _controller.recorder = null;
    super.dispose();
  }

  void _record(DesktopKey? value) {
    if (_saving) return;
    setState(() {
      _modifiers = null;
      _key = value;
      _error = ref.read(desktopShortcutsProvider).validate(widget.slot, value);
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_saving || event.synthesized || event is KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    final flags = DesktopKey.heldModifiers;
    if (event.logicalKey == LogicalKeyboardKey.escape && flags == 0) {
      if (event is KeyDownEvent) Navigator.pop(context);
      return KeyEventResult.handled;
    }
    if (event.logicalKey.synonyms.isNotEmpty) {
      setState(() {
        _modifiers = flags == 0
            ? null
            : '${DesktopKey.modifierLabels(flags).join(' + ')} + …';
      });
    } else if (event is KeyDownEvent) {
      final value = DesktopKey.fromEvent(event);
      if (value != null) {
        _record(value);
      } else {
        setState(() => _error = '暂不支持这个按键');
      }
    }
    return KeyEventResult.handled;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await _controller.save(widget.slot, _key);
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final slot = widget.slot;
    return PopScope(
      canPop: !_saving,
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: AlertDialog(
          title: Text(slot.action.label),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(slot.global ? '全局快捷键在窗口最小化或隐藏时也生效' : '应用内快捷键仅在当前窗口中生效'),
                Container(
                  margin: const EdgeInsets.only(top: 20, bottom: 12),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: _error == null ? scheme.primary : scheme.error,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _modifiers ?? _key?.label() ?? '未设置',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  _error ??
                      (slot.global
                          ? '请按下包含修饰键的组合，Esc 取消'
                          : '请按下新的按键或组合，Esc 取消'),
                  style: TextStyle(
                    color: _error == null
                        ? scheme.onSurfaceVariant
                        : scheme.error,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (!slot.global && slot.action.defaultKey != null)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => _record(slot.action.defaultKey),
                child: const Text('恢复默认'),
              ),
            TextButton(
              onPressed: _saving ? null : () => _record(null),
              child: const Text('清除'),
            ),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: _saving || _error != null || _modifiers != null
                  ? null
                  : _save,
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}
