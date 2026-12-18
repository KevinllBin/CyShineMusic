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
