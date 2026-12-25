import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_info.dart';
import '../models/enums.dart';
import '../models/music_info.dart';
import '../models/music_url.dart';
import 'apple_cbcs_decoder.dart';
import 'apple_cbcs_stream_server.dart';
import 'cenc_stream_server.dart';
import 'music_source_models.dart';
import 'qmc2_stream_server.dart';
import 'temari_ffi_decryptor.dart';

const _ikunBaseUrl = 'https://c.wwwweb.top';
const _ikunKeyVersion = 2;
const _ikunServerPublicKey =
    'fede1bd4bc71534361ece6bc0b3a0b9c7f62905ff18be6adebd36a4239f8221c';
const _ikunProofSecret =
    'fd52ce14ed57efd8c18f3cdb4bd293c0340c7b1f8ac5ba0ba0b060a36baa616c';
const _ikunDeviceId = '6416bab29c6250a67575d81de25beacf8175e47ce9a6a674';

const kIkunDirectSourceId = 'builtin-ikun-direct';
const _ikunWyQualities = <Quality>[
  Quality.master,
  Quality.atmosPlus,
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunTxQualities = <Quality>[
  Quality.master,
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunKgQualities = <Quality>[
  Quality.master,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunQsQualities = <Quality>[
  Quality.atmos,
  Quality.hires,
  Quality.flac24bit,
  Quality.flac,
  Quality.k320,
  Quality.k128,
];
const _ikunAmQualities = kAppleMusicQualities;

final ikunDirectSource = MusicSourceRecord(
  id: kIkunDirectSourceId,
  name: 'ikun · 直连',
  description: '直连取流',
  author: 'CyShineMusic',
  homepage: _ikunBaseUrl,
  version: '1',
  origin: 'builtin',
  importedAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  capabilities: const {
    MusicSource.wy: _ikunWyQualities,
    MusicSource.tx: _ikunTxQualities,
    MusicSource.kg: _ikunKgQualities,
    MusicSource.kw: _ikunTxQualities,
    MusicSource.qs: _ikunQsQualities,
    MusicSource.am: _ikunAmQualities,
  },
);

final _ikunDioProvider = Provider<Dio>((ref) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

final ikunDirectClientProvider = Provider<IkunDirectClient>((ref) {
  final qmcServer = Qmc2StreamServer();
  final cencServer = CencStreamServer();
  final appleCbcsServer = AppleCbcsStreamServer();
  ref.onDispose(() {
    unawaited(qmcServer.dispose());
    unawaited(cencServer.dispose());
    unawaited(appleCbcsServer.dispose());
  });
  return IkunDirectClient(
    dio: ref.watch(_ikunDioProvider),
    streamServer: qmcServer,
    cencServer: cencServer,
    appleCbcsServer: appleCbcsServer,
    appVersion: ref.watch(appVersionProvider),
  );
});

class IkunDirectClient {
  IkunDirectClient({
    required Dio dio,
    required Qmc2StreamServer streamServer,
    CencStreamServer? cencServer,
    AppleCbcsStreamServer? appleCbcsServer,
    required this.appVersion,
  }) : _dio = dio,
       _streamServer = streamServer,
       _cencServer = cencServer ?? CencStreamServer(),
       _appleCbcsServer = appleCbcsServer ?? AppleCbcsStreamServer();

  final Dio _dio;
  final Qmc2StreamServer _streamServer;
  final CencStreamServer _cencServer;
  final AppleCbcsStreamServer _appleCbcsServer;
  final String appVersion;
  _IkunSession? _session;
  Future<_IkunSession>? _openingSession;

  Future<MusicUrl> resolve({
    required MusicInfo music,
    required Quality quality,
    required String card,
  }) async {
    final platform = _platformFor(music.source);
    if (platform == null) throw const IkunDirectException('直连不支持该平台');
    final musicId = _musicId(music);
    if (musicId.isEmpty) throw const IkunDirectException('歌曲缺少直连 ID');
    final wireQuality = _wireQuality(music.source, quality);
    final body = await _request(
      path: '/app/getUrl',
      body: {
        'platform': platform,
        'musicId': musicId,
        'quality': wireQuality,
        'authst': card,
      },
    );
    if ((body['code'] as num?)?.toInt() != 200) {
      throw IkunDirectException(
        body['message']?.toString() ?? body['msg']?.toString() ?? '取流失败',
      );
    }
    final rawUrl = body['url']?.toString().trim() ?? '';
    if (!RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(rawUrl)) {
      throw const IkunDirectException('没有返回有效播放地址');
    }
    final responseQuality = _fromWireQuality(
      music.source,
      Quality.tryFromCode(body['quality']?.toString() ?? '') ?? quality,
    );
    final ekey = body['ekey']?.toString().trim() ?? '';
    if (platform == 'qs' && ekey.isNotEmpty) {
      final registered = await _cencServer.register(
        upstreamUrl: rawUrl,
        cekHex: ekey,
        headers: const {'Referer': 'https://www.douyin.com/'},
      );
      final token = Uri.parse(registered.url).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: registered.url,
        type: responseQuality,
        fileName: 'stream.${registered.extension}',
        release: () async {
          if (released) return;
          released = true;
          await _cencServer.release(token);
        },
      );
    }
    if (platform == 'am') {
      final adamIdText = body['adamId']?.toString().trim() ?? '';
      final adamId = adamIdText.isEmpty ? musicId : adamIdText;
      final codec = body['codec']?.toString().trim();
      final rawKeyEndpoint = body['keyEndpoint']?.toString().trim() ?? '';
      final keyEndpoint = rawKeyEndpoint.startsWith('/')
          ? rawKeyEndpoint
          : '/app/key';
      final localUrl = await _appleCbcsServer.register(
        playlistUrl: rawUrl,
        codec: codec,
        fetchTemplate: (uri) => _fetchAppleMusicTemplate(
          keyEndpoint: keyEndpoint,
          adamId: adamId,
          uri: uri,
          card: card,
        ),
      );
      final token = Uri.parse(localUrl).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: localUrl,
        type: responseQuality,
        fileName: 'stream.m4a',
        release: () async {
          if (released) return;
          released = true;
          await _appleCbcsServer.release(token);
        },
      );
    }
    if (ekey.isNotEmpty && (platform == 'qq' || platform == 'kuwo')) {
      final extension = _streamExtension(
        body['format']?.toString() ?? '',
        rawUrl,
        quality,
      );
      final localUrl = await _streamServer.register(
        upstreamUrl: rawUrl,
        ekey: ekey,
        extension: extension,
      );
      final token = Uri.parse(localUrl).pathSegments.first.split('.').first;
      var released = false;
      return MusicUrl(
        url: localUrl,
        type: responseQuality,
        fileName: 'stream.$extension',
        release: () async {
          if (released) return;
          released = true;
          await _streamServer.release(token);
        },
      );
    }
    return MusicUrl(
      url: rawUrl,
      type: responseQuality,
      fileName: _fileNameFromUrl(rawUrl),
    );
  }

  Future<Map<String, dynamic>> postAppJson({
    required String path,
    required Map<String, dynamic> body,
  }) => _request(path: path, body: body);

  Future<Map<String, dynamic>> _request({
    required String path,
    required Map<String, dynamic> body,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final session = await _getSession();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final nonce = _randomBytes(12);
      final sid = session.id;
      final aad = 'ikun-req|v1|POST|$path||$sid|$ts|${_hex(nonce)}';
      final ciphertext = await _seal(
        session.clientToServer,
        nonce,
        utf8.encode(jsonEncode(body)),
        aad,
      );
      final response = await _dio.post<List<int>>(
        '$_ikunBaseUrl$path',
        data: ciphertext,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            'X-Proto-Ver': '1',
            'X-Sid': sid,
            'X-Ts': '$ts',
            'X-Nonce': base64.encode(nonce),
            'Content-Type': 'application/octet-stream',
          },
        ),
      );
      final status = response.statusCode ?? 0;
      final encrypted = response.headers.value('x-encrypted') == '1';
      final bytes = Uint8List.fromList(response.data ?? const []);
      Map<String, dynamic> decoded;
      if (encrypted) {
        final responseNonce = _decodeBase64(
          response.headers.value('x-nonce') ?? '',
        );
        final responseAad =
            'ikun-resp|v1|POST|$path||$sid|$status|${_hex(responseNonce)}';
        final plain = await _open(
          session.serverToClient,
          responseNonce,
          bytes,
          responseAad,
        );
        decoded = _jsonMap(plain);
      } else {
        decoded = _jsonMap(bytes);
      }
      if (status == HttpStatus.unauthorized &&
          decoded['needHandshake'] == true &&
          attempt == 0) {
        _session = null;
        continue;
      }
      if (status < 200 || status >= 300) {
        throw IkunDirectException(
          decoded['message']?.toString() ?? '接口响应 $status',
        );
      }
      return decoded;
    }
    throw const IkunDirectException('会话已失效');
  }

  Future<_IkunSession> _getSession() async {
    final current = _session;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (current != null && current.expiresAt > now + 60000) return current;
    final pending = _openingSession;
    if (pending != null) return pending;
    final opening = _openSession();
    _openingSession = opening;
    try {
      final session = await opening;
      _session = session;
      return session;
    } finally {
      _openingSession = null;
    }
  }

  Future<_IkunSession> _openSession() async {
    final algorithm = X25519();
    final keyPair = await algorithm.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final serverKey = SimplePublicKey(
      _hexBytes(_ikunServerPublicKey),
      type: KeyPairType.x25519,
    );
    final shared = await algorithm.sharedSecretKey(
      keyPair: keyPair,
      remotePublicKey: serverKey,
    );
    final sharedBytes = await shared.extractBytes();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final nonce = _randomBytes(12);
    final salt = Uint8List(20)
      ..setAll(0, _int64Be(timestamp))
      ..setAll(8, nonce);
    final requestKey = await _derive(sharedBytes, salt, 'ikun-app-v1-hs-req');
    final responseKey = await _derive(sharedBytes, salt, 'ikun-app-v1-hs-resp');
    final publicHex = _hex(publicKey.bytes);
    final nonceHex = _hex(nonce);
    final proofMessage =
        'ikun-proof-v1|1|$_ikunKeyVersion|$timestamp|$nonceHex|$publicHex|'
        '$_ikunDeviceId|${_platformName()}|$appVersion|0';
    final proof = await Hmac.sha256().calculateMac(
      utf8.encode(proofMessage),
      secretKey: SecretKey(_hexBytes(_ikunProofSecret)),
    );
    final inner = utf8.encode(
      jsonEncode({
        'deviceId': _ikunDeviceId,
        'platform': _platformName(),
        'appVer': appVersion,
        'envFlags': 0,
        'proof': _hex(proof.bytes),
      }),
    );
    final handshakeAad =
        'ikun-hs|v1|k$_ikunKeyVersion|t$timestamp|$publicHex|$nonceHex';
    final ciphertext = await _seal(requestKey, nonce, inner, handshakeAad);
    final response = await _dio.post<Map<String, dynamic>>(
      '$_ikunBaseUrl/app/handshake',
      data: {
        'protoVer': 1,
        'keyVer': _ikunKeyVersion,
        'ts': timestamp,
        'clientPub': base64.encode(publicKey.bytes),
        'nonce': base64.encode(nonce),
        'ciphertext': base64.encode(ciphertext),
      },
      options: Options(responseType: ResponseType.json),
    );
    if ((response.statusCode ?? 0) != HttpStatus.ok || response.data is! Map) {
      throw const IkunDirectException('握手失败');
    }
    final outer = Map<String, dynamic>.from(response.data!);
    final responseNonce = _decodeBase64(outer['nonce']?.toString() ?? '');
    final handshakeResponseAad =
        'ikun-hs-resp|v1|k$_ikunKeyVersion|t$timestamp|$publicHex|'
        '${_hex(responseNonce)}';
    final plain = await _open(
      responseKey,
      responseNonce,
      _decodeBase64(outer['ciphertext']?.toString() ?? ''),
      handshakeResponseAad,
    );
    final value = _jsonMap(plain);
    final id = value['sessionId']?.toString().toLowerCase() ?? '';
    final key = _decodeBase64(value['sessionKey']?.toString() ?? '');
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) || key.length != 32) {
      throw const IkunDirectException('握手返回了无效会话');
    }
    final clientToServer = await _derive(key, _hexBytes(id), 'ikun-app-v1-c2s');
    final serverToClient = await _derive(key, _hexBytes(id), 'ikun-app-v1-s2c');
    final expiresIn = (value['expiresIn'] as num?)?.toInt() ?? 120;
    final serverTime = (value['serverTime'] as num?)?.toInt() ?? timestamp;
    return _IkunSession(
      id: id,
      clientToServer: clientToServer,
      serverToClient: serverToClient,
      expiresAt: serverTime + expiresIn * 1000,
    );
  }

  Future<AppleTemplateDecryptor> _fetchAppleMusicTemplate({
    required String keyEndpoint,
    required String adamId,
    required String uri,
    required String card,
  }) async {
    final targetMusicId = uri == 'skd://itunes.apple.com/P000000000/s1/e1'
        ? '0'
        : adamId;
    final body = await _request(
      path: keyEndpoint,
      body: {
        'source': 'am',
        'musicId': targetMusicId,
        'uri': uri,
        'authst': card,
      },
    );
    if ((body['code'] as num?)?.toInt() != 200) {
      throw IkunDirectException(
        body['message']?.toString() ?? body['msg']?.toString() ?? '获取密钥失败',
      );
    }
    final data = body['data'];
    if (data is! Map) {
      throw const IkunDirectException('密钥响应缺少 data');
    }
    return parseAppleTemplateDecryptor(Map<String, dynamic>.from(data));
  }

  static String? _platformFor(MusicSource source) => switch (source) {
    MusicSource.wy => 'wyy',
    MusicSource.tx => 'qq',
    MusicSource.kg => 'kugou',
    MusicSource.kw => 'kuwo',
    MusicSource.qs => 'qs',
    MusicSource.am => 'am',
    _ => null,
  };

  static String _musicId(MusicInfo music) {
    final value = music.source == MusicSource.kg
        ? (music.meta.hash ?? music.meta.songId)
        : music.meta.songId;
    var id = value.toString().trim();
    if (music.source == MusicSource.kw) {
      id = id.replaceFirst(RegExp(r'^MUSIC_', caseSensitive: false), '');
    }
    return id;
  }

  static String _wireQuality(MusicSource source, Quality quality) {
    if (source == MusicSource.am) {
      return switch (quality) {
        Quality.master || Quality.hires || Quality.flac24bit => 'hires',
        Quality.flac || Quality.ape || Quality.wav => 'flac',
        _ => '320k',
      };
    }
    if (quality == Quality.flac24bit) return 'hires';
    if (source != MusicSource.wy) return quality.code;
    return switch (quality) {
      Quality.atmos => 'atmos_plus',
      Quality.atmosPlus => 'atmos',
      _ => quality.code,
    };
  }

  static Quality _fromWireQuality(MusicSource source, Quality quality) {
    if (source != MusicSource.wy) return quality;
    return switch (quality) {
      Quality.atmos => Quality.atmosPlus,
      Quality.atmosPlus => Quality.atmos,
      _ => quality,
    };
  }

  static String _streamExtension(String format, String url, Quality quality) {
    final value = format.toLowerCase();
    if (value.contains('mgg') || value.contains('ogg')) return 'ogg';
    if (value.contains('flac') || value.contains('mflac')) return 'flac';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mgg') || path.endsWith('.ogg')) return 'ogg';
    if (path.endsWith('.mflac') || path.endsWith('.flac')) return 'flac';
    return quality.extension == 'mp3' ? 'ogg' : quality.extension;
  }

  static String? _fileNameFromUrl(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    if (path.isEmpty) return null;
    final name = path.split('/').last.trim();
    return name.contains('.') ? name : null;
  }

  static String _platformName() => Platform.isWindows ? 'windows' : 'android';

  static Uint8List _randomBytes(int length) => Uint8List.fromList([
    for (var index = 0; index < length; index++) Random.secure().nextInt(256),
  ]);

  static List<int> _int64Be(int value) => [
    (value >> 56) & 0xff,
    (value >> 48) & 0xff,
    (value >> 40) & 0xff,
    (value >> 32) & 0xff,
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ];

  static Future<Uint8List> _derive(
    List<int> key,
    List<int> salt,
    String info,
  ) async {
    final derived = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(key),
      nonce: salt,
      info: utf8.encode(info),
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  static Future<Uint8List> _seal(
    List<int> key,
    List<int> nonce,
    List<int> plain,
    String aad,
  ) async {
    final box = await Chacha20.poly1305Aead().encrypt(
      plain,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: utf8.encode(aad),
    );
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }

  static Future<Uint8List> _open(
    List<int> key,
    List<int> nonce,
    List<int> cipherTextWithMac,
    String aad,
  ) async {
    if (cipherTextWithMac.length < 16) {
      throw const IkunDirectException('响应密文长度无效');
    }
    final split = cipherTextWithMac.length - 16;
    final box = SecretBox(
      cipherTextWithMac.sublist(0, split),
      nonce: nonce,
      mac: Mac(cipherTextWithMac.sublist(split)),
    );
    try {
      return Uint8List.fromList(
        await Chacha20.poly1305Aead().decrypt(
          box,
          secretKey: SecretKey(key),
          aad: utf8.encode(aad),
        ),
      );
    } catch (_) {
      throw const IkunDirectException('响应校验失败');
    }
  }

  static Map<String, dynamic> _jsonMap(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {}
    throw const IkunDirectException('响应格式无效');
  }

  static Uint8List _decodeBase64(String value) {
    try {
      return Uint8List.fromList(base64.decode(value));
    } catch (_) {
      throw const IkunDirectException('响应 Base64 无效');
    }
  }

  static List<int> _hexBytes(String value) {
    if (value.length.isOdd) throw const IkunDirectException('十六进制字段长度无效');
    return [
      for (var index = 0; index < value.length; index += 2)
        int.parse(value.substring(index, index + 2), radix: 16),
    ];
  }

  static String _hex(Iterable<int> value) =>
      value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

class _IkunSession {
  const _IkunSession({
    required this.id,
    required this.clientToServer,
    required this.serverToClient,
    required this.expiresAt,
  });

  final String id;
  final Uint8List clientToServer;
  final Uint8List serverToClient;
  final int expiresAt;
}

class IkunDirectException implements Exception {
  const IkunDirectException(this.message);

  final String message;

  @override
  String toString() => message;
}
