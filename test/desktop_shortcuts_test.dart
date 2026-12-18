import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/shell/desktop_shortcuts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ProviderContainer open() {
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    return container;
  }

  const play = (action: DesktopAction.playPause, global: false);
  const global = (action: DesktopAction.playPause, global: true);
  final ctrlAltP = DesktopKey.fromKey(LogicalKeyboardKey.keyP, 3)!;

  test('defaults keep existing local controls and leave global keys empty', () {
    final settings = DesktopShortcuts.restore('invalid json');
    expect(settings.bindings.keys.every((slot) => !slot.global), isTrue);
    expect(settings.local(DesktopAction.playPause)?.label(), '空格');
    expect(settings.local(DesktopAction.forward)?.label(), '向右箭头');
    expect(settings.local(DesktopAction.refresh)?.label(), 'F5');
    expect(settings.tooltip(DesktopAction.sidebar, '展开侧栏'), '展开侧栏 (Ctrl+B)');
    expect(settings.local(DesktopAction.queue)?.label(), 'Ctrl + L');
    expect(ctrlAltP.code, 0x350);
    expect(ctrlAltP.label(), 'Ctrl + Alt + P');
    expect(DesktopKey.fromKey(LogicalKeyboardKey.controlLeft, 2), isNull);
    expect(
      settings.validate(global, DesktopKey.fromKey(LogicalKeyboardKey.f12, 2)),
      isNotNull,
    );
    expect(
      settings.validate((action: DesktopAction.back, global: true), ctrlAltP),
      isNotNull,
    );
  });

  test(
    'rebinding and clearing survive reload and reject conflicting keys',
    () async {
      final notifier = open().read(desktopShortcutsProvider.notifier);
      expect(await notifier.save(play, ctrlAltP), isNull);
      expect(await notifier.save(global, ctrlAltP), contains('应用内'));
      expect(
        await notifier.save(global, DesktopAction.playPause.defaultKey),
        isNotNull,
      );
      expect(
        await notifier.save(play, DesktopAction.next.defaultKey),
        contains('下一首'),
      );
      final restored = open();
      expect(restored.read(desktopShortcutsProvider).bindings[play], ctrlAltP);
      expect(
        await restored.read(desktopShortcutsProvider.notifier).save(play, null),
        isNull,
      );
      expect(open().read(desktopShortcutsProvider).bindings[play], isNull);
    },
  );

  test(
    'global registration, recording, conflicts and release use the same key codes',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('cy_shine_music/desktop_window');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final registered = <int>{};
      var busyOnRestart = false;
      final busyKey = DesktopKey.fromKey(LogicalKeyboardKey.keyQ, 3)!;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final code = call.arguments as int;
        if (call.method == 'registerHotKey') {
          if (code == busyKey.code || busyOnRestart) return false;
          registered.add(code);
          return true;
        }
        expect(call.method, 'unregisterHotKey');
        registered.remove(code);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final container = open();
      final notifier = container.read(desktopShortcutsProvider.notifier);
      expect(await notifier.save(global, ctrlAltP), isNull);
      expect(registered, {ctrlAltP.code});
      expect(notifier.globalAction(ctrlAltP.code), DesktopAction.playPause);
      DesktopKey? recorded;
      notifier.recorder = (key) => recorded = key;
      expect(notifier.globalAction(ctrlAltP.code), isNull);
      expect(recorded, ctrlAltP);
      notifier.recorder = null;
      expect(await notifier.save(global, busyKey), contains('占用'));
      expect(registered, {ctrlAltP.code});
      expect(
        container.read(desktopShortcutsProvider).bindings[global],
        ctrlAltP,
      );
      registered.clear();
      busyOnRestart = true;
      final restored = open();
      final retry = restored.read(desktopShortcutsProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      expect(
        restored.read(desktopShortcutsProvider).unavailable,
        contains(ctrlAltP),
      );
      busyOnRestart = false;
      expect(await retry.save(global, ctrlAltP), isNull);
      expect(restored.read(desktopShortcutsProvider).unavailable, isEmpty);
      expect(registered, {ctrlAltP.code});
      expect(await retry.save(global, null), isNull);
      expect(registered, isEmpty);
      expect(retry.globalAction(ctrlAltP.code), isNull);
    },
  );
}
