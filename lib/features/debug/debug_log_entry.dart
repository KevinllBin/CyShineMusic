import 'dart:convert';

import '../../core/services/log_category.dart';

enum DebugLogLevel {
  info('信息'),
  success('成功'),
  warning('警告'),
  error('错误');

  const DebugLogLevel(this.label);

  final String label;
}

enum DebugLogFilter {
  all('全部'),
  errors('错误'),
  playback('播放'),
  smartTransition('智能过渡'),
  musicSource('音源'),
  download('下载'),
  search('搜索'),
  application('应用');

  const DebugLogFilter(this.label);

  final String label;

  AppLogCategory? get category => switch (this) {
    DebugLogFilter.all || DebugLogFilter.errors => null,
    DebugLogFilter.playback => AppLogCategory.playback,
    DebugLogFilter.smartTransition => AppLogCategory.smartTransition,
    DebugLogFilter.musicSource => AppLogCategory.musicSource,
    DebugLogFilter.download => AppLogCategory.download,
    DebugLogFilter.search => AppLogCategory.search,
    DebugLogFilter.application => AppLogCategory.application,
  };
}

class DebugLogEntry {
  const DebugLogEntry({
    required this.id,
    required this.rawLine,
    required this.timestamp,
    required this.timeLabel,
    required this.fullTimestampLabel,
    required this.scope,
    required this.category,
    required this.level,
    required this.message,
    required this.searchCorpus,
  });

  final int id;
  final String rawLine;
  final DateTime? timestamp;
  final String timeLabel;
  final String fullTimestampLabel;
  final String scope;
  final AppLogCategory category;
  final DebugLogLevel level;
  final String message;
  final String searchCorpus;

  bool get isCrash => scope == 'crash-diagnostic';

  static final _fullLinePattern = RegExp(
    r'^(\d{4}-\d{2}-\d{2}T[^\s]+)\s+\[([^\]]+)\]\s*(.*)$',
  );
  static final _scopeOnlyPattern = RegExp(r'^\[([^\]]+)\]\s*(.*)$');
  static final _benignFailureMetricPattern = RegExp(
    r'\b(?:error|errors|fail|failed)\s*=\s*(?:0|null|none|false)\b',
    caseSensitive: false,
  );
  static final _errorPattern = RegExp(
    r'(?:^|[\s:=\[\(\.,;])(error|exception|fail|failed|fatal|crash|uncaught)(?:$|[\s:=\]\)\.,;])|失败|错误|异常|崩溃',
    caseSensitive: false,
  );
  static final _warningPattern = RegExp(
    r'(?:^|[\s:=\[\(\.,;])(warn|warning|timeout|timed out|retry|retrying|fallback|unavailable|omitted|denied|cancelled|canceled|skipped)(?:$|[\s:=\]\)\.,;])|警告|超时|跳过|不可用',
    caseSensitive: false,
  );
  static final _successPattern = RegExp(
    r'(?:^|[\s:=\[\(\.,;])(ok|done|success|succeeded|completed|ready|connected)(?:$|[\s:=\]\)\.,;])|granted=true|ok=true|成功|完成',
    caseSensitive: false,
  );

  factory DebugLogEntry.parse(String rawLine, {required int id}) {
    final trimmed = rawLine.trimRight();
    DateTime? timestamp;
    var scope = 'log';
    var message = trimmed;

    final fullMatch = _fullLinePattern.firstMatch(trimmed);
    if (fullMatch != null) {
      timestamp = DateTime.tryParse(fullMatch.group(1)!)?.toLocal();
      scope = fullMatch.group(2)!.trim();
      message = fullMatch.group(3)!.trim();
    } else {
      final scopeMatch = _scopeOnlyPattern.firstMatch(trimmed);
      if (scopeMatch != null) {
        scope = scopeMatch.group(1)!.trim();
        message = scopeMatch.group(2)!.trim();
      }
    }
    if (scope.isEmpty) scope = 'log';
    if (message.isEmpty) message = trimmed;

    final category = logCategoryForScope(scope);
    final level = _classifyLevel(scope, message);
    final timeLabel = timestamp == null ? '' : _formatTime(timestamp);
    final fullTimestampLabel = timestamp == null
        ? ''
        : _formatFullTimestamp(timestamp);
    final corpus = '$scope $message $timeLabel ${category.label} ${level.label}'
        .toLowerCase();

    return DebugLogEntry(
      id: id,
      rawLine: trimmed,
      timestamp: timestamp,
      timeLabel: timeLabel,
      fullTimestampLabel: fullTimestampLabel,
      scope: scope,
      category: category,
      level: level,
      message: message,
      searchCorpus: corpus,
    );
  }

  bool matches(DebugLogFilter filter, List<String> queryTokens) {
    final filterMatched = switch (filter) {
      DebugLogFilter.all => true,
      DebugLogFilter.errors => level == DebugLogLevel.error,
      _ => category == filter.category,
    };
    if (!filterMatched) return false;
    for (final token in queryTokens) {
      if (!searchCorpus.contains(token)) return false;
    }
    return true;
  }

  static List<String> tokenizeQuery(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];
    return normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
  }

  static DebugLogLevel _classifyLevel(String scope, String message) {
    if (scope == 'crash-diagnostic') return DebugLogLevel.error;
    final sanitized = message.replaceAll(_benignFailureMetricPattern, '');
    if (_errorPattern.hasMatch(sanitized)) return DebugLogLevel.error;
    if (_warningPattern.hasMatch(sanitized)) return DebugLogLevel.warning;
    if (_successPattern.hasMatch(sanitized)) return DebugLogLevel.success;
    return DebugLogLevel.info;
  }

  static String _formatTime(DateTime value) {
    final h = value.hour.toString().padLeft(2, '0');
    final m = value.minute.toString().padLeft(2, '0');
    final s = value.second.toString().padLeft(2, '0');
    final ms = value.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  static String _formatFullTimestamp(DateTime value) {
    final y = value.year.toString().padLeft(4, '0');
    final mo = value.month.toString().padLeft(2, '0');
    final d = value.day.toString().padLeft(2, '0');
    return '$y-$mo-$d ${_formatTime(value)}';
  }
}

/// Formats embedded JSON objects and `key=value` segments for easier inspection
/// in the detail sheet. Returns null when formatting produces no improvement.
String? formatDebugLogDetails(String message) {
  final source = message.trim();
  if (source.isEmpty) return null;

  var formatted = _prettyPrintEmbeddedJson(source);
  if (formatted.contains(' stack=')) {
    formatted = formatted.replaceFirst(' stack=', '\nstack=\n');
  }
  if (!formatted.contains('\n')) {
    final pairBreak = _breakKeyValuePairs(formatted);
    if (pairBreak != null) formatted = pairBreak;
  }

  final normalizedFormatted = formatted.trim();
  if (normalizedFormatted == source) return null;
  return normalizedFormatted;
}

String _prettyPrintEmbeddedJson(String input) {
  const encoder = JsonEncoder.withIndent('  ');
  final buffer = StringBuffer();
  var index = 0;

  while (index < input.length) {
    final char = input[index];
    if (char == '{' || char == '[') {
      final end = _findBalancedJsonEnd(input, index);
      if (end != null && end - index > 16) {
        final candidate = input.substring(index, end + 1);
        try {
          final decoded = jsonDecode(candidate);
          final pretty = encoder.convert(decoded);
          if (buffer.isNotEmpty && !buffer.toString().endsWith('\n')) {
            buffer.write('\n');
          }
          buffer.write(pretty);
          if (end + 1 < input.length) buffer.write('\n');
          index = end + 1;
          while (index < input.length && input[index] == ' ') {
            index++;
          }
          continue;
        } catch (_) {
          // Not valid JSON; keep scanning literally.
        }
      }
    }
    buffer.write(char);
    index++;
  }
  return buffer.toString();
}

int? _findBalancedJsonEnd(String input, int start) {
  final open = input[start];
  final close = open == '{' ? '}' : ']';
  var depth = 0;
  var inString = false;
  var escaped = false;

  for (var i = start; i < input.length; i++) {
    final ch = input[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == open) {
      depth++;
    } else if (ch == close) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

String? _breakKeyValuePairs(String input) {
  final matches = RegExp(r'\s+(?=[a-zA-Z_][\w.-]*=)').allMatches(input);
  if (matches.length < 2) return null;
  return input.replaceAll(RegExp(r'\s+(?=[a-zA-Z_][\w.-]*=)'), '\n');
}
