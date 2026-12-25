import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/apple_music_service.dart';
import '../music_sources/ikun_direct_source.dart';
import '../sdk/catalog/apple_music_catalog.dart';
import '../sdk/catalog/ceru_apple_music_client.dart';
import '../sdk/catalog/ikun_apple_music_client.dart';
import 'settings_store.dart';

const appleMusicCardRequiredMessage = '请在设置 → 音源与网络 → Apple Music 中导入聆澜卡密';

final _appleMusicDioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 10),
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

final appleMusicCatalogProvider = Provider<AppleMusicCatalog>((ref) {
  final storefront = ref.watch(
    settingsProvider.select((s) => s.appleMusicStorefront),
  );
  return AppleMusicCatalog(
    ref.watch(_appleMusicDioProvider),
    storefront: storefront.code,
  );
});
final ceruAppleMusicClientProvider = Provider<CeruAppleMusicClient>(
  (ref) => CeruAppleMusicClient(ref.watch(_appleMusicDioProvider)),
);

final ikunAppleMusicClientProvider = Provider<IkunAppleMusicClient>(
  (ref) => IkunAppleMusicClient(ref.watch(ikunDirectClientProvider).postAppJson),
);

final ceruAppleMusicCardProvider =
    AsyncNotifierProvider<AppleMusicCardStore, String?>(
      AppleMusicCardStore.new,
    );

class AppleMusicCardStore extends AsyncNotifier<String?> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'apple_music_ceru_card';
  static const _legacyCeruCardKey = 'apple_music_linglan_card';

  @override
  Future<String?> build() async {
    try {
      var card = (await _storage.read(key: _key))?.trim();
      if (card == null || card.isEmpty) {
        card = (await _storage.read(key: _legacyCeruCardKey))?.trim();
      }
      return card == null || card.isEmpty ? null : card;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> save(String value) async {
    final card = value.trim();
    if (card.isEmpty || card.length > 4096 || RegExp(r'\s').hasMatch(card)) {
      throw const AppleMusicException('请输入有效的聆澜卡密');
    }
    await ref.read(ceruAppleMusicClientProvider).validateCard(card);
    await _storage.write(key: _key, value: card);
    ref.invalidateSelf();
  }

  Future<void> clear() async {
    await _storage.delete(key: _legacyCeruCardKey);
    await _storage.delete(key: _key);
    ref.invalidateSelf();
  }
}
