import 'dart:async';

import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/features/player/desktop_lyrics.dart';
import 'package:cy_shine_music/features/player/lyric_parser.dart';
import 'package:cy_shine_music/features/player/player_models.dart';
import 'package:cy_shine_music/features/settings/widgets/desktop_lyrics_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/prism_test_environment.dart';

const _timed = KaraokeLyricLine(
  text: '你🌙 moon',
  startMs: 1000,
  endMs: 3000,
  translation: '月亮',
  roman: 'yuè liàng',
  words: [
    KaraokeWordTiming(text: ' 你', startMs: 1000, endMs: 1200),
    KaraokeWordTiming(text: '🌙', startMs: 1400, endMs: 1800),
    KaraokeWordTiming(text: ' moon ', startMs: 1800, endMs: 2400),
  ],
);
const _plain = KaraokeLyricLine(startMs: 3000, endMs: 6000, text: '下一句');
const _options = DesktopLyricsOptions(enabled: true);
final _player = PlayerState(
  track: PlayerTrack.fromFile('歌手 - 歌名.flac'),
  playing: true,
  lyrics: const KaraokeLyrics([_timed, _plain]),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'UTF-16 word boundaries, rests and seeks keep the measured text intact',
    () {
      final line = DesktopLyricLine(_timed);
      expect(line.wordEnds, [1, 3, 8]);
      expect(line.wordStarts, [1000, 1400, 1800]);
      expect(line.wordStops, [1200, 1800, 2400]);
      expect(line.progressAt(800), 0);
      expect(line.progressAt(1300), 1);
      expect(line.progressAt(1600), 1.5);
      expect(line.progressAt(2800), 3);
      expect(line.progressAt(1100), 0.5);
      final partial = DesktopLyricLine(
        const KaraokeLyricLine(
          text: 'a b',
          startMs: 0,
          endMs: 1000,
          words: [KaraokeWordTiming(text: 'b', startMs: 300, endMs: 800)],
        ),
      );
      expect(partial.wordEnds, isEmpty);
      expect(partial.wordStarts, isEmpty);
      expect(partial.wordStops, isEmpty);
      expect(partial.progressAt(500), 0.5);
    },
  );

  test(
    'second line uses the selected language and falls back to the next line',
    () {
      final line = DesktopLyricLine(_timed);
      expect(line.extraLine(DesktopLyricSubtitle.auto), '月亮');
      expect(line.extraLine(DesktopLyricSubtitle.roman), 'yuè liàng');
      expect(line.extraLine(DesktopLyricSubtitle.none), isEmpty);
      expect(line.extraLine(DesktopLyricSubtitle.next), isNull);
      expect(
        DesktopLyricLine(_plain).extraLine(DesktopLyricSubtitle.auto),
        isNull,
      );
    },
  );

  test(
    'desktop preferences default off and restore bounded values and lock',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer open() {
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);
        return container;
      }

      final container = open();
      expect(container.read(desktopLyricsProvider).enabled, isFalse);
      expect(container.read(desktopLyricsProvider).isDefaultColors, isTrue);
      final notifier = container.read(desktopLyricsProvider.notifier);
      notifier.toggle();
      notifier.toggleLock();
      notifier.update(
        selectedColor: DesktopLyricColor.gold.argb,
        fontSize: 99,
        subtitle: DesktopLyricSubtitle.none,
      );
      final restored = open().read(desktopLyricsProvider);
      expect(restored.enabled, isTrue);
      expect(restored.locked, isTrue);
      expect(restored.fontSize, DesktopLyricsOptions.maxSize);
      expect(restored.selectedColor, DesktopLyricColor.gold.argb);
      expect(restored.matchedPreset, DesktopLyricColor.gold);
      expect(restored.effectiveTop, DesktopLyricColor.gold.top);
      expect(restored.effectiveBottom, DesktopLyricColor.gold.bottom);
      expect(restored.subtitle, DesktopLyricSubtitle.none);
      expect(restored.alignment, DesktopLyricAlignment.left);
      expect(restored.stroke, isTrue);
      expect(restored.colorLabel, DesktopLyricColor.gold.label);
      expect(restored.isDefaultColors, isFalse);

      // Adding a new color appends it and selects it.
      notifier.saveColor(const Color(0xff12ab34));
      final added = open().read(desktopLyricsProvider);
      expect(added.selectedColor, 0xff12ab34);
      expect(added.palette, contains(0xff12ab34));
      expect(added.matchedPreset, isNull);
      expect(added.effectiveTop, 0x12ab34);
      expect(added.effectiveBottom, 0x12ab34);
      expect(added.colorLabel, '#12AB34');

      // Editing a default preset replaces it in place.
      notifier.saveColor(
        const Color(0xff224466),
        replacing: DesktopLyricColor.aqua.argb,
      );
      final edited = open().read(desktopLyricsProvider);
      expect(edited.palette.first, 0xff224466);
      expect(edited.palette, isNot(contains(DesktopLyricColor.aqua.argb)));
      // Unselected replacement keeps the currently selected color.
      expect(edited.selectedColor, 0xff12ab34);

      // Editing the currently selected color selects the replacement.
      notifier.saveColor(const Color(0xff335577), replacing: 0xff12ab34);
      expect(open().read(desktopLyricsProvider).selectedColor, 0xff335577);

      // Deleting the selected color falls back to the first remaining swatch.
      notifier.deleteColor(0xff335577);
      final afterDelete = open().read(desktopLyricsProvider);
      expect(afterDelete.palette, isNot(contains(0xff335577)));
      expect(afterDelete.selectedColor, afterDelete.palette.first);

      // Cycling colors, alignments, and stroke toggle.
      final firstColor = afterDelete.palette.first;
      notifier.cycleColor();
      expect(container.read(desktopLyricsProvider).selectedColor,
          afterDelete.palette[1]);
      notifier.cycleAlignment();
      expect(container.read(desktopLyricsProvider).alignment,
          DesktopLyricAlignment.center);
      notifier.cycleAlignment();
      expect(container.read(desktopLyricsProvider).alignment,
          DesktopLyricAlignment.right);
      notifier.cycleAlignment();
      expect(container.read(desktopLyricsProvider).alignment,
          DesktopLyricAlignment.left);
      notifier.toggleStroke();
      expect(container.read(desktopLyricsProvider).stroke, isFalse);

      // Resetting restores default palette and selection.
      notifier.resetColors();
      final reset = open().read(desktopLyricsProvider);
      expect(reset.isDefaultColors, isTrue);
      expect(reset.palette, DesktopLyricsOptions.defaultPalette);
      expect(reset.selectedColor, DesktopLyricsOptions.defaultColorArgb);
      expect(firstColor, isNot(reset.selectedColor));

      // Migration from legacy formats.
      expect(DesktopLyricsOptions.restore('{').enabled, isFalse);
      expect(
        DesktopLyricsOptions.restore('{"color":"gold"}').selectedColor,
        DesktopLyricColor.gold.argb,
      );
      expect(
        DesktopLyricsOptions.restore('{"color":"missing"}').selectedColor,
        DesktopLyricsOptions.defaultColorArgb,
      );
      final legacyCustom = DesktopLyricsOptions.restore(
        '{"customColor":1223476}',
      );
      expect(legacyCustom.selectedColor, 0xff12ab34);
      expect(legacyCustom.palette, contains(0xff12ab34));
      expect(
        DesktopLyricsOptions.restore('{"alignment":"missing"}').alignment,
        DesktopLyricAlignment.left,
      );
      expect(DesktopLyricsOptions.restore('{}').stroke, isTrue);
    },
  );

  group('desktop lyric channel', () {
    const channel = MethodChannel('cy_shine_music/desktop_window');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    late DesktopLyricsSync sync;
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      calls.clear();
      sync = DesktopLyricsSync(fail);
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final data = call.arguments;
        return data is Map ? (data['wordEnds'] as Int32List).isNotEmpty : null;
      });
    });
    tearDown(() {
      sync.close();
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    Future<void> at(int ms, {bool playing = true}) async {
      sync.sync(
        _player.copyWith(
          position: Duration(milliseconds: ms),
          playing: playing,
        ),
        _options,
        '',
      );
      await Future<void>.delayed(Duration.zero);
    }

    test(
      'sends content once, skips static frames and follows backward seeks',
      () async {
        await at(0);
        expect(calls.single.arguments['text'], '歌名');
        expect(calls.single.arguments['title'], '歌名');
        expect(calls.single.arguments['artist'], '歌手');
        expect(calls.single.arguments['top'], 0xffffff);
        expect(calls.single.arguments['subtitle'], '歌手');
        await at(500);
        expect(calls, hasLength(1));
        await at(1000);
        expect(calls.last.arguments['text'], _timed.text);
        expect(calls.last.arguments['preview'], isFalse);
        expect(calls.last.arguments['title'], '歌名');
        expect(calls.last.arguments['wordEnds'], [1, 3, 8]);
        await at(1600);
        expect(calls.last.method, 'desktopLyricsProgress');
        expect(calls.last.arguments, 1.5);
        await at(1600, playing: false);
        expect(calls.last.arguments['playing'], isFalse);
        expect(calls.last.arguments['progress'], 1.5);
        await at(1600, playing: false);
        expect(calls, hasLength(4));
        await at(3000);
        expect(calls.last.arguments['text'], _plain.text);
        expect(calls.last.arguments['advance'], isTrue);
        await at(3400);
        await at(5100);
        expect(calls, hasLength(5));
        await at(1100);
        expect(calls.last.arguments['progress'], 0.5);
        expect(calls.last.arguments['advance'], isFalse);
        sync.sync(
          PlayerState(track: PlayerTrack.fromFile('新歌.flac')),
          _options,
          '',
        );
        expect(calls.last.arguments['text'], '新歌');
        expect(calls.last.arguments['switched'], isTrue);
        expect(calls.last.arguments['advance'], isFalse);
        sync.close();
        sync.close();
        expect(calls.last.method, 'desktopLyrics');
        expect(calls.last.arguments, isNull);
        expect(calls, hasLength(8));
      },
    );

    test(
      'preview stays separate from translation and sequential skips',
      () async {
        const preview = DesktopLyricsOptions(
          enabled: true,
          subtitle: DesktopLyricSubtitle.next,
        );
        sync.sync(
          _player.copyWith(position: const Duration(seconds: 1)),
          preview,
          '',
        );
        expect(calls.single.arguments['preview'], isTrue);
        expect(calls.single.arguments['subtitle'], _plain.text);
        expect(calls.single.arguments['lineKey'], _timed.startMs);
        expect(calls.single.arguments['nextLineKey'], _plain.startMs);
        expect(calls.single.arguments['switched'], isFalse);
        for (final title in ['乙', '丙', '丁']) {
          final track = PlayerTrack.fromFile('歌手 - $title.flac');
          final opening = PlayerState(track: track, loading: true);
          sync.sync(opening, preview, '');
          expect(calls.last.arguments['title'], title);
          expect(calls.last.arguments['switched'], isTrue);
          expect(calls.last.arguments['preview'], isFalse);
          sync.sync(
            opening.copyWith(playing: true, loading: false),
            preview,
            '',
          );
          expect(calls.last.arguments['switched'], isFalse);
        }
        sync.close();
        await at(1000);
        expect(calls.last.arguments['switched'], isFalse);
      },
    );

    test(
      'an old reply cannot suppress the next song or resurrect a closed overlay',
      () async {
        final pending = Completer<bool>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (calls.length == 1) return pending.future;
          return true;
        });
        await at(3600);
        await at(1000);
        pending.complete(false);
        await Future<void>.delayed(Duration.zero);
        await at(1100);
        expect(calls.last.arguments, 0.5);
        sync.sync(_player, const DesktopLyricsOptions(), '');
        expect(calls.last.arguments, isNull);
      },
    );

    test(
      'arms exact boundary timer so line transitions do not wait for coarse ticks',
      () async {
        await at(2920);
        expect(calls.last.method, 'desktopLyrics');
        expect(calls.last.arguments['text'], _timed.text);
        await Future<void>.delayed(const Duration(milliseconds: 110));
        expect(calls.last.method, 'desktopLyrics');
        expect(calls.last.arguments['text'], _plain.text);
        expect(calls.last.arguments['advance'], isTrue);
        expect(calls.last.arguments['positionMs'], 3000);
      },
    );

    test('sends custom color, alignment, and stroke flags to native runner', () {
      const custom = DesktopLyricsOptions(
        enabled: true,
        selectedColor: 0xff33cc99,
        alignment: DesktopLyricAlignment.center,
        stroke: false,
      );
      sync.sync(
        _player.copyWith(position: const Duration(seconds: 1)),
        custom,
        '',
      );
      expect(calls.single.method, 'desktopLyrics');
      expect(calls.single.arguments['top'], 0x33cc99);
      expect(calls.single.arguments['bottom'], 0x33cc99);
      expect(calls.single.arguments['alignment'], 'center');
      expect(calls.single.arguments['stroke'], isFalse);
    });
  });

  testWidgets(
    'DesktopLyricsSettings exposes stroke toggle, alignment menu, and editable color swatches',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      container.read(desktopLyricsProvider.notifier).update(enabled: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            builder: buildPrismTestEnvironment,
            home: const Scaffold(
              body: SingleChildScrollView(child: DesktopLyricsSettings()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('歌词描边'), findsOneWidget);
      expect(find.text('对齐方式'), findsOneWidget);
      expect(find.byTooltip('添加颜色'), findsOneWidget);
      expect(find.byTooltip('恢复默认颜色'), findsNothing);

      await tester.tap(find.text('歌词描边'));
      await tester.pumpAndSettle();
      expect(container.read(desktopLyricsProvider).stroke, isFalse);

      await tester.tap(find.byKey(const ValueKey('desktop-lyrics-alignment')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('右对齐').last);
      await tester.pumpAndSettle();
      expect(
        container.read(desktopLyricsProvider).alignment,
        DesktopLyricAlignment.right,
      );

      await tester.ensureVisible(find.byTooltip('添加颜色'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加颜色'));
      await tester.pumpAndSettle();
      expect(find.text('自定义歌词颜色'), findsOneWidget);
      final hexField = find.byType(EditableText).last;
      await tester.enterText(hexField, '11AA88');
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(container.read(desktopLyricsProvider).selectedColor, 0xff11aa88);
      expect(
        container.read(desktopLyricsProvider).palette,
        contains(0xff11aa88),
      );
      await tester.ensureVisible(find.byTooltip('恢复默认颜色'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('恢复默认颜色'), findsOneWidget);

      await tester.tap(find.byTooltip('恢复默认颜色'));
      await tester.pumpAndSettle();
      expect(container.read(desktopLyricsProvider).isDefaultColors, isTrue);
    },
  );
}
