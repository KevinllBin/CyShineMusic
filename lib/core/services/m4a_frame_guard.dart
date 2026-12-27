import 'dart:typed_data';

/// Check the output at MP4 sample boundaries, before it reaches a decoder.
void validateM4aFrames(
  Uint8List audio,
  List<int> sizes, {
  required String codec,
  required int fragment,
}) {
  final alac = codec == 'alac';
  if (!alac && codec != 'mp4a') return;
  var offset = 0;
  for (var i = 0; i < sizes.length; i++) {
    final size = sizes[i];
    if (size <= 0 || size > audio.length - offset) {
      throw InvalidAudioFrames(codec, fragment, i);
    }
    final element = audio[offset] >> 5;
    final channel = element == 0 || element == 1 || element == 3;
    final invalidChannel =
        alac &&
        channel &&
        (size < 3 ||
            audio[offset] & 1 != 0 ||
            audio[offset + 1] != 0 ||
            audio[offset + 2] & 0xe0 != 0);
    if ((element == 7 && size > 1) || invalidChannel) {
      throw InvalidAudioFrames(codec, fragment, i);
    }
    offset += size;
  }
  if (offset != audio.length) {
    throw InvalidAudioFrames(codec, fragment, sizes.length);
  }
}

class InvalidAudioFrames implements Exception {
  const InvalidAudioFrames(this.codec, this.fragment, this.sample);
  final String codec;
  final int fragment;
  final int sample;

  @override
  String toString() => '音源返回了损坏的音频帧（$codec，分片 $fragment，帧 $sample）';
}
