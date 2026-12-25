enum AppleMusicService {
  ceru('ceru', '聆澜'),
  ikun('ikun', 'ikun');

  const AppleMusicService(this.code, this.label);

  final String code;
  final String label;

  static AppleMusicService fromCode(String? code) =>
      switch (code?.trim().toLowerCase()) {
        'ikun' => AppleMusicService.ikun,
        _ => AppleMusicService.ceru,
      };
}

class AppleMusicException implements Exception {
  const AppleMusicException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef AppleMusicMedia = ({
  String url,
  String adamId,
  String keyEndpoint,
  String? codec,
});
