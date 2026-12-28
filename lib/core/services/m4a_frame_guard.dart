import 'dart:typed_data';

/// Check the output at MP4 sample boundaries, before it reaches a decoder.
void validateM4aFrames(
  Uint8List audio,
  List<int> sizes, {
  required String codec,
  required int fragment,
  int frameLength = 0,
}) {
  final alac = codec == 'alac';
  if (!alac && codec != 'mp4a') return;
  var offset = 0;
  for (var i = 0; i < sizes.length; i++) {
    final size = sizes[i];
    if (size <= 0 || size > audio.length - offset) {
      throw InvalidAudioFrames(codec, fragment, i);
    }
    final invalid = alac
        ? !_hasAlacChannel(audio, offset, size, frameLength)
        : audio[offset] >> 5 == 7 && size > 1;
    if (invalid) {
      throw InvalidAudioFrames(codec, fragment, i);
    }
    offset += size;
  }
  if (offset != audio.length) {
    throw InvalidAudioFrames(codec, fragment, sizes.length);
  }
}

// Check the first audio element, including packets with leading ancillary data.
// An unknown tag is not evidence that the packet contains decodable samples.
bool _hasAlacChannel(Uint8List data, int offset, int size, int frameLength) {
  var bit = offset * 8;
  final end = bit + size * 8;
  int read(int count) {
    if (bit + count > end) throw const FormatException();
    var value = 0;
    while (count > 0) {
      final remaining = 8 - (bit & 7);
      final take = count < remaining ? count : remaining;
      final part = (data[bit >> 3] >> (remaining - take)) & ((1 << take) - 1);
      value = (value << take) | part;
      bit += take;
      count -= take;
    }
    return value;
  }

  try {
    while (bit + 3 <= end) {
      switch (read(3)) {
        case 0: // Single channel
        case 1: // Channel pair
        case 3: // Low-frequency channel
          bit += 4;
          if (read(12) != 0) return false;
          final partial = read(1) != 0;
          if (read(2) == 3) return false;
          bit++; // Uncompressed flag
          if (partial) {
            final count = read(32);
            if (count == 0 || (frameLength > 0 && count > frameLength)) {
              return false;
            }
          }
          return bit < end;
        case 4: // Data stream element
          bit += 4;
          final align = read(1) != 0;
          var bytes = read(8);
          if (bytes == 255) bytes += read(8);
          if (align) bit = (bit + 7) & ~7;
          bit += bytes * 8;
        case 6: // Fill element
          var bytes = read(4);
          if (bytes == 15) bytes += read(8) - 1;
          bit += bytes * 8;
        default: // Unsupported coupling/program config, or end before audio
          return false;
      }
    }
  } on FormatException {
    return false;
  }
  return false;
}

class InvalidAudioFrames implements Exception {
  const InvalidAudioFrames(this.codec, this.fragment, this.sample);
  final String codec;
  final int fragment;
  final int sample;

  @override
  String toString() => '音源返回了损坏的音频帧（$codec，分片 $fragment，帧 $sample）';
}
