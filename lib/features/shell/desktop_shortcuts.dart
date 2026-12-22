import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/desktop_window_service.dart';
import '../../core/storage/settings_store.dart';

enum ShortcutGroup {
  playback('播放控制'),
  volume('音量调节'),
  window('窗口'),
  other('其他');

  const ShortcutGroup(this.title);
  final String title;
}

enum DesktopAction {
  playPause(ShortcutGroup.playback, '播放/暂停', LogicalKeyboardKey.space),
  previous(
    ShortcutGroup.playback,
    '上一首',
    LogicalKeyboardKey.arrowLeft,
    ctrl: true,
  ),
  next(
    ShortcutGroup.playback,
    '下一首',
    LogicalKeyboardKey.arrowRight,
    ctrl: true,
  ),
  stop(ShortcutGroup.playback, '停止', null),
  forward(
    ShortcutGroup.playback,
    '快进 5 秒',
    LogicalKeyboardKey.arrowRight,
    repeat: true,
  ),
  rewind(
    ShortcutGroup.playback,
    '回退 5 秒',
    LogicalKeyboardKey.arrowLeft,
    repeat: true,
  ),
  volumeUp(
    ShortcutGroup.volume,
    '音量增加',
    LogicalKeyboardKey.arrowUp,
    ctrl: true,
    repeat: true,
  ),
  volumeDown(
    ShortcutGroup.volume,
    '音量减少',
    LogicalKeyboardKey.arrowDown,
    ctrl: true,
    repeat: true,
  ),
  mute(ShortcutGroup.volume, '静音/取消静音', LogicalKeyboardKey.keyM, ctrl: true),
  window(ShortcutGroup.window, '显示/隐藏主窗口', null),
  lyrics(ShortcutGroup.window, '显示/隐藏播放器歌词', null),
  desktopLyrics(ShortcutGroup.window, '显示/隐藏桌面歌词', null),
  desktopLyricsLock(ShortcutGroup.window, '锁定/解锁桌面歌词', null),
  back(ShortcutGroup.other, '返回', LogicalKeyboardKey.escape),
  search(ShortcutGroup.other, '搜索', LogicalKeyboardKey.keyF, ctrl: true),
  refresh(ShortcutGroup.other, '刷新音乐库', LogicalKeyboardKey.f5),
  sidebar(ShortcutGroup.other, '展开/收起侧栏', LogicalKeyboardKey.keyB, ctrl: true),
  queue(ShortcutGroup.other, '显示/隐藏播放队列', LogicalKeyboardKey.keyL, ctrl: true);

  const DesktopAction(
    this.group,
    this.label,
    this._key, {
    bool ctrl = false,
    this.repeat = false,
  }) : _ctrl = ctrl;

  final ShortcutGroup group;
  final String label;
  final LogicalKeyboardKey? _key;
  final bool _ctrl;
  final bool repeat;

  bool get supportsGlobal => group != ShortcutGroup.other;
  DesktopKey? get defaultKey =>
      _key == null ? null : DesktopKey.fromKey(_key, _ctrl ? _control : 0);
}

// Same layout as RegisterHotKey: virtual key in the low byte, MOD_* above.
const _alt = 1, _control = 2, _shift = 4, _win = 8;
final _reservedKeys = {
  LogicalKeyboardKey.tab,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.numLock,
  LogicalKeyboardKey.scrollLock,
  LogicalKeyboardKey.sleep,
};
final _virtualKeys = {
  for (final entry in kWindowsToLogicalKey.entries)
    if (entry.value.synonyms.isEmpty && !_reservedKeys.contains(entry.value))
      entry.value: entry.key,
  // Flutter's Windows map omits VK_MEDIA_NEXT_TRACK and VK_MEDIA_PREV_TRACK.
  LogicalKeyboardKey.mediaTrackNext: 176,
  LogicalKeyboardKey.mediaTrackPrevious: 177,
};
final _logicalKeys = {
  for (final entry in _virtualKeys.entries) entry.value: entry.key,
};

extension type const DesktopKey._(int code) {
  static DesktopKey? fromKey(LogicalKeyboardKey key, int modifiers) {
    final vk = _virtualKeys[key];
    return vk == null ? null : DesktopKey._(vk | (modifiers << 8));
  }

  static int get heldModifiers {
    final keyboard = HardwareKeyboard.instance;
    return (keyboard.isControlPressed ? _control : 0) |
        (keyboard.isAltPressed ? _alt : 0) |
        (keyboard.isShiftPressed ? _shift : 0) |
        (keyboard.isMetaPressed ? _win : 0);
  }

  static DesktopKey? fromEvent(KeyEvent event) =>
      fromKey(event.logicalKey, heldModifiers);

  LogicalKeyboardKey get key => _logicalKeys[code & 255]!;
  int get modifiers => code >> 8;
  bool get canRegister => modifiers != 0 && key != LogicalKeyboardKey.f12;

  static List<String> modifierLabels(int flags) => [
    if (flags & _control != 0) 'Ctrl',
    if (flags & _alt != 0) 'Alt',
    if (flags & _shift != 0) 'Shift',
    if (flags & _win != 0) 'Win',
  ];

  String label({bool compact = false}) {
    final name = switch (key) {
      LogicalKeyboardKey.space => compact ? 'Space' : '空格',
      LogicalKeyboardKey.escape => 'Esc',
      LogicalKeyboardKey.arrowLeft => compact ? '←' : '向左箭头',
      LogicalKeyboardKey.arrowRight => compact ? '→' : '向右箭头',
      LogicalKeyboardKey.arrowUp => compact ? '↑' : '向上箭头',
      LogicalKeyboardKey.arrowDown => compact ? '↓' : '向下箭头',
      _ => key.keyLabel,
    };
    return [...modifierLabels(modifiers), name].join(compact ? '+' : ' + ');
  }
}

typedef ShortcutSlot = ({DesktopAction action, bool global});

extension ShortcutSlotLabel on ShortcutSlot {
  String get scope => global ? '全局快捷键' : '应用内快捷键';
  String get storageKey => '${global ? 'global' : 'app'}.${action.name}';
}

class DesktopShortcuts {
  DesktopShortcuts(this.bindings, [this.unavailable = const {}]);

  final Map<ShortcutSlot, DesktopKey> bindings;
  final Set<DesktopKey> unavailable;

  static final _slots = [
    for (final action in DesktopAction.values) ...[
      (action: action, global: false),
      if (action.supportsGlobal) (action: action, global: true),
    ],
  ];

  factory DesktopShortcuts.restore(String? raw) {
    Map<String, dynamic> stored = const {};
    try {
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is Map<String, dynamic>) stored = decoded;
    } on FormatException {
      // Keep the built-in shortcuts if preferences were truncated.
    }
    final bindings = <ShortcutSlot, DesktopKey>{};
    for (final slot in _slots) {
      final code = stored[slot.storageKey];
      // A missing preference gets the default. Zero explicitly clears it.
      if (code == 0) continue;
      DesktopKey? key = slot.global ? null : slot.action.defaultKey;
      if (code is int &&
          code > 0 &&
          code <= 0xfff &&
          _logicalKeys.containsKey(code & 255)) {
        key = DesktopKey._(code);
      }
      if (key != null &&
          (!slot.global || key.canRegister) &&
          !bindings.containsValue(key)) {
        bindings[slot] = key;
      }
    }
    return DesktopShortcuts(bindings);
  }

  String encode() => jsonEncode({
    for (final slot in _slots) slot.storageKey: bindings[slot]?.code ?? 0,
  });

  DesktopKey? local(DesktopAction action) =>
      bindings[(action: action, global: false)];

  ShortcutSlot? owner(DesktopKey key) {
    for (final entry in bindings.entries) {
      if (entry.value == key) return entry.key;
    }
    return null;
  }

  String? validate(ShortcutSlot slot, DesktopKey? key) {
    if (key == null) return null;
    if (slot.global) {
      if (!slot.action.supportsGlobal) return '此功能仅支持应用内快捷键';
      if (!key.canRegister) {
        return key.modifiers == 0
            ? '全局快捷键需要搭配 Ctrl、Alt、Shift 或 Win'
            : 'F12 由 Windows 保留';
      }
    }
    final existing = owner(key);
    if (existing != null && existing != slot) {
      return '已用于「${existing.action.label}」的${existing.scope}';
    }
    return null;
  }

  String tooltip(DesktopAction action, String title) {
    final key = local(action);
    return key == null ? title : '$title (${key.label(compact: true)})';
  }
}

const _prefsKey = 'desktop_shortcuts_v1';

class DesktopShortcutNotifier extends Notifier<DesktopShortcuts> {
  // Windows consumes registered combinations before Flutter sees a KeyDown.
  // Forward those combinations to the active recorder instead of playing music.
  void Function(DesktopKey)? recorder;

  @override
  DesktopShortcuts build() {
    final prefs = ref.read(sharedPreferencesProvider);
    final initial = DesktopShortcuts.restore(prefs.getString(_prefsKey));
    for (final entry in initial.bindings.entries) {
      if (entry.key.global) unawaited(_register(entry.key, entry.value));
    }
    return initial;
  }

  Future<void> _register(ShortcutSlot slot, DesktopKey key) async {
    if (!await DesktopWindowService.registerHotKey(key.code) &&
        state.bindings[slot] == key) {
      state = DesktopShortcuts(state.bindings, {...state.unavailable, key});
    }
  }

  DesktopAction? globalAction(int code) {
    final key = DesktopKey._(code);
    final owner = state.owner(key);
    if (owner == null || !owner.global) return null;
    if (recorder != null) {
      recorder!(key);
      return null;
    }
    return owner.action;
  }

  Future<String?> save(ShortcutSlot slot, DesktopKey? key) async {
    final error = state.validate(slot, key);
    if (error != null) return error;
    final old = state.bindings[slot];
    if (slot.global &&
        key != null &&
        !await DesktopWindowService.registerHotKey(key.code)) {
      return '该组合已被占用或被系统保留，请换一个组合';
    }
    final bindings = {...state.bindings}..remove(slot);
    if (key != null) bindings[slot] = key;
    final next = DesktopShortcuts(
      bindings,
      {...state.unavailable}..remove(old),
    );
    try {
      final saved = await ref
          .read(sharedPreferencesProvider)
          .setString(_prefsKey, next.encode());
      if (!saved) throw StateError('Could not write shortcuts');
    } catch (_) {
      if (slot.global && key != null && key != old) {
        await DesktopWindowService.unregisterHotKey(key.code);
      }
      return '无法保存快捷键，请重试';
    }
    state = next;
    if (slot.global && old != null && old != key) {
      await DesktopWindowService.unregisterHotKey(old.code);
    }
    return null;
  }
}

final desktopShortcutsProvider =
    NotifierProvider<DesktopShortcutNotifier, DesktopShortcuts>(
      DesktopShortcutNotifier.new,
    );
