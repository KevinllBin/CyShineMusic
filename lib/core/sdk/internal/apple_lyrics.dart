/// IKUN's `chase` contains absolute word boundaries. The player consumes
/// `<offsetMs,durationMs>` relative to the timestamp at the start of each line.
String? convertAppleWordLyrics(String lyric) {
  if (lyric.trim().isEmpty) return null;
  if (RegExp(r'<\d+,\d+>').hasMatch(lyric)) return lyric;
  final lineTime = RegExp(r'^\[([\d:.]+)\]');
  final wordTime = RegExp(r'<([\d:.]+)>');
  final output = <String>[];
  for (final line in lyric.split('\n')) {
    final leading = lineTime.firstMatch(line);
    final base = _milliseconds(leading?.group(1));
    if (leading == null || base == null) continue;
    final matches = wordTime.allMatches(line).toList();
    final words = StringBuffer();
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final next = i + 1 < matches.length ? matches[i + 1] : null;
      final text = line
          .substring(match.end, next?.start ?? line.length)
          .replaceAll('\r', '');
      if (text.isEmpty) continue;
      final start = _milliseconds(match.group(1));
      final end = _milliseconds(next?.group(1));
      if (start == null || start < base) continue;
      final duration = end == null ? 500 : (end - start).clamp(1, 60000);
      words.write('<${start - base},$duration>$text');
    }
    if (words.isNotEmpty) output.add('${leading.group(0)}$words');
  }
  return output.isEmpty ? null : output.join('\n');
}

int? _milliseconds(String? timestamp) {
  if (timestamp == null) return null;
  final parts = timestamp.split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  var seconds = 0.0;
  for (final part in parts) {
    final number = double.tryParse(part);
    if (number == null || !number.isFinite || number < 0) return null;
    seconds = seconds * 60 + number;
  }
  return (seconds * 1000).round();
}
