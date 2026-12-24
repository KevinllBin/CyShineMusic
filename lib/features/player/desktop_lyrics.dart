import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/services/desktop_window_service.dart';
import '../../core/storage/settings_store.dart';
import 'lyric_parser.dart';
import 'player_models.dart';

enum DesktopLyricSubtitle {
  auto('优先翻译，其次罗马音或下一句'),
  roman('优先罗马音'),
  next('下一句'),
  none('只显示原文');

  const DesktopLyricSubtitle(this.label);
  final String label;
}

enum DesktopLyricColor {
  aqua('晴空', 0x98fff0, 0x55ccff),
  gold('暖阳', 0xfff6b2, 0xffb06b),
  pink('樱花', 0xffd0ef, 0xff84a7),
  purple('紫藤', 0xe6ceff, 0xaa9aff),
  white('纯白', 0xffffff, 0xffffff);

  const DesktopLyricColor(this.label, this.top, this.bottom);
  final String label;
  final int top;
  final int bottom;

  int get argb => 0xff000000 | bottom;

  static DesktopLyricColor? fromArgb(int argb) {
    final rgb = argb & 0xffffff;
    for (final preset in values) {
      if (preset.bottom == rgb) return preset;
    }
    return null;
  }
}

enum DesktopLyricAlignment {
  left('左对齐'),
  center('居中'),
  right('右对齐');

  const DesktopLyricAlignment(this.label);
  final String label;
}

class DesktopLyricsOptions {
  const DesktopLyricsOptions({
    this.enabled = false,
    this.locked = false,
    this.fontSize = 34,
    this.selectedColor = defaultColorArgb,
    this.palette = defaultPalette,
    this.alignment = DesktopLyricAlignment.left,
    this.stroke = true,
    this.subtitle = DesktopLyricSubtitle.auto,
  });

  static const minSize = 18;
  static const maxSize = 60;
  static const int defaultColorArgb = 0xFFFFFFFF;
  static const List<int> defaultPalette = [
    0xFF55CCFF,
    0xFFFFB06B,
    0xFFFF84A7,
    0xFFAA9AFF,
    0xFFFFFFFF,
  ];

  final bool enabled;
  final bool locked;
  final int fontSize;
  final int selectedColor;
  final List<int> palette;
  final DesktopLyricAlignment alignment;
  final bool stroke;
  final DesktopLyricSubtitle subtitle;

  DesktopLyricColor? get matchedPreset =>
      DesktopLyricColor.fromArgb(selectedColor);
  int get effectiveTop => matchedPreset?.top ?? (selectedColor & 0xffffff);
  int get effectiveBottom =>
      matchedPreset?.bottom ?? (selectedColor & 0xffffff);
  String get colorLabel =>
      matchedPreset?.label ??
      '#${(selectedColor & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  bool get isDefaultColors =>
      selectedColor == defaultColorArgb && listEquals(palette, defaultPalette);

  static int _normalizeArgb(int value) => 0xff000000 | (value & 0xffffff);

  factory DesktopLyricsOptions.restore(String? raw) {
    if (raw == null) return const DesktopLyricsOptions();
    try {
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) {
        final size = data['fontSize'];
        final rawPalette = data['palette'];
        List<int> palette;
        if (rawPalette is List) {
          final seen = <int>{};
          palette = [
            for (final item in rawPalette)
              if (item is int && seen.add(_normalizeArgb(item)))
                _normalizeArgb(item),
          ];
        } else {
          palette = [...defaultPalette];
        }

        final rawSelected = data['selectedColor'];
        final rawCustom = data['customColor'];
        final int selectedColor;
        if (rawSelected is int) {
          selectedColor = _normalizeArgb(rawSelected);
        } else if (rawCustom is int) {
          selectedColor = _normalizeArgb(rawCustom);
          if (rawPalette == null && !palette.contains(selectedColor)) {
            palette.add(selectedColor);
          }
        } else if (data['color'] is String) {
          final preset = DesktopLyricColor.values.firstWhere(
            (v) => v.name == data['color'],
            orElse: () => DesktopLyricColor.white,
          );
          selectedColor = preset.argb;
        } else {
          selectedColor = defaultColorArgb;
        }

        return DesktopLyricsOptions(
          enabled: data['enabled'] == true,
          locked: data['locked'] == true,
          fontSize: size is int ? size.clamp(minSize, maxSize) : 34,
          selectedColor: selectedColor,
          palette: List<int>.unmodifiable(palette),
          alignment: DesktopLyricAlignment.values.firstWhere(
            (v) => v.name == data['alignment'],
            orElse: () => DesktopLyricAlignment.left,
          ),
          stroke: data['stroke'] != false,
          subtitle: DesktopLyricSubtitle.values.firstWhere(
            (v) => v.name == data['subtitle'],
            orElse: () => DesktopLyricSubtitle.auto,
          ),
        );
      }
    } on FormatException {
      // A truncated preference should not block desktop startup.
    }
    return const DesktopLyricsOptions();
  }

  String encode() => jsonEncode({
    'enabled': enabled,
    'locked': locked,
    'fontSize': fontSize,
    'selectedColor': selectedColor,
    'palette': palette,
    'alignment': alignment.name,
    'stroke': stroke,
    'subtitle': subtitle.name,
  });
}

const _prefsKey = 'desktop_lyrics_v1';

final desktopLyricsProvider =
    NotifierProvider<DesktopLyricsNotifier, DesktopLyricsOptions>(
      DesktopLyricsNotifier.new,
    );

class DesktopLyricsNotifier extends Notifier<DesktopLyricsOptions> {
  @override
  DesktopLyricsOptions build() => DesktopLyricsOptions.restore(
    ref.read(sharedPreferencesProvider).getString(_prefsKey),
  );

  void toggle() => update(enabled: !state.enabled);

  void toggleLock() {
    if (state.enabled) update(locked: !state.locked);
  }

  void selectColor(int argb) => update(selectedColor: argb);

  void saveColor(Color color, {int? replacing}) {
    final argb = DesktopLyricsOptions._normalizeArgb(color.toARGB32());
    final palette = [...state.palette];
    final normalizedReplacing = replacing == null
        ? null
        : DesktopLyricsOptions._normalizeArgb(replacing);
    final index = normalizedReplacing == null
        ? -1
        : palette.indexOf(normalizedReplacing);
    if (index >= 0) palette.removeAt(index);
    if (!palette.contains(argb)) {
      palette.insert(index < 0 ? palette.length : index, argb);
    }
    final nextSelected =
        normalizedReplacing == null || normalizedReplacing == state.selectedColor
        ? argb
        : state.selectedColor;
    update(
      palette: List<int>.unmodifiable(palette),
      selectedColor: nextSelected,
    );
  }

  void deleteColor(int argb) {
    final normalized = DesktopLyricsOptions._normalizeArgb(argb);
    final palette = state.palette
        .where((value) => value != normalized)
        .toList();
    final nextSelected = state.selectedColor == normalized
        ? (palette.isNotEmpty
              ? palette.first
              : DesktopLyricsOptions.defaultColorArgb)
        : state.selectedColor;
    update(
      palette: List<int>.unmodifiable(palette),
      selectedColor: nextSelected,
    );
  }

  void resetColors() => update(
    palette: DesktopLyricsOptions.defaultPalette,
    selectedColor: DesktopLyricsOptions.defaultColorArgb,
  );

  void cycleColor() {
    final colors = state.palette.isEmpty
        ? DesktopLyricsOptions.defaultPalette
        : state.palette;
    final currentIndex = colors.indexOf(state.selectedColor);
    update(selectedColor: colors[(currentIndex + 1) % colors.length]);
  }

  void cycleAlignment() {
    const alignments = DesktopLyricAlignment.values;
    update(alignment: alignments[(state.alignment.index + 1) % alignments.length]);
  }

  void toggleStroke() => update(stroke: !state.stroke);

  void update({
    bool? enabled,
    bool? locked,
    int? fontSize,
    int? selectedColor,
    List<int>? palette,
    DesktopLyricAlignment? alignment,
    bool? stroke,
    DesktopLyricSubtitle? subtitle,
  }) {
    state = DesktopLyricsOptions(
      enabled: enabled ?? state.enabled,
      locked: locked ?? state.locked,
      fontSize: (fontSize ?? state.fontSize).clamp(
        DesktopLyricsOptions.minSize,
        DesktopLyricsOptions.maxSize,
      ),
      selectedColor: selectedColor == null
          ? state.selectedColor
          : DesktopLyricsOptions._normalizeArgb(selectedColor),
      palette: palette == null
          ? state.palette
          : List<int>.unmodifiable(
              palette.map(DesktopLyricsOptions._normalizeArgb).toSet(),
            ),
      alignment: alignment ?? state.alignment,
      stroke: stroke ?? state.stroke,
      subtitle: subtitle ?? state.subtitle,
    );
    unawaited(
      ref.read(sharedPreferencesProvider).setString(_prefsKey, state.encode()),
    );
  }
}

/// A single line and its DirectWrite UTF-16 boundaries. Shape the entire
/// string together to preserve kerning, ligatures and fallback fonts.
class DesktopLyricLine {
  DesktopLyricLine(this.line)
    : wordEnds = _wordEnds(line),
      wordStarts = _wordTimes(line, end: false),
      wordStops = _wordTimes(line, end: true);

  final KaraokeLyricLine line;
  final Int32List wordEnds;
  final Int32List wordStarts;
  final Int32List wordStops;

  static bool _hasMatchingWords(KaraokeLyricLine line) {
    if (!line.hasWordTiming) return false;
    final joined = line.words.map((w) => w.text).join();
    return joined.trim() == line.text;
  }

  static Int32List _wordEnds(KaraokeLyricLine line) {
    if (!_hasMatchingWords(line)) return Int32List(0);
    final joined = line.words.map((w) => w.text).join();
    var offset = joined.trimLeft().length - joined.length;
    return Int32List.fromList([
      for (final word in line.words)
        (offset += word.text.length).clamp(0, line.text.length),
    ]);
  }

  static Int32List _wordTimes(KaraokeLyricLine line, {required bool end}) {
    if (!_hasMatchingWords(line)) return Int32List(0);
    return Int32List.fromList([
      for (final word in line.words) end ? word.endMs : word.startMs,
    ]);
  }

  /// Fractional word index for timed lyrics, elapsed fraction for long LRC.
  double progressAt(int ms) {
    if (wordEnds.isEmpty) {
      final span = line.endMs - line.startMs;
      return span > 0 ? ((ms - line.startMs) / span).clamp(0.0, 1.0) : 0;
    }
    for (var i = 0; i < line.words.length; ++i) {
      final word = line.words[i];
      if (ms < word.endMs) return i + word.progressAt(ms);
    }
    return wordEnds.length.toDouble();
  }

  /// Null requests the next line. Empty explicitly hides the secondary row.
  String? extraLine(DesktopLyricSubtitle mode) {
    final translation = line.translation?.trim() ?? '';
    final roman = line.roman?.trim() ?? '';
    return switch (mode) {
      DesktopLyricSubtitle.none => '',
      DesktopLyricSubtitle.next => null,
      DesktopLyricSubtitle.roman when roman.isNotEmpty => roman,
      _ when translation.isNotEmpty => translation,
      _ when roman.isNotEmpty => roman,
      _ => null,
    };
  }
}

/// Receives the existing BASS position samples even while Flutter's main
/// window is hidden. Schedules an exact one-shot timer for the next line
/// boundary so line switches never wait up to 200ms for a coarse audio sample.
class DesktopLyricsSync {
  DesktopLyricsSync(this.onError);

  final void Function(String) onError;
  DesktopLyricLine? _line;
  KaraokeLyrics? _document;
  int _index = -1;
  String? _trackId;
  Object? _lastContent;
  double? _lastProgress;
  bool _needsProgress = false;
  int _revision = 0;
  ImageProvider? _artwork;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  int _coverRevision = 0;
  Timer? _advanceTimer;
  PlayerState? _lastPlayer;
  DesktopLyricsOptions? _lastOptions;
  String _lastFamily = '';
  ImageProvider? _lastArtwork;

  // Resizing a previously static line can make it overflow its view.
  void setNeedsProgress(bool enabled) {
    _needsProgress = enabled;
  }

  void sync(
    PlayerState player,
    DesktopLyricsOptions options,
    String family, {
    ImageProvider? artwork,
  }) {
    _advanceTimer?.cancel();
    _advanceTimer = null;
    if (!options.enabled || (!player.hasTrack && !player.loading)) {
      close();
      return;
    }
    _lastPlayer = player;
    _lastOptions = options;
    _lastFamily = family;
    _lastArtwork = artwork;

    final doc = player.lyrics;
    final ms = player.position.inMilliseconds;
    final current = _line?.line;
    final previousIndex = _index;
    final sameDocument = doc == _document;
    final nextStartMs =
        sameDocument && _index >= 0 && _index + 1 < doc.lines.length
        ? doc.lines[_index + 1].startMs
        : null;
    if (doc != _document ||
        current == null ||
        ms < current.startMs ||
        ms >= current.endMs ||
        (nextStartMs != null && ms >= nextStartMs)) {
      _document = doc;
      _index = doc.isEmpty || ms < doc.lines.first.startMs
          ? -1
          : doc.activeIndex(player.position);
      final next = _index < 0 ? null : doc.lines[_index];
      if (next != current) _line = next == null ? null : DesktopLyricLine(next);
    }

    _scheduleAdvance(player, options, ms);

    final track = player.track;
    final canSkip =
        track != null && (!player.loading || player.queue.length > 1);
    final content = (
      options,
      family,
      doc,
      _index,
      artwork,
      track?.id,
      track?.title,
      track?.artist,
      player.playing,
      player.loading,
      canSkip,
    );
    if (_lastContent == content) {
      if (!_needsProgress || _line == null) return;
      final progress = _line!.progressAt(ms);
      if (progress == _lastProgress) return;
      _lastProgress = progress;
      unawaited(_progress(progress, _revision));
      return;
    }
    _lastContent = content;
    final switched = _trackId != null && _trackId != track?.id;
    _trackId = track?.id;
    final coverChanged = artwork != _artwork;
    final nextLine = _index >= 0 && _index + 1 < doc.lines.length
        ? doc.lines[_index + 1]
        : null;
    final next = nextLine?.text ?? '';
    final extra = _line?.extraLine(options.subtitle);
    final fallback = options.subtitle == DesktopLyricSubtitle.none
        ? ''
        : track?.artist ?? '等待播放';
    final preview = _line != null && extra == null;
    final subtitle = _line != null ? extra ?? next : fallback;
    final progress = _line?.progressAt(ms) ?? 0.0;
    _lastProgress = progress;
    _needsProgress = _line != null;
    unawaited(
      _present({
        'title': track?.title ?? appDisplayName,
        'artist': track?.artist ?? '',
        'switched': switched,
        'hasLyrics': _line != null,
        'clearCover': coverChanged,
        'twoLines': options.subtitle != DesktopLyricSubtitle.none,
        'preview': preview,
        'advance':
            player.playing &&
            sameDocument &&
            previousIndex >= 0 &&
            _index == previousIndex + 1 &&
            ms - _line!.line.startMs < 800,
        'text': _line?.line.text ?? track?.title ?? appDisplayName,
        'subtitle': subtitle,
        'positionMs': ms,
        'lineStartMs': _line?.line.startMs ?? 0,
        'lineEndMs': _line?.line.endMs ?? 0,
        'lineKey': _line?.line.startMs ?? -1,
        'nextLineKey': preview && nextLine != null ? nextLine.startMs : -1,
        'wordEnds': _line?.wordEnds ?? Int32List(0),
        'wordStarts': _line?.wordStarts ?? Int32List(0),
        'wordStops': _line?.wordStops ?? Int32List(0),
        'progress': progress,
        'font': family,
        'size': options.fontSize,
        'top': options.effectiveTop,
        'bottom': options.effectiveBottom,
        'alignment': options.alignment.name,
        'stroke': options.stroke,
        'locked': options.locked,
        'playing': player.playing,
        'canPlay': track != null && !player.loading,
        // The player restarts the current track when the queue has no
        // neighbour, so both transport buttons stay useful with a one-song
        // queue just like the desktop capsule.
        'previous': canSkip,
        'next': canSkip,
      }, ++_revision),
    );
    if (coverChanged) _setArtwork(artwork);
  }

  void _scheduleAdvance(
    PlayerState player,
    DesktopLyricsOptions options,
    int currentMs,
  ) {
    if (!options.enabled || !player.playing || player.loading) return;
    final doc = player.lyrics;
    if (doc.isEmpty) return;
    final int? targetMs;
    if (_index < 0) {
      targetMs = doc.lines.first.startMs;
    } else if (_index + 1 < doc.lines.length) {
      targetMs = doc.lines[_index + 1].startMs;
    } else {
      targetMs = null;
    }
    if (targetMs == null || targetMs <= currentMs) return;
    final delayMs = targetMs - currentMs;
    // Only arm a short-horizon timer near the upcoming boundary so unit tests
    // with synthetic timestamps do not leave long-lived timers open, while
    // real playback (~200ms position ticks) hits every boundary to the ms.
    if (delayMs > 450) return;
    _advanceTimer = Timer(Duration(milliseconds: delayMs), () {
      _advanceTimer = null;
      final savedPlayer = _lastPlayer;
      final savedOptions = _lastOptions;
      if (savedPlayer == null ||
          savedOptions == null ||
          !savedOptions.enabled ||
          !savedPlayer.playing ||
          savedPlayer.loading) {
        return;
      }
      sync(
        savedPlayer.copyWith(position: Duration(milliseconds: targetMs!)),
        savedOptions,
        _lastFamily,
        artwork: _lastArtwork,
      );
    });
  }

  void _detachCover() {
    if (_listener != null) _stream?.removeListener(_listener!);
    _stream = null;
    _listener = null;
  }

  // Share the player's cached 192px image, including local embedded covers.
  // Only the first frame is needed. Late completions must not repaint a new song.
  void _setArtwork(ImageProvider? artwork) {
    _detachCover();
    _artwork = artwork;
    final revision = ++_coverRevision;
    if (artwork == null) return;
    final stream = _stream = artwork.resolve(ImageConfiguration.empty);
    final listener = _listener = ImageStreamListener(
      (info, _) async {
        try {
          if (revision != _coverRevision) return;
          _detachCover();
          final image = info.image;
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (data == null || revision != _coverRevision) return;
          await DesktopWindowService.setDesktopLyricsCover(
            image.width,
            image.height,
            Uint8List.sublistView(data),
          );
        } catch (_) {
          // Retain the native music-note placeholder if the image is unavailable.
        } finally {
          info.dispose();
        }
      },
      onError: (Object _, StackTrace? _) {
        if (revision == _coverRevision) _detachCover();
      },
    );
    stream.addListener(listener);
  }

  void close() {
    _advanceTimer?.cancel();
    _advanceTimer = null;
    _lastPlayer = null;
    _lastOptions = null;
    _lastArtwork = null;
    if (_lastContent == null) return;
    _lastContent = null;
    _trackId = null;
    _setArtwork(null);
    _document = null;
    _line = null;
    _index = -1;
    unawaited(_present(null, ++_revision));
  }

  Future<void> _present(Map<String, Object>? data, int revision) async {
    try {
      final needsProgress = await DesktopWindowService.updateDesktopLyrics(
        data,
      );
      if (revision == _revision) _needsProgress = needsProgress;
    } on PlatformException catch (_) {
      if (revision == _revision && data != null) onError('无法显示桌面歌词');
    } on MissingPluginException {
      if (revision == _revision && data != null) onError('当前版本不支持桌面歌词');
    }
  }

  Future<void> _progress(double value, int revision) async {
    try {
      await DesktopWindowService.setDesktopLyricsProgress(value);
    } on PlatformException catch (_) {
      if (revision == _revision) onError('桌面歌词更新失败');
    } on MissingPluginException {
      // The runner may already have shut down.
    }
  }
}
