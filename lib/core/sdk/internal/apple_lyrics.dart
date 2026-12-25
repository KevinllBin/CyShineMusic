import 'package:xml/xml.dart';

import '../../models/lyric_info.dart';

/// iKun's `chase` contains absolute word boundaries. The player consumes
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
  final root = document.childElements.firstOrNull;
  if (root == null) return const LyricInfo(lyric: '');
  final body = root.childElements
      .where((node) => node.name.local == 'body')
      .firstOrNull;
  if (body == null) return const LyricInfo(lyric: '');

  final head = root.childElements
      .where((node) => node.name.local == 'head')
      .firstOrNull;
  final headTranslations = _extractHeadAnnotations(
    head,
    containerLocal: 'translations',
    entryLocal: 'translation',
  );
  final headRomans = _extractHeadAnnotations(
    head,
    containerLocal: 'transliterations',
    entryLocal: 'transliteration',
  );

  final lines = <String>[];
  final wordLines = <String>[];
  final transLines = <String>[];
  final romanLines = <String>[];
  var hasWordTimings = false;

  for (final line in body.descendantElements.where(
    (node) => node.name.local == 'p',
  )) {
    final start = _ttmlMilliseconds(line.getAttribute('begin'));
    final content = line.children.where(
      (node) => node is! XmlElement || !_isTtmlAnnotation(node),
    );
    final text = _collapseLineText(content.map(_ttmlText).join());
    if (text.isEmpty) continue;
    if (start == null) {
      lines.add(text);
      continue;
    }
    final timestamp = _lrcTimestamp(start);
    lines.add('$timestamp$text');

    final lineKey = _attributeByLocal(line, 'key')?.trim();
    final inlineTrans = _inlineAnnotationText(line, 'x-translation');
    final transText = inlineTrans.isNotEmpty
        ? inlineTrans
        : (lineKey != null ? headTranslations[lineKey] : null) ?? '';
    if (transText.isNotEmpty) {
      transLines.add('$timestamp$transText');
    }

    final inlineRoman = _inlineAnnotationText(line, 'x-roman');
    final romanText = inlineRoman.isNotEmpty
        ? inlineRoman
        : (lineKey != null ? headRomans[lineKey] : null) ?? '';
    if (romanText.isNotEmpty) {
      romanLines.add('$timestamp$romanText');
    }

    final words = StringBuffer();
    for (final word in content) {
      if (word is! XmlElement) {
        if (words.isNotEmpty) {
          words.write(_collapseWhitespacePreservingSingle(_ttmlText(word)));
        }
        continue;
      }
      final begin = _ttmlMilliseconds(word.getAttribute('begin'));
      final dur = _ttmlMilliseconds(word.getAttribute('dur'));
      final end =
          _ttmlMilliseconds(word.getAttribute('end')) ??
          (begin != null && dur != null ? begin + dur : null);
      if (begin == null || end == null || begin < start || end <= begin) {
        continue;
      }
      final wordText = _collapseWhitespacePreservingSingle(word.innerText);
      if (wordText.isEmpty) continue;
      words.write('<${begin - start},${end - begin}>$wordText');
    }
    if (words.isNotEmpty) {
      hasWordTimings = true;
      wordLines.add('$timestamp$words');
    } else {
      wordLines.add('$timestamp$text');
    }
  }
  return LyricInfo(
    lyric: lines.join('\n'),
    tlyric: transLines.isEmpty ? null : transLines.join('\n'),
    rlyric: romanLines.isEmpty ? null : romanLines.join('\n'),
    lxlyric: hasWordTimings ? wordLines.join('\n') : null,
  );
}

Map<String, String> _extractHeadAnnotations(
  XmlElement? head, {
  required String containerLocal,
  required String entryLocal,
}) {
  if (head == null) return const {};
  final result = <String, String>{};
  for (final container in head.descendantElements.where(
    (node) => node.name.local == containerLocal,
  )) {
    for (final entry in container.childElements.where(
      (node) => node.name.local == entryLocal,
    )) {
      for (final textNode in entry.descendantElements.where(
        (node) => node.name.local == 'text',
      )) {
        final key = _attributeByLocal(textNode, 'for')?.trim();
        if (key == null || key.isEmpty || result.containsKey(key)) continue;
        final text = _collapseLineText(textNode.innerText);
        if (text.isNotEmpty) result[key] = text;
      }
    }
  }
  return result;
}

String _inlineAnnotationText(XmlElement line, String role) {
  final parts = <String>[];
  for (final element in line.descendantElements) {
    if (_attributeByLocal(element, 'role') != role) continue;
    final text = _collapseLineText(element.innerText);
    if (text.isNotEmpty && !parts.contains(text)) {
      parts.add(text);
    }
  }
  return parts.join(' ');
}

String? _attributeByLocal(XmlElement node, String localName) {
  for (final attribute in node.attributes) {
    if (attribute.name.local == localName) return attribute.value;
  }
  return null;
}

String _ttmlText(XmlNode node) => node is XmlText ? node.value : node.innerText;

String _collapseLineText(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

String _collapseWhitespacePreservingSingle(String value) =>
    value.replaceAll(RegExp(r'[\r\n]+'), ' ');

bool _isTtmlAnnotation(XmlElement node) => node.attributes.any(
  (attribute) =>
      attribute.name.local == 'role' &&
      const {'x-bg', 'x-translation', 'x-roman'}.contains(attribute.value),
);

int? _ttmlMilliseconds(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains(':')) return _milliseconds(trimmed);
  final match = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h)?$').firstMatch(trimmed);
  if (match == null) return null;
  final number = double.parse(match.group(1)!);
  if (!number.isFinite) return null;
  final scale = switch (match.group(2)) {
    'h' => 3600000,
    'm' => 60000,
    'ms' => 1,
    _ => 1000,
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
