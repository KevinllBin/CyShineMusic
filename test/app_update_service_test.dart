import 'dart:convert';

import 'package:cy_shine_music/core/services/app_update_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  group('app version comparison', () {
    test('accepts a v-prefixed semantic version', () {
      expect(parseAppVersion('v1.2.3'), Version(1, 2, 3));
      expect(parseAppVersion('V2.0.0'), Version(2, 0, 0));
    });

    test('compares semantic components instead of version text', () {
      expect(
        isNewerAppVersion(currentVersion: '1.9.9', latestVersion: '1.10.0'),
        isTrue,
      );
    });

    test('does not report an equal version as newer', () {
      expect(
        isNewerAppVersion(currentVersion: '1.10.0', latestVersion: 'v1.10.0'),
        isFalse,
      );
    });

    test('ignores build metadata when comparing app versions', () {
      expect(parseAppVersion('1.2.3+42'), Version(1, 2, 3));
      expect(
        isNewerAppVersion(currentVersion: '1.2.3+1', latestVersion: '1.2.3+99'),
        isFalse,
      );
    });

    test('rejects invalid versions without throwing', () {
      expect(parseAppVersion('not-a-version'), isNull);
      expect(parseAppVersion('v'), isNull);
      expect(
        isNewerAppVersion(currentVersion: 'invalid', latestVersion: '2.0.0'),
        isFalse,
      );
      expect(
        isNewerAppVersion(currentVersion: '1.0.0', latestVersion: 'invalid'),
        isFalse,
      );
    });
  });

  group('release tag parsing', () {
    test('parses Android v-prefixed tags and rejects Windows/prerelease', () {
      expect(
        parseReleaseTagVersion('v1.2.3', platform: AppReleasePlatform.android),
        Version(1, 2, 3),
      );
      expect(
        parseReleaseTagVersion('V2.0.0', platform: AppReleasePlatform.android),
        Version(2, 0, 0),
      );
      expect(
        parseReleaseTagVersion(
          'win-v1.0.0',
          platform: AppReleasePlatform.android,
        ),
        isNull,
      );
      expect(
        parseReleaseTagVersion(
          'dev-v1.1.0-abc',
          platform: AppReleasePlatform.android,
        ),
        isNull,
      );
      expect(
        parseReleaseTagVersion(
          'v1.2.0-beta.1',
          platform: AppReleasePlatform.android,
        ),
        isNull,
      );
    });

    test('parses Windows win-v tags and rejects Android/prerelease', () {
      expect(
        parseReleaseTagVersion(
          'win-v1.0.0',
          platform: AppReleasePlatform.windows,
        ),
        Version(1, 0, 0),
      );
      expect(
        parseReleaseTagVersion('v1.1.4', platform: AppReleasePlatform.windows),
        isNull,
      );
      expect(
        parseReleaseTagVersion(
          'win-v1.0.0-rc.1',
          platform: AppReleasePlatform.windows,
        ),
        isNull,
      );
    });
  });

  group('AppUpdateService', () {
    test('picks the highest matching Android release and ignores Windows', () async {
      final dio = _dioReturning([
        {
          'tag_name': 'win-v9.0.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/win-v9.0.0',
          'name': 'CyshineMusic Windows 9.0.0',
          'draft': false,
          'prerelease': false,
        },
        {
          'tag_name': 'v1.9.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/v1.9.0',
          'name': 'CyshineMusic 1.9.0',
          'draft': false,
          'prerelease': false,
        },
        {
          'tag_name': 'v1.10.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/v1.10.0',
          'name': 'CyshineMusic 1.10.0',
          'draft': false,
          'prerelease': false,
        },
      ]);
      addTearDown(dio.close);

      final release = await AppUpdateService(
        dio: dio,
        platform: AppReleasePlatform.android,
      ).fetchLatestRelease();

      expect(release, isNotNull);
      expect(release!.version, Version(1, 10, 0));
      expect(release.tagName, 'v1.10.0');
      expect(release.title, 'CyshineMusic 1.10.0');
      expect(
        release.pageUri,
        Uri.parse(
          'https://github.com/KevinllBin/CyShineMusic/releases/tag/v1.10.0',
        ),
      );
    });

    test('picks the highest matching Windows release and ignores Android', () async {
      final dio = _dioReturning([
        {
          'tag_name': 'v2.0.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/v2.0.0',
          'name': 'CyshineMusic 2.0.0',
          'draft': false,
          'prerelease': false,
        },
        {
          'tag_name': 'win-v1.0.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/win-v1.0.0',
          'name': 'CyshineMusic Windows 1.0.0',
          'draft': false,
          'prerelease': false,
        },
        {
          'tag_name': 'win-v1.2.0',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/win-v1.2.0',
          'name': 'CyshineMusic Windows 1.2.0',
          'draft': false,
          'prerelease': false,
        },
      ]);
      addTearDown(dio.close);

      final release = await AppUpdateService(
        dio: dio,
        platform: AppReleasePlatform.windows,
      ).fetchLatestRelease();

      expect(release, isNotNull);
      expect(release!.version, Version(1, 2, 0));
      expect(release.tagName, 'win-v1.2.0');
      expect(release.title, 'CyshineMusic Windows 1.2.0');
    });

    for (final field in ['draft', 'prerelease']) {
      test('ignores a $field release', () async {
        final dio = _dioReturning([
          {
            'tag_name': 'v2.0.0',
            'html_url':
                'https://github.com/KevinllBin/CyShineMusic/releases/tag/v2.0.0',
            field: true,
          },
        ]);
        addTearDown(dio.close);

        expect(
          await AppUpdateService(
            dio: dio,
            platform: AppReleasePlatform.android,
          ).fetchLatestRelease(),
          isNull,
        );
      });
    }

    test('returns null when only another platform has releases', () async {
      final dio = _dioReturning([
        {
          'tag_name': 'v1.1.4',
          'html_url':
              'https://github.com/KevinllBin/CyShineMusic/releases/tag/v1.1.4',
          'draft': false,
          'prerelease': false,
        },
      ]);
      addTearDown(dio.close);

      expect(
        await AppUpdateService(
          dio: dio,
          platform: AppReleasePlatform.windows,
        ).fetchLatestRelease(),
        isNull,
      );
    });

    test('rejects a response that is not a JSON list', () async {
      final dio = _dioReturning({'tag_name': 'v2.0.0'});
      addTearDown(dio.close);

      await expectLater(
        AppUpdateService(
          dio: dio,
          platform: AppReleasePlatform.android,
        ).fetchLatestRelease(),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects a release URL outside the project GitHub releases', () async {
      final dio = _dioReturning([
        {
          'tag_name': 'v2.0.0',
          'html_url': 'https://example.com/releases/tag/v2.0.0',
        },
      ]);
      addTearDown(dio.close);

      await expectLater(
        AppUpdateService(
          dio: dio,
          platform: AppReleasePlatform.android,
        ).fetchLatestRelease(),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

Dio _dioReturning(Object? responseData) {
  return Dio(BaseOptions(baseUrl: 'https://api.github.com'))
    ..httpClientAdapter = _FakeAdapter(responseData);
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.responseData);

  final Object? responseData;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(
      options.uri,
      Uri.parse(
        'https://api.github.com/repos/KevinllBin/CyShineMusic/releases?per_page=30',
      ),
    );
    return ResponseBody.fromString(
      jsonEncode(responseData),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
