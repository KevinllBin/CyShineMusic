import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/icons/icons.dart' as prism_icons;

import '../../../core/ui/music_action_glyphs.dart';
import '../../../core/ui/music_player_glyphs.dart';
import '../../../theme/app_motion.dart';
import '../player_controller.dart';
import 'karaoke_lyrics_view.dart';
import 'player_layout.dart';
import 'player_palette.dart';
import 'track_change_switcher.dart';

class LyricsPanel extends ConsumerStatefulWidget {
  const LyricsPanel({
    super.key,
    this.edgeFadeEnabled = true,
    this.horizontalPadding = playerContentInset,
    this.scrollAnchor = kDefaultLyricScrollAnchor,
    this.centerFirstLine = false,
    this.showTranslationOverride,
    this.showTranslationToggle = true,
  });

  final bool edgeFadeEnabled;
  final double horizontalPadding;
  final double scrollAnchor;
  final bool centerFirstLine;
  final bool? showTranslationOverride;
  final bool showTranslationToggle;

  @override
  ConsumerState<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<LyricsPanel> {
  bool _showTranslation = true;

  @override
  Widget build(BuildContext context) {
    // Everything here changes only on track switch / lyric load; the
    // per-tick `position` is consumed inside KaraokeLyricsView.
    final vm = ref.watch(
      playerControllerProvider.select(
        (s) => (
          lyricLoading: s.lyricLoading,
          lyrics: s.lyrics,
          localWithoutLyrics: s.track?.isLocal ?? false,
        ),
      ),
    );
    final localWithoutLyrics = vm.localWithoutLyrics;
    final hasTranslation = vm.lyrics.lines.any((line) {
      final translation = line.translation?.trim();
      return translation != null && translation.isNotEmpty;
    });
    final hasRoman = vm.lyrics.lines.any((line) {
      final roman = line.roman?.trim();
      return roman != null && roman.isNotEmpty;
    });
    final hasExtraLyrics = hasTranslation || hasRoman;
    final Widget child;
    final String transitionKey;
    if (vm.lyricLoading) {
      transitionKey = 'lyric-loading';
      child = const _LyricStatus(
        glyph: MusicPlayerGlyphs.equalizer,
        title: '歌词加载中',
      );
    } else if (vm.lyrics.isEmpty) {
      transitionKey = 'lyric-empty';
      child = _LyricStatus(
        glyph: localWithoutLyrics
            ? MusicActionGlyphs.sidebarSongs
            : MusicPlayerGlyphs.lyrics,
        title: localWithoutLyrics ? '本地播放' : '暂无歌词',
        subtitle: localWithoutLyrics ? '未找到歌词' : null,
      );
    } else {
      final lyricsKey = identityHashCode(vm.lyrics).toString();
      transitionKey = lyricsKey;
      final showTranslation = widget.showTranslationOverride ?? _showTranslation;
      child = Column(
        children: [
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: KaraokeLyricsView(
                key: ValueKey('lyrics-view-$lyricsKey'),
                lyrics: vm.lyrics,
                showTranslation: hasExtraLyrics && showTranslation,
                edgeFadeEnabled: widget.edgeFadeEnabled,
                horizontalPadding: widget.horizontalPadding,
                scrollAnchor: widget.scrollAnchor,
                centerFirstLine: widget.centerFirstLine,
              ),
            ),
          ),
          if (hasExtraLyrics && widget.showTranslationToggle)
            _LyricsTranslationToggle(
              horizontalPadding: widget.horizontalPadding,
              showTranslation: showTranslation,
              hasTranslation: hasTranslation,
              hasRoman: hasRoman,
              onTap: () {
                setState(() => _showTranslation = !_showTranslation);
              },
            ),
        ],
      );
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final contentKey = ValueKey(transitionKey);
    // A document change only fades. Moving/scaling the whole masked viewport
    // made the outgoing and incoming blurred lyric lists expensive to draw.
    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 500),
        reverseDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 200),
        switchInCurve: const Cubic(0.4, 0, 0.2, 1),
        switchOutCurve: const Cubic(0.4, 0, 0.2, 1),
        layoutBuilder: (currentChild, previousChildren) => TrackChangeLayout(
          expand: true,
          currentChild: currentChild,
          previousChildren: previousChildren,
        ),
        transitionBuilder: (transitionChild, animation) {
          final incoming = transitionChild.key == contentKey;
          return FadeTransition(
            opacity: animation,
            child: LyricDocumentScope(
              live: incoming,
              child: RepaintBoundary(child: transitionChild),
            ),
          );
        },
        child: KeyedSubtree(key: contentKey, child: child),
      ),
    );
  }
}

class _LyricsTranslationToggle extends StatelessWidget {
  const _LyricsTranslationToggle({
    required this.horizontalPadding,
    required this.showTranslation,
    required this.hasTranslation,
    required this.hasRoman,
    required this.onTap,
  });

  final bool showTranslation;
  final double horizontalPadding;
  final bool hasTranslation;
  final bool hasRoman;
  final VoidCallback onTap;

  String get _buttonText {
    if (!hasTranslation && hasRoman) {
      return showTranslation ? '隐藏罗马音' : '显示罗马音';
    }
    return showTranslation ? '隐藏翻译' : '显示翻译';
  }

  String get _tooltipMessage {
    if (!hasTranslation && hasRoman) {
      return showTranslation ? '隐藏罗马音歌词' : '显示罗马音歌词';
    }
    if (hasTranslation && hasRoman) {
      return showTranslation ? '隐藏歌词翻译及罗马音' : '显示歌词翻译及罗马音';
    }
    return showTranslation ? '隐藏歌词翻译' : '显示歌词翻译';
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.medium;
    final buttonText = _buttonText;
    final tooltipMessage = _tooltipMessage;
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 10),
      child: Align(
        alignment: Alignment.centerRight,
        child: Tooltip(
          message: tooltipMessage,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.emphasized,
            decoration: BoxDecoration(
              color: playerInk(
                context,
              ).withValues(alpha: showTranslation ? 0.11 : 0.06),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: showTranslation ? 0 : -0.08,
                        duration: duration,
                        curve: AppMotion.emphasized,
                        child: prism_icons.GlyphIcon(
                          MusicPlayerGlyphs.translate,
                          color: playerInk(context).withValues(alpha: 0.76),
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnimatedSize(
                        duration: duration,
                        curve: AppMotion.emphasized,
                        child: AnimatedSwitcher(
                          duration: duration,
                          switchInCurve: AppMotion.emphasizedDecelerate,
                          switchOutCurve: AppMotion.emphasizedAccelerate,
                          transitionBuilder: (child, animation) {
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.18),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                          child: Text(
                            buttonText,
                            key: ValueKey(buttonText),
                            style: TextStyle(
                              color: playerInk(context).withValues(alpha: 0.78),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricStatus extends StatelessWidget {
  const _LyricStatus({required this.glyph, required this.title, this.subtitle});

  final prism_icons.Glyph glyph;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            prism_icons.GlyphIcon(
              glyph,
              size: 40,
              color: playerMuted(context),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: playerInk(context),
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: playerMuted(context),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
