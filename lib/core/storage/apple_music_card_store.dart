import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../sdk/catalog/apple_music_catalog.dart';
import 'settings_store.dart';
import '../models/enums.dart';

final appleMusicCatalogProvider = Provider<AppleMusicCatalog>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 10),
    ),
  );
  ref.onDispose(dio.close);
  return AppleMusicCatalog(dio);
});

final appleMusicCardProvider =
    AsyncNotifierProvider<AppleMusicCardStore, String?>(
      AppleMusicCardStore.new,
    );

class AppleMusicCardStore extends AsyncNotifier<String?> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'apple_music_ikun_card';

  @override
  Future<String?> build() async {
    try {
      final card = await _storage.read(key: _key);
      return card == null || card.trim().isEmpty ? null : card.trim();
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> save(String input) async {
    final card = input.trim();
    if (card.isEmpty || card.length > 4096 || RegExp(r'\s').hasMatch(card)) {
      throw const AppleMusicException('请输入有效的 ikun 卡密');
    }
    await ref.read(appleMusicCatalogProvider).validateCard(card);
    await _storage.write(key: _key, value: card);
    state = AsyncData(card);
  }

  Future<void> clear() async {
    await _storage.delete(key: _key);
    state = const AsyncData(null);
  }
}

final effectiveSearchSourcesProvider = Provider<Set<MusicSource>>((ref) {
  final enabled = ref.watch(
    settingsProvider.select((s) => s.enabledSearchSources),
  );
  final card = ref.watch(appleMusicCardProvider.select((s) => s.asData?.value));
  return Set.unmodifiable({
    ...enabled.where((source) => source != MusicSource.am),
    if (card != null && card.isNotEmpty) MusicSource.am,
  });
});
