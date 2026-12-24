import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:cy_shine_music/core/storage/windows_legacy_support_dir_migration.dart';

void main() {
  late Directory tempRoot;
  late Directory legacyCompanyDir;
  late Directory legacyDir;
  late Directory targetDir;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('cyshine-win-mig-');
    legacyCompanyDir = Directory(p.join(tempRoot.path, 'com.cyshine'));
    legacyDir = Directory(p.join(legacyCompanyDir.path, 'CyShineMusic'));
    targetDir = Directory(p.join(tempRoot.path, 'CyShineMusic'));
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<File> writeFile(Directory root, String relativePath, String content) {
    final file = File(p.join(root.path, relativePath));
    file.parent.createSync(recursive: true);
    return file.writeAsString(content);
  }

  test(
    'migrates legacy directory into pre-created empty target, rewrites font path, and cleans up com.cyshine',
    () async {
      await targetDir.create(recursive: true);
      final legacyFontPath = p.windows.join(
        legacyDir.path,
        'fonts',
        'abc.ttf',
      );
      await writeFile(
        legacyDir,
        'shared_preferences.json',
        jsonEncode({
          'flutter.theme_mode': 'dark',
          'flutter.app_custom_font_path': legacyFontPath,
        }),
      );
      await writeFile(legacyDir, 'flutter_secure_storage.dat', 'encrypted');
      await writeFile(legacyDir, p.join('music_sources', 'demo.js'), '// js');
      await writeFile(legacyDir, p.join('local_artwork_v1', 'a.png'), 'png');
      await writeFile(legacyDir, p.join('fonts', 'abc.ttf'), 'font');

      final migrated = await migrateWindowsLegacySupportDirectory(
        targetDir: targetDir,
        legacyDir: legacyDir,
      );

      expect(migrated, isTrue);
      expect(await legacyDir.exists(), isFalse);
      expect(await legacyCompanyDir.exists(), isFalse);
      expect(
        await File(p.join(targetDir.path, 'flutter_secure_storage.dat'))
            .readAsString(),
        'encrypted',
      );
      expect(
        await File(p.join(targetDir.path, 'music_sources', 'demo.js'))
            .readAsString(),
        '// js',
      );
      expect(
        await File(p.join(targetDir.path, 'local_artwork_v1', 'a.png'))
            .readAsString(),
        'png',
      );
      expect(
        await File(p.join(targetDir.path, 'fonts', 'abc.ttf')).readAsString(),
        'font',
      );

      final migratedPrefs =
          jsonDecode(
                await File(
                  p.join(targetDir.path, 'shared_preferences.json'),
                ).readAsString(),
              )
              as Map<String, dynamic>;
      expect(migratedPrefs['flutter.theme_mode'], 'dark');
      expect(
        migratedPrefs['flutter.app_custom_font_path'],
        p.windows.join(targetDir.path, 'fonts', 'abc.ttf'),
      );
    },
  );

  test('does not overwrite or delete legacy data when target is non-empty',
      () async {
    await writeFile(
      legacyDir,
      'shared_preferences.json',
      jsonEncode({'flutter.theme_mode': 'light'}),
    );
    await writeFile(
      targetDir,
      'shared_preferences.json',
      jsonEncode({'flutter.theme_mode': 'dark'}),
    );

    final migrated = await migrateWindowsLegacySupportDirectory(
      targetDir: targetDir,
      legacyDir: legacyDir,
    );

    expect(migrated, isFalse);
    expect(await legacyDir.exists(), isTrue);
    final targetPrefs =
        jsonDecode(
              await File(
                p.join(targetDir.path, 'shared_preferences.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(targetPrefs['flutter.theme_mode'], 'dark');
    final legacyPrefs =
        jsonDecode(
              await File(
                p.join(legacyDir.path, 'shared_preferences.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(legacyPrefs['flutter.theme_mode'], 'light');
  });

  test('returns false cleanly when legacy directory does not exist', () async {
    await targetDir.create(recursive: true);

    final migrated = await migrateWindowsLegacySupportDirectory(
      targetDir: targetDir,
      legacyDir: legacyDir,
    );

    expect(migrated, isFalse);
    expect(await targetDir.exists(), isTrue);
  });

  test('preserves com.cyshine directory when sibling folder exists', () async {
    await targetDir.create(recursive: true);
    await writeFile(legacyDir, 'desktop_volume.json', '{"volume":0.5}');
    final siblingDir = Directory(p.join(legacyCompanyDir.path, 'OtherApp'));
    await siblingDir.create(recursive: true);

    final migrated = await migrateWindowsLegacySupportDirectory(
      targetDir: targetDir,
      legacyDir: legacyDir,
    );

    expect(migrated, isTrue);
    expect(await legacyDir.exists(), isFalse);
    expect(await legacyCompanyDir.exists(), isTrue);
    expect(await siblingDir.exists(), isTrue);
    expect(
      await File(p.join(targetDir.path, 'desktop_volume.json')).readAsString(),
      '{"volume":0.5}',
    );
  });

  test('leaves custom font path untouched when it points outside legacy dir',
      () async {
    await targetDir.create(recursive: true);
    const externalFontPath = r'C:\Windows\Fonts\segoeui.ttf';
    await writeFile(
      legacyDir,
      'shared_preferences.json',
      jsonEncode({'flutter.app_custom_font_path': externalFontPath}),
    );

    final migrated = await migrateWindowsLegacySupportDirectory(
      targetDir: targetDir,
      legacyDir: legacyDir,
    );

    expect(migrated, isTrue);
    final migratedPrefs =
        jsonDecode(
              await File(
                p.join(targetDir.path, 'shared_preferences.json'),
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(migratedPrefs['flutter.app_custom_font_path'], externalFontPath);
  });
}
