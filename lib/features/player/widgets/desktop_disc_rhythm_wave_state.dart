import 'dart:math' as math;

import 'package:bass_player/bass_player.dart' show BassAudioSpectrum;

const double kVinylInnerRingRestRatio = 0.765;
const double kVinylInnerRingMaxRatio = 0.840;
const double kVinylOuterRingRestRatio = 0.885;
const double kVinylOuterRingMaxRatio = 0.970;
const double kDesktopDiscWaveSettleEpsilon = 0.001;

/// Real-time radial expansion and climax-driven illumination state for the two
/// concentric circular rings inside the desktop black vinyl disc.
///
/// Both rings stay strictly circular (zero angular deformation) and remain
/// entirely within the black vinyl band (`0.65R .. 1.00R`). During quiet
/// passages they stay dim and subtle while breathing gently; during choruses,
/// heavy drops, or high-note surges they illuminate noticeably and expand
/// further outward.
class DiscRhythmWaveState {
  double bass = 0;
  double mid = 0;
  double treble = 0;
  double beatPulse = 0;
  double midPulse = 0;
  double _outerRipple = 0;

  double innerRadiusRatio = kVinylInnerRingRestRatio;
  double outerRadiusRatio = kVinylOuterRingRestRatio;

  /// Motion intensity in `[0, 1]` driving radial expansion.
  double innerIntensity = 0;
  double outerIntensity = 0;

  /// Climax / high-note illumination in `[0, 1]` driving stroke brightness.
  /// Remains near `0` during quiet or normal verses so the rings stay subtle,
  /// and rises smoothly on choruses, strong peaks, and high notes.
  double innerBrightness = 0;
  double outerBrightness = 0;

  double _agcPeak = 0.42;
  double _bassFloor = 0.16;
  double _midFloor = 0.16;
  double _songEnergyAvg = 0.24;

  bool get isSettled =>
      bass < kDesktopDiscWaveSettleEpsilon &&
      mid < kDesktopDiscWaveSettleEpsilon &&
      treble < kDesktopDiscWaveSettleEpsilon &&
      beatPulse < kDesktopDiscWaveSettleEpsilon &&
      midPulse < kDesktopDiscWaveSettleEpsilon &&
      _outerRipple < kDesktopDiscWaveSettleEpsilon &&
      innerIntensity < kDesktopDiscWaveSettleEpsilon &&
      outerIntensity < kDesktopDiscWaveSettleEpsilon &&
      innerBrightness < kDesktopDiscWaveSettleEpsilon &&
      outerBrightness < kDesktopDiscWaveSettleEpsilon &&
      (innerRadiusRatio - kVinylInnerRingRestRatio).abs() <
          kDesktopDiscWaveSettleEpsilon &&
      (outerRadiusRatio - kVinylOuterRingRestRatio).abs() <
          kDesktopDiscWaveSettleEpsilon;

  void reset() {
    bass = 0;
    mid = 0;
    treble = 0;
    beatPulse = 0;
    midPulse = 0;
    _outerRipple = 0;
    innerRadiusRatio = kVinylInnerRingRestRatio;
    outerRadiusRatio = kVinylOuterRingRestRatio;
    innerIntensity = 0;
    outerIntensity = 0;
    innerBrightness = 0;
    outerBrightness = 0;
    _agcPeak = 0.42;
    _bassFloor = 0.16;
    _midFloor = 0.16;
    _songEnergyAvg = 0.24;
  }

  /// Advances the radial ring physics by [dt] seconds using [spectrum].
  void step({
    required double dt,
    required bool active,
    required BassAudioSpectrum? spectrum,
  }) {
    final clampedDt = dt.clamp(0.0, 0.05);
    if (clampedDt <= 0) return;

    double targetBass = 0;
    double targetMid = 0;
    double targetTreble = 0;
    double targetInnerBright = 0;
    double targetOuterBright = 0;

    if (active) {
      if (spectrum != null) {
        final rawLevel = spectrum.level.clamp(0.0, 1.0);
        final rawMid = spectrum.mid.clamp(0.0, 1.0);
        final rawTreble = spectrum.treble.clamp(0.0, 1.0);

        final peakCandidate = math.max(
          rawLevel,
          math.max(spectrum.bass * 0.92, rawMid * 0.88),
        );
        final agcRate = peakCandidate > _agcPeak ? 5.5 : 0.20;
        _agcPeak +=
            (peakCandidate - _agcPeak) * (1 - math.exp(-agcRate * clampedDt));
        final gain = 0.68 / _agcPeak.clamp(0.32, 0.95);

        final normBass = (spectrum.bass * gain).clamp(0.0, 1.0);
        final normMid = (rawMid * gain).clamp(0.0, 1.0);
        final normTreble = (rawTreble * gain).clamp(0.0, 1.0);

        targetBass = normBass;
        targetMid = normMid;
        targetTreble = normTreble;

        final bassFlux = math.max(0.0, normBass - _bassFloor * 1.12);
        if (bassFlux > 0.03) {
          final impulse = (bassFlux * 3.1).clamp(0.0, 1.0);
          if (impulse > beatPulse) beatPulse = impulse;
        }
        _bassFloor +=
            (normBass - _bassFloor) * (1 - math.exp(-3.0 * clampedDt));

        final midFlux = math.max(0.0, normMid - _midFloor * 1.14);
        if (midFlux > 0.03) {
          final impulse = (midFlux * 2.8).clamp(0.0, 1.0);
          if (impulse > midPulse) midPulse = impulse;
        }
        _midFloor += (normMid - _midFloor) * (1 - math.exp(-3.4 * clampedDt));

        // Brightness uses un-boosted energy + a slow track baseline so quiet
        // verses stay subtle and only choruses or high notes light up the rings.
        final climaxLift = ((rawLevel - 0.36) / 0.42).clamp(0.0, 1.0);
        final relativeLift =
            ((rawLevel - math.max(0.24, _songEnergyAvg * 1.20)) / 0.28).clamp(
              0.0,
              1.0,
            );
        final highTone = rawTreble * 0.65 + rawMid * 0.35;
        final highNoteLift = ((highTone - 0.32) / 0.38).clamp(0.0, 1.0);

        final rawInnerLight = math
            .max(
              climaxLift * 0.85 + beatPulse * 0.35 * climaxLift,
              math.max(relativeLift * 0.78, highNoteLift * 0.68),
            )
            .clamp(0.0, 1.0);
        final rawOuterLight = math
            .max(
              highNoteLift * 0.96,
              math.max(climaxLift * 0.90, relativeLift * 0.82) +
                  _outerRipple * 0.22 * climaxLift,
            )
            .clamp(0.0, 1.0);

        targetInnerBright = math.pow(rawInnerLight, 1.65).toDouble();
        targetOuterBright = math.pow(rawOuterLight, 1.65).toDouble();

        _songEnergyAvg +=
            (rawLevel - _songEnergyAvg) * (1 - math.exp(-0.22 * clampedDt));
      } else {
        targetBass = 0.18;
        targetMid = 0.16;
        targetTreble = 0.12;
      }
    }

    bass = _smooth(bass, targetBass, clampedDt, attack: 26.0, release: 7.0);
    mid = _smooth(mid, targetMid, clampedDt, attack: 22.0, release: 6.5);
    treble = _smooth(
      treble,
      targetTreble,
      clampedDt,
      attack: 20.0,
      release: 7.2,
    );

    final rippleTarget = math.max(beatPulse, bass * 0.72);
    _outerRipple = _smooth(
      _outerRipple,
      active ? rippleTarget : 0,
      clampedDt,
      attack: 14.0,
      release: 5.8,
    );

    beatPulse *= math.exp(-7.8 * clampedDt);
    midPulse *= math.exp(-7.0 * clampedDt);

    final targetInnerEnergy = active
        ? (bass * 0.56 + beatPulse * 0.54 + mid * 0.14).clamp(0.0, 1.0)
        : 0.0;
    final targetOuterEnergy = active
        ? (mid * 0.44 +
                  treble * 0.24 +
                  midPulse * 0.40 +
                  _outerRipple * 0.46)
              .clamp(0.0, 1.0)
        : 0.0;

    innerIntensity = _smooth(
      innerIntensity,
      targetInnerEnergy,
      clampedDt,
      attack: 24.0,
      release: 7.2,
    );
    outerIntensity = _smooth(
      outerIntensity,
      targetOuterEnergy,
      clampedDt,
      attack: 18.0,
      release: 6.4,
    );

    innerBrightness = _smooth(
      innerBrightness,
      targetInnerBright,
      clampedDt,
      attack: 14.0,
      release: 4.5,
    );
    outerBrightness = _smooth(
      outerBrightness,
      targetOuterBright,
      clampedDt,
      attack: 14.0,
      release: 4.2,
    );

    final targetInnerRatio =
        kVinylInnerRingRestRatio +
        (kVinylInnerRingMaxRatio - kVinylInnerRingRestRatio) * innerIntensity;
    final targetOuterRatio =
        kVinylOuterRingRestRatio +
        (kVinylOuterRingMaxRatio - kVinylOuterRingRestRatio) * outerIntensity;

    innerRadiusRatio = _smooth(
      innerRadiusRatio,
      targetInnerRatio,
      clampedDt,
      attack: 24.0,
      release: 7.2,
    ).clamp(kVinylInnerRingRestRatio, kVinylInnerRingMaxRatio);

    outerRadiusRatio = _smooth(
      outerRadiusRatio,
      targetOuterRatio,
      clampedDt,
      attack: 18.0,
      release: 6.4,
    ).clamp(kVinylOuterRingRestRatio, kVinylOuterRingMaxRatio);

    if (!active && isSettled) {
      reset();
    }
  }

  static double _smooth(
    double current,
    double target,
    double dt, {
    required double attack,
    required double release,
  }) {
    final rate = target > current ? attack : release;
    return current + (target - current) * (1 - math.exp(-rate * dt));
  }
}
