enum AppleMusicService {
  directory('公开目录'),
  ikun('ikun'),
  ceru('聆澜');

  const AppleMusicService(this.label);

  final String label;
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
