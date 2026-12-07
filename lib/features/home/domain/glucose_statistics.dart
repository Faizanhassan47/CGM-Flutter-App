import 'package:cgm_sdk/cgm_sdk.dart';

import 'glucose_unit_converter.dart';

/// Rolling glucose stats for Home cards (12h average, etc.).
class GlucoseStatistics {
  GlucoseStatistics._();

  /// Average mg/dL over the last [window] from [history] (ascending by time).
  static int? averageMgDlLast({
    required List<GlucoseSample> history,
    Duration window = const Duration(hours: 12),
    DateTime? now,
  }) {
    final cutoff = (now ?? DateTime.now()).subtract(window);
    final values = <double>[];
    for (var i = history.length - 1; i >= 0; i--) {
      final s = history[i];
      if (!s.measuredAt.isAfter(cutoff)) break;
      final mg = GlucoseUnitConverter.toMgDl(s.value);
      if (mg == null) continue;
      values.add(mg);
    }
    if (values.isEmpty) return null;
    return (values.reduce((a, b) => a + b) / values.length).round();
  }

  /// Ignore measureTime more than this far ahead of wall clock (bad skew /
  /// Excel pocket fill racing into the future, e.g. Home stuck at 1:19).
  static const futureReadingGrace = Duration(minutes: 2);

  static bool isFutureDated(GlucoseSample sample, {DateTime? now}) {
    final n = now ?? DateTime.now();
    return sample.measuredAt.toLocal().isAfter(n.add(futureReadingGrace));
  }

  /// Latest usable sample from live display or history fallback.
  static GlucoseSample? latestUsable({
    GlucoseSample? displayed,
    required List<GlucoseSample> history,
  }) {
    final now = DateTime.now();
    if (displayed?.value != null && !isFutureDated(displayed!, now: now)) {
      return displayed;
    }
    for (var i = history.length - 1; i >= 0; i--) {
      final s = history[i];
      if (s.value != null && !isFutureDated(s, now: now)) return s;
    }
    return null;
  }
}
