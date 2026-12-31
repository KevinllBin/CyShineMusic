import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ikun_sdk/ikun_sdk.dart';

const ikunDirectAvailable = IkunTransport.available;
const ikunCardRequiredMessage = ikunDirectAvailable
    ? '请在设置 → 音源与网络 → ikun 直连中导入卡密'
    : '当前版本未包含 ikun 直连模块';

final ikunCardProvider = AsyncNotifierProvider<IkunCardStore, String?>(
  IkunCardStore.new,
);

class IkunCardStore extends AsyncNotifier<String?> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'ikun_direct_card';

  @override
  Future<String?> build() async {
    if (!ikunDirectAvailable) return null;
    try {
      final card = (await _storage.read(key: _key))?.trim();
      return card == null || card.isEmpty ? null : card;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String value) async {
    if (!ikunDirectAvailable) {
      throw const FormatException(ikunCardRequiredMessage);
    }
    final card = value.trim();
    if (card.isEmpty || card.length > 4096 || RegExp(r'\s').hasMatch(card)) {
      throw const FormatException('请输入有效的卡密');
    }
    await _storage.write(key: _key, value: card);
    ref.invalidateSelf();
  }

  Future<void> clear() async {
    await _storage.delete(key: _key);
    ref.invalidateSelf();
  }
}
