import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/apple_music_service.dart';
import '../sdk/catalog/apple_music_catalog.dart';
import '../sdk/catalog/ceru_apple_music_client.dart';
import '../sdk/catalog/ikun_apple_music_client.dart';
import 'settings_store.dart';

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

final appleMusicCatalogProvider = Provider<AppleMusicCatalog>(
  (ref) => AppleMusicCatalog(ref.watch(_appleMusicDioProvider)),
);
final ikunAppleMusicClientProvider = Provider<IkunAppleMusicClient>(
  (ref) => IkunAppleMusicClient(ref.watch(_appleMusicDioProvider)),
);
final ceruAppleMusicClientProvider = Provider<CeruAppleMusicClient>(
  (ref) => CeruAppleMusicClient(ref.watch(_appleMusicDioProvider)),
);

final appleMusicCardProvider =
    AsyncNotifierProvider<AppleMusicCardStore, String?>(
      AppleMusicCardStore.new,
    );
final ceruAppleMusicCardProvider =
    AsyncNotifierProvider<AppleMusicCardStore, String?>(
      () => AppleMusicCardStore(AppleMusicService.ceru),
    );

AsyncNotifierProvider<AppleMusicCardStore, String?> appleMusicCardFor(
  AppleMusicService service,
) => switch (service) {
  AppleMusicService.ikun => appleMusicCardProvider,
  AppleMusicService.ceru => ceruAppleMusicCardProvider,
  AppleMusicService.directory => throw ArgumentError.value(service, 'service'),
};

String appleMusicCardRequiredMessage(AppleMusicService service) =>
    service == AppleMusicService.directory
    ? '请在设置 → 音源与网络 → Apple Music 中导入卡密并选择服务'
    : '请在设置 → 音源与网络 → Apple Music 中导入 ${service.label} 卡密';

final appleMusicServiceProvider =
    AsyncNotifierProvider<AppleMusicServiceStore, AppleMusicService>(
      AppleMusicServiceStore.new,
    );

class AppleMusicServiceStore extends AsyncNotifier<AppleMusicService> {
  static const _key = 'apple_music_service';
  static const _legacyCeruCode = 'linglan';

  @override
  FutureOr<AppleMusicService> build() {
    final code = ref.watch(sharedPreferencesProvider).getString(_key);
    final ikunFuture = ref.watch(appleMusicCardProvider.future);
    final ceruFuture = ref.watch(ceruAppleMusicCardProvider.future);
    final ikun = ref.read(appleMusicCardProvider);
    final ceru = ref.read(ceruAppleMusicCardProvider);
    if (!ikun.isLoading && !ceru.isLoading) {
      return _choose(
        code,
        _hasCard(ikun.asData?.value),
        _hasCard(ceru.asData?.value),
      );
    }
    return Future.wait([
      _loadCardAvailability(ikunFuture),
      _loadCardAvailability(ceruFuture),
    ]).then((cards) => _choose(code, cards[0], cards[1]));
  }

  static AppleMusicService _choose(String? code, bool hasIkun, bool hasCeru) {
    if (hasCeru &&
        (code == AppleMusicService.ceru.name ||
            code == _legacyCeruCode ||
            !hasIkun)) {
      return AppleMusicService.ceru;
    }
    return hasIkun ? AppleMusicService.ikun : AppleMusicService.directory;
  }

  static bool _hasCard(String? card) => card != null && card.isNotEmpty;

  static Future<bool> _loadCardAvailability(Future<String?> card) =>
      card.then(_hasCard, onError: (Object _) => false);

  Future<void> save(
    AppleMusicService service, {
    Map<AppleMusicService, String> cards = const {},
  }) async {
    final imports = {
      for (final entry in cards.entries)
        if (entry.value.trim() case final card when card.isNotEmpty)
          entry.key: card,
    };
    if (!imports.containsKey(service) &&
        !_hasCard(await ref.read(appleMusicCardFor(service).future))) {
      throw AppleMusicException('请输入 ${service.label} 卡密');
    }
    await Future.wait([
      for (final entry in imports.entries)
        ref.read(appleMusicCardFor(entry.key).notifier)._validate(entry.value),
    ]);

    try {
      for (final entry in imports.entries) {
        await ref
            .read(appleMusicCardFor(entry.key).notifier)
            ._write(entry.value);
      }
      await select(service);
    } finally {
      for (final importedService in imports.keys) {
        ref.invalidate(appleMusicCardFor(importedService));
      }
    }
  }

  Future<void> select(AppleMusicService service) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (!await prefs.setString(_key, service.name)) {
      throw const AppleMusicException('无法保存 Apple Music 服务设置');
    }
    ref.invalidateSelf();
  }
}

class AppleMusicCardStore extends AsyncNotifier<String?> {
  AppleMusicCardStore([this.service = AppleMusicService.ikun]);

  final AppleMusicService service;
  static const _storage = FlutterSecureStorage();
  static const _legacyCeruCardKey = 'apple_music_linglan_card';
  String get _key => 'apple_music_${service.name}_card';

  @override
  Future<String?> build() async {
    try {
      var card = (await _storage.read(key: _key))?.trim();
      if (service == AppleMusicService.ceru && (card == null || card.isEmpty)) {
        card = (await _storage.read(key: _legacyCeruCardKey))?.trim();
      }
      return card == null || card.isEmpty ? null : card;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _validate(String card) async {
    if (card.isEmpty || card.length > 4096 || RegExp(r'\s').hasMatch(card)) {
      throw AppleMusicException('请输入有效的 ${service.label} 卡密');
    }
    await switch (service) {
      AppleMusicService.ikun =>
        ref.read(ikunAppleMusicClientProvider).validateCard(card),
      AppleMusicService.ceru =>
        ref.read(ceruAppleMusicClientProvider).validateCard(card),
      AppleMusicService.directory => throw ArgumentError.value(
        service,
        'service',
      ),
    };
  }

  Future<void> _write(String card) => _storage.write(key: _key, value: card);

  Future<void> clear() async {
    if (service == AppleMusicService.ceru) {
      await _storage.delete(key: _legacyCeruCardKey);
    }
    await _storage.delete(key: _key);
    state = const AsyncData(null);
  }
}
