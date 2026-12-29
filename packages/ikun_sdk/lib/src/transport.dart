import 'package:dio/dio.dart';

import '../ikun_sdk.dart' show IkunDirectException, IkunOperation;

/// A source checkout without the private SDK must never transmit a card.
final class IkunTransport {
  IkunTransport(Dio dio, String appVersion);

  static const available = false;

  Future<Map<String, dynamic>> post({
    required IkunOperation operation,
    required Map<String, dynamic> arguments,
  }) async {
    throw const IkunDirectException('当前版本未包含 ikun 直连模块');
  }
}
