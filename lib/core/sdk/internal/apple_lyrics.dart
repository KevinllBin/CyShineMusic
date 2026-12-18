import 'package:xml/xml.dart';

import '../../models/lyric_info.dart';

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

LyricInfo convertAppleTtmlLyrics(String ttml) {
  if (ttml.isEmpty || ttml.length > 2 * 1024 * 1024) {
    return const LyricInfo(lyric: '');
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(ttml);
  } on XmlException {
    return const LyricInfo(lyric: '');
  }
  final body = document.childElements.firstOrNull?.childElements
      .where((node) => node.name.local == 'body')
      .firstOrNull;
  if (body == null) return const LyricInfo(lyric: '');

  final lines = <String>[];
  final wordLines = <String>[];
  for (final line in body.descendantElements.where(
    (node) => node.name.local == 'p',
  )) {
    final start = _ttmlMilliseconds(line.getAttribute('begin'));
    final content = line.children.where(
      (node) => node is! XmlElement || !_isTtmlAnnotation(node),
    );
    final text = content.map(_ttmlText).join().trim();
    if (text.isEmpty) continue;
    if (start == null) {
      lines.add(text);
      continue;
    }
    final timestamp = _lrcTimestamp(start);
    lines.add('$timestamp$text');
    final words = StringBuffer();
    for (final word in content) {
      if (word is! XmlElement) {
        if (words.isNotEmpty) words.write(_ttmlText(word));
        continue;
      }
      final begin = _ttmlMilliseconds(word.getAttribute('begin'));
      final end = _ttmlMilliseconds(word.getAttribute('end'));
      if (begin == null || end == null || begin < start || end <= begin) {
        continue;
      }
      words.write('<${begin - start},${end - begin}>${word.innerText}');
    }
    if (words.isNotEmpty) wordLines.add('$timestamp$words');
  }
  return LyricInfo(
    lyric: lines.join('\n'),
    lxlyric: wordLines.isEmpty || wordLines.length != lines.length
        ? null
        : wordLines.join('\n'),
  );
}

String _ttmlText(XmlNode node) => node is XmlText ? node.value : node.innerText;

bool _isTtmlAnnotation(XmlElement node) => node.attributes.any(
  (attribute) =>
      attribute.name.local == 'role' &&
      const {'x-bg', 'x-translation', 'x-roman'}.contains(attribute.value),
);

int? _ttmlMilliseconds(String? value) {
  if (value == null) return null;
  if (value.contains(':')) return _milliseconds(value);
  final match = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h)$').firstMatch(value);
  if (match == null) return null;
  final number = double.parse(match.group(1)!);
  if (!number.isFinite) return null;
  final scale = switch (match.group(2)) {
    'h' => 3600000,
    'm' => 60000,
    's' => 1000,
    _ => 1,
  };
  final milliseconds = number * scale;
  return milliseconds.isFinite ? milliseconds.round() : null;
}

String _lrcTimestamp(int milliseconds) {
  final minutes = (milliseconds ~/ 60000).toString().padLeft(2, '0');
  final seconds = (milliseconds ~/ 1000 % 60).toString().padLeft(2, '0');
  final fraction = (milliseconds % 1000).toString().padLeft(3, '0');
  return '[$minutes:$seconds.$fraction]';
}
