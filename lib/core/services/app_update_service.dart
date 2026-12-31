import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/dio_factory.dart';
import '../storage/settings_store.dart';

const _githubApiBaseUrl = 'https://api.github.com';
const _releasesPath = '/repos/KevinllBin/CyShineMusic/releases';

enum AppReleasePlatform { android, ios, windows }

AppReleasePlatform currentAppReleasePlatform() {
  if (Platform.isWindows) return AppReleasePlatform.windows;
  if (Platform.isIOS) return AppReleasePlatform.ios;
  return AppReleasePlatform.android;
}

class AppRelease {
  const AppRelease({
    required this.version,
    required this.tagName,
    required this.pageUri,
    required this.title,
  });

  final Version version;
  final String tagName;
  final Uri pageUri;
  final String title;
}

class AppUpdateService {
  AppUpdateService({required Dio dio, AppReleasePlatform? platform})
    : _dio = dio,
      _platform = platform ?? currentAppReleasePlatform();

  final Dio _dio;
  final AppReleasePlatform _platform;

  Future<AppRelease?> fetchLatestRelease() async {
    final response = await _dio.get<Object?>(
      _releasesPath,
      queryParameters: const {'per_page': 30},
    );
    final data = response.data;
    if (data is! List) {
      throw const FormatException('GitHub releases response is not a list');
    }

    AppRelease? best;
    for (final item in data) {
      if (item is! Map) {
        throw const FormatException('GitHub release entry is not an object');
      }
      if (item['draft'] == true || item['prerelease'] == true) continue;

      final tagName = item['tag_name']?.toString().trim() ?? '';
      final version = parseReleaseTagVersion(tagName, platform: _platform);
      if (version == null) continue;

      final pageValue = item['html_url']?.toString().trim() ?? '';
      final pageUri = Uri.tryParse(pageValue);
      if (!_isGithubReleaseUri(pageUri)) {
        throw const FormatException('GitHub release fields are invalid');
      }

      final name = item['name']?.toString().trim();
      final candidate = AppRelease(
        version: version,
        tagName: tagName,
        pageUri: pageUri!,
        title: name == null || name.isEmpty ? tagName : name,
      );
      if (best == null || candidate.version > best.version) {
        best = candidate;
      }
    }
    return best;
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final adapterMode = ref.watch(
    settingsProvider.select((settings) => settings.networkAdapterMode),
  );
  final platform = currentAppReleasePlatform();
  final dio = _createGithubDio(adapterMode: adapterMode, platform: platform);
  ref.onDispose(dio.close);
  return AppUpdateService(dio: dio, platform: platform);
});

typedef ExternalUriLauncher = Future<bool> Function(Uri uri);

final externalUriLauncherProvider = Provider<ExternalUriLauncher>((ref) {
  return (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
});

Version? parseReleaseTagVersion(
  String tagName, {
  required AppReleasePlatform platform,
}) {
  final trimmed = tagName.trim();
  final String remainder;
  switch (platform) {
    case AppReleasePlatform.ios:
      if (!trimmed.toLowerCase().startsWith('ios-v')) return null;
      remainder = trimmed.substring(5);
    case AppReleasePlatform.windows:
      if (trimmed.length <= 5 ||
          !trimmed.toLowerCase().startsWith('win-v')) {
        return null;
      }
      remainder = trimmed.substring(5);
    case AppReleasePlatform.android:
      if (trimmed.length <= 1 ||
          !(trimmed.startsWith('v') || trimmed.startsWith('V'))) {
        return null;
      }
      remainder = trimmed.substring(1);
  }
  if (remainder.startsWith('v') || remainder.startsWith('V')) {
    return null;
  }
  final parsed = parseAppVersion(remainder);
  if (parsed == null || parsed.isPreRelease) return null;
  return parsed;
}

Version? parseAppVersion(String value) {
  var normalized = value.trim();
  if (normalized.startsWith('v') || normalized.startsWith('V')) {
    normalized = normalized.substring(1);
  }
  normalized = normalized.split('+').first;
  if (normalized.isEmpty) return null;
  try {
    return Version.parse(normalized);
  } on FormatException {
    return null;
  }
}

bool isNewerAppVersion({
  required String currentVersion,
  required String latestVersion,
}) {
  final current = parseAppVersion(currentVersion);
  final latest = parseAppVersion(latestVersion);
  return current != null && latest != null && latest > current;
}

Dio _createGithubDio({
  NetworkAdapterMode? adapterMode,
  required AppReleasePlatform platform,
}) {
  final userAgent = switch (platform) {
    AppReleasePlatform.ios => 'CyShineMusic-iOS',
    AppReleasePlatform.windows => 'CyShineMusic-Windows',
    AppReleasePlatform.android => 'CyShineMusic-Android',
  };
  return createDio(
    BaseOptions(
      baseUrl: _githubApiBaseUrl,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
      sendTimeout: const Duration(seconds: 5),
      responseType: ResponseType.json,
      headers: {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': userAgent,
      },
    ),
    adapterMode: adapterMode,
  );
}

bool _isGithubReleaseUri(Uri? uri) {
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
    return false;
  }
  return uri.path.toLowerCase().startsWith(
    '/kevinllbin/cyshinemusic/releases/',
  );
}
