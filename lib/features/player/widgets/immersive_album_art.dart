import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ui/cover_image_source.dart';
import '../../../theme/app_motion.dart';
import '../player_models.dart';
import 'player_control_color.dart';
import 'spinning_cover_art.dart';
import 'track_change_switcher.dart';

class ImmersiveAlbumBackdrop extends ConsumerWidget {
  const ImmersiveAlbumBackdrop({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(playerArtworkProvider);
    final sampled = ref.watch(playerArtworkColorsProvider);
    final palette = sampled.valueOrNull?.palette;
    final mean = cover == null || sampled.hasError || palette == null
        ? const Color(0xff454854)
        : Color(palette.baseArgb);
    final base = HSLColor.fromColor(mean);
    final tint = base.withSaturation(base.saturation.clamp(0.0, .55));
    final top = (base.lightness * .46 + .11).clamp(.20, .35);
    final middle = (base.lightness * .18 + .13).clamp(.15, .22);
    final bottom = (base.lightness * .32 + .075).clamp(.12, .24);

    Color tintAt(double lightness, double opacity) =>
        tint.withLightness(lightness).toColor().withValues(alpha: opacity);

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: mean),
        TrackChangeSwitcher(
          transitionKey: cover ?? 'no-cover',
          incomingOffset: Offset.zero,
          expand: true,
          child: cover == null
              ? const SizedBox.expand()
              : _ExtendedCover(image: cover),
        ),
        // Both pages share this backdrop. Keep the cover's edge tones visible
        // near the top and soften the contrast of the image behind the lyrics.
        AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppMotion.medium,
          curve: AppMotion.emphasized,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                tintAt(top, .90),
                tintAt(top, .68),
                tintAt(middle + .025, .82),
                tintAt(middle, .91),
                tintAt(middle, .91),
                tintAt(bottom, .97),
                tintAt(bottom, 1),
              ],
              stops: const [0, .15, .24, .33, .72, .88, 1],
            ),
          ),
        ),
      ],
    );
  }
}

class _ExtendedCover extends StatelessWidget {
  const _ExtendedCover({required this.image});
  final ImageProvider<Object> image;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Blur a thumbnail; extend strips of its edges beyond the sharp square.
      // The wider lower strip picks up details such as pale album lettering.
      const width = 96.0;
      if (constraints.biggest.isEmpty) return const SizedBox.shrink();
      final height = width * constraints.maxHeight / constraints.maxWidth;
      final artworkHeight = width.clamp(0.0, height);
      final top = (height * .42 - artworkHeight / 2).clamp(
        0.0,
        height - artworkHeight,
      );
      final thumbnail = Image(
        image: image,
        fit: BoxFit.fill,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
      Widget edge(Alignment side, double fraction) => FittedBox(
        fit: BoxFit.fill,
        child: ClipRect(
          child: Align(
            alignment: side,
            heightFactor: fraction,
            child: SizedBox.square(dimension: width, child: thumbnail),
          ),
        ),
      );
      return ClipRect(
        child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: width,
            height: height,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: 6,
                sigmaY: 6,
                tileMode: TileMode.clamp,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: top, child: edge(Alignment.topCenter, .04)),
                  SizedBox(height: artworkHeight, child: thumbnail),
                  Expanded(child: edge(Alignment.bottomCenter, .12)),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class ImmersiveAlbumCover extends StatelessWidget {
  const ImmersiveAlbumCover({super.key, required this.track});

  final PlayerTrack track;

  @override
  Widget build(BuildContext context) {
    const edgeFade = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.transparent,
        Color(0x30ffffff),
        Colors.white,
        Colors.white,
        Color(0x48ffffff),
        Colors.transparent,
      ],
      stops: [0, .045, .13, .83, .95, 1],
    );
    return RepaintBoundary(
      child: ShaderMask(
        shaderCallback: edgeFade.createShader,
        blendMode: BlendMode.dstIn,
        child: PlayerArtworkImage(
          fullWidth: true,
          url: CoverImageSource.normalizeUrl(track.coverUrl, size: 700),
          bytes: track.coverBytes,
          placeholder: const Center(
            child: Icon(Icons.album_outlined, size: 64, color: Colors.white38),
          ),
        ),
      ),
    );
  }
}
