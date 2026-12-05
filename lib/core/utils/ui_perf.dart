import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/widgets.dart';

/// UI-performance helpers for low-end devices.
class UiPerf {
  UiPerf._();

  /// Prefer quieter motion when the OS asks for reduced animation.
  static bool preferReducedMotion(BuildContext context) {
    return MediaQuery.disableAnimationsOf(context);
  }

  /// True for compact / low-density phones where chart density should drop.
  /// Biased toward low-end (incl. ~2GB RAM / small screens).
  static bool isLowEndLayout(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return size.shortestSide < 420 ||
        size.height < 820 ||
        dpr <= 2.75;
  }

  /// Cap decoded bitmap size for a logical box (device pixels).
  static int cachePx(BuildContext context, double logicalPx) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (logicalPx * dpr).round().clamp(32, 2048);
  }

  /// Keep chart paths cheap: at most [maxPoints] evenly spaced samples.
  static List<GlucoseSample> downsample(
    List<GlucoseSample> samples, {
    int maxPoints = 120,
  }) {
    if (samples.length <= maxPoints) return samples;
    final out = <GlucoseSample>[];
    final last = samples.length - 1;
    for (var i = 0; i < maxPoints; i++) {
      final index = ((i * last) / (maxPoints - 1)).round();
      out.add(samples[index]);
    }
    return out;
  }

  /// Default chart point budget for the current device class.
  static int chartMaxPoints(BuildContext context) {
    return isLowEndLayout(context) ? 48 : 96;
  }

  /// Smaller off-screen list cache = less RAM / less work while scrolling.
  static double listCacheExtent(BuildContext context) {
    return isLowEndLayout(context) ? 48 : 160;
  }

  /// Skip decorative motion on low-end or when OS asks for reduced motion.
  static bool skipDecorativeMotion(BuildContext context) {
    return preferReducedMotion(context) || isLowEndLayout(context);
  }

  /// Page / sheet transitions: near-instant on low-end, short ease elsewhere.
  /// Never returns [Duration.zero] — PageController.animateToPage asserts
  /// `duration > Duration.zero`.
  static Duration pageTransition(BuildContext context) {
    return skipDecorativeMotion(context)
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 220);
  }

  /// Prefer cheaper image filtering on constrained devices.
  static FilterQuality imageFilter(BuildContext context) {
    return isLowEndLayout(context) ? FilterQuality.low : FilterQuality.medium;
  }

  /// Drop expensive blurred shadows on low-end; keep a light border instead.
  static List<BoxShadow>? softShadow(
    BuildContext context, {
    Color color = const Color(0x14000000),
    double blurRadius = 16,
    Offset offset = const Offset(0, 8),
  }) {
    if (isLowEndLayout(context)) return null;
    return [BoxShadow(color: color, blurRadius: blurRadius, offset: offset)];
  }
}
