import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cy_shine_music/core/services/app_font_service.dart';
import 'package:cy_shine_music/core/services/desktop_window_service.dart';
import 'package:cy_shine_music/core/storage/settings_store.dart';
import 'package:cy_shine_music/core/ui/widgets/prism_environment.dart';
import 'package:cy_shine_music/features/settings/widgets/app_font_settings.dart';
import 'package:cy_shine_music/features/settings/widgets/app_text_scale_settings.dart';
import 'package:cy_shine_music/features/shell/shell_bottom_area.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppFontPreset defaults and removed preset migration', () {
    expect(AppFontPreset.system.family, isNull);
    expect(AppFontPreset.fromCode('anthropic_serif'), AppFontPreset.system);
    expect(AppFontPreset.fromCode('serif'), AppFontPreset.system);
    expect(AppFontPreset.fromCode('unknown'), AppFontPreset.system);
  });

  test(
    'AppFontSettingsNotifier selects system fonts',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(
        container.read(appFontSettingsProvider).preset,
        AppFontPreset.system,
      );
      expect(container.read(appFontSettingsProvider).fontFamily, isNull);

      final notifier = container.read(appFontSettingsProvider.notifier);
      await notifier.selectSystemFont(
        const SystemFontFamily(family: 'Microsoft YaHei', displayName: '微软雅黑'),
      );
      final selected = container.read(appFontSettingsProvider);
      expect(selected.preset, AppFontPreset.systemInstalled);
      expect(selected.fontFamily, 'Microsoft YaHei');
      expect(selected.activeLabel, '微软雅黑');

      await notifier.selectPreset(AppFontPreset.system);
      final reset = container.read(appFontSettingsProvider);
      expect(reset.preset, AppFontPreset.system);
      expect(reset.fontFamily, isNull);
      expect(reset.hasSystemFont, isTrue);
    },
  );

  test(
    'AppTextScaleNotifier toggles custom mode, clamps scale, and resets',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      expect(container.read(appTextScaleProvider).enable, isFalse);
      expect(container.read(appTextScaleProvider).scale, 1.0);

      final notifier = container.read(appTextScaleProvider.notifier);
      await notifier.setEnabled(true);
      await notifier.setScale(1.23);
      expect(container.read(appTextScaleProvider).enable, isTrue);
      expect(container.read(appTextScaleProvider).scale, 1.25);

      await notifier.setScale(2.0);
      expect(container.read(appTextScaleProvider).scale, kMaxTextScale);

      await notifier.resetScale();
      expect(container.read(appTextScaleProvider).scale, 1.0);
    },
  );

  testWidgets(
    'Font side sheet searches, refreshes, and selects fonts live',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var loads = 0;

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        installedSystemFontsProvider.overrideWith((ref) async {
          loads++;
          if (loads == 1) {
            return const [
              SystemFontFamily(family: 'Microsoft YaHei', displayName: '微软雅黑'),
            ];
          }
          return const [
            SystemFontFamily(family: 'Microsoft YaHei', displayName: '微软雅黑'),
            SystemFontFamily(family: 'LXGW WenKai', displayName: '霞鹜文楷'),
          ];
        }),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [PrismChineseStrings.delegate],
          builder: (context, child) => PrismEnvironment(
            wrapLiquidGlass: false,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: Column(
                children: [
                  AppFontSettingsSection(),
                  AppTextScaleSettingsSection(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open the FlClash-style side sheet.
    await tester.tap(find.byKey(const ValueKey('app-font-entry')));
    await tester.pumpAndSettle();

    expect(find.text('微软雅黑'), findsOneWidget);
    expect(find.text('霞鹜文楷'), findsNothing);

    // Refresh button next to search reloads installed system fonts.
    await tester.tap(find.byKey(const ValueKey('font-sheet-refresh-button')));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.text('霞鹜文楷'), findsOneWidget);

    // Expand songs-style header search and verify refresh button hides cleanly.
    await tester.tap(find.byTooltip('搜索字体'));
    await tester.pumpAndSettle();

    final closedBarOpacity = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('font-sheet-refresh-button')),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(closedBarOpacity.opacity, 0);

    await tester.enterText(
      find.byKey(const ValueKey('header-search-field')),
      'wenkai',
    );
    await tester.pumpAndSettle();

    expect(find.text('微软雅黑'), findsNothing);
    expect(find.text('霞鹜文楷'), findsOneWidget);

    // Selecting applies immediately without closing the side sheet.
    await tester.tap(find.text('霞鹜文楷'));
    await tester.pumpAndSettle();
    expect(container.read(appFontSettingsProvider).fontFamily, 'LXGW WenKai');
    expect(find.byType(FontFamilySheet), findsOneWidget);

    // Closing search restores the refresh button.
    await tester.tap(find.byTooltip('取消'));
    await tester.pumpAndSettle();
    final restoredOpacity = tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byKey(const ValueKey('font-sheet-refresh-button')),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(restoredOpacity.opacity, 1);
  });

  testWidgets(
    'Mobile FontFamilySheet hides refresh button, aligns search right, and clears ShellBottomArea',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final installedFonts = [
        for (var i = 1; i <= 24; i++)
          SystemFontFamily(family: 'Font_$i', displayName: '字体 $i'),
      ];

      for (final mode in [
        AppNavigationMode.floatingCapsule,
        AppNavigationMode.native,
      ]) {
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            installedSystemFontsProvider.overrideWith(
              (_) async => installedFonts,
            ),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: const [PrismChineseStrings.delegate],
              builder: (context, child) => PrismEnvironment(
                wrapLiquidGlass: false,
                child: child ?? const SizedBox.shrink(),
              ),
              home: ShellBottomArea(
                navigationMode: mode,
                extent: 164,
                floatingExtent: 72,
                child: const FontFamilySheet(isPage: true),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('font-sheet-refresh-button')),
          findsNothing,
        );

        final searchRect = tester.getRect(find.byTooltip('搜索字体'));
        expect(searchRect.right, greaterThanOrEqualTo(390.0 - 24.0));

        final scrollable = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('app-font-import')),
          400,
          scrollable: scrollable,
        );
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -600),
        );
        await tester.pumpAndSettle();

        final importRect = tester.getRect(
          find.byKey(const ValueKey('app-font-import')),
        );
        expect(importRect.bottom, lessThanOrEqualTo(844.0 - 164.0));
      }
    },
  );

  testWidgets('Text scale section switches to custom mode and shows reset', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: const [PrismChineseStrings.delegate],
          home: PrismEnvironment(
            wrapLiquidGlass: false,
            child: const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: AppTextScaleSettingsSection(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(appTextScaleProvider).enable, isFalse);
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    expect(container.read(appTextScaleProvider).enable, isTrue);

    await container.read(appTextScaleProvider.notifier).setScale(1.2);
    await tester.pumpAndSettle();
    expect(find.text('120%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('app-text-scale-reset')));
    await tester.pumpAndSettle();
    expect(container.read(appTextScaleProvider).scale, 1.0);
  });

  test(
    'parseAndroidFontFamilyNames extracts named families and skips unnamed/alias/hidden entries',
    () {
      const fontsXml = '''
<familyset version="23">
  <family name="sans-serif">
    <font weight="400" style="normal">Roboto-Regular.ttf</font>
  </family>
  <family name="serif">
    <font weight="400" style="normal">NotoSerif-Regular.ttf</font>
  </family>
  <family name=".hidden-system-font">
    <font weight="400" style="normal">Hidden.ttf</font>
  </family>
  <family lang="zh-Hans">
    <font weight="400" style="normal" index="2">NotoSansCJK-Regular.ttc</font>
  </family>
  <alias name="arial" to="sans-serif" />
</familyset>
''';
      const customizationXml = '''
<fonts-modification version="1">
  <family name="MiSans" customizationType="new-named-family">
    <font weight="400" style="normal">MiSans-Regular.ttf</font>
  </family>
</fonts-modification>
''';
      expect(
        parseAndroidFontFamilyNames(fontsXml),
        equals(['sans-serif', 'serif']),
      );
      expect(parseAndroidFontFamilyNames(customizationXml), equals(['MiSans']));
    },
  );

  test(
    'loadAndroidSystemFonts deduplicates case-insensitively and sorts alphabetically',
    () async {
      final dir = await Directory.systemTemp.createTemp('cyshine_fonts_test_');
      addTearDown(() => dir.delete(recursive: true));

      final primary = File(p.join(dir.path, 'fonts.xml'));
      await primary.writeAsString('''
<familyset>
  <family name="serif"><font>Serif.ttf</font></family>
  <family name="sans-serif"><font>Sans.ttf</font></family>
  <family name=".Internal"><font>Internal.ttf</font></family>
</familyset>
''');
      final custom = File(p.join(dir.path, 'fonts_customization.xml'));
      await custom.writeAsString('''
<fonts-modification version="1">
  <family name="SERIF"><font>Serif2.ttf</font></family>
  <family name="HarmonyOS_Sans"><font>Harmony.ttf</font></family>
  <family name="MiSans"><font>MiSans.ttf</font></family>
</fonts-modification>
''');

      final fonts = await loadAndroidSystemFonts(
        configPaths: [
          primary.path,
          p.join(dir.path, 'missing_file.xml'),
          custom.path,
        ],
      );
      expect(
        fonts.map((f) => f.family).toList(),
        equals(['HarmonyOS_Sans', 'MiSans', 'sans-serif', 'serif']),
      );
    },
  );

  test('AppTheme.fontFallbackFor adapts to Android and Windows platforms', () {
    const zhCn = [Locale('zh', 'CN')];

    expect(
      AppTheme.fontFallbackFor(
        platform: TargetPlatform.android,
        locales: zhCn,
        fontFamily: null,
      ),
      isEmpty,
    );
    expect(
      AppTheme.fontFallbackFor(
        platform: TargetPlatform.android,
        locales: zhCn,
        fontFamily: 'serif',
      ),
      equals(['Roboto']),
    );
    expect(
      AppTheme.fontFallbackFor(
        platform: TargetPlatform.windows,
        locales: zhCn,
        fontFamily: null,
      ),
      equals(['Microsoft YaHei UI']),
    );
    expect(
      AppTheme.fontFallbackFor(
        platform: TargetPlatform.windows,
        locales: zhCn,
        fontFamily: 'Consolas',
      ),
      equals(['Segoe UI', 'Microsoft YaHei UI']),
    );
  });
}
