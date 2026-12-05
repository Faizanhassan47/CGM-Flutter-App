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

  /// Latest usable sample from live display or history fallback.
  static GlucoseSample? latestUsable({
    GlucoseSample? displayed,
    required List<GlucoseSample> history,
  }) {
    if (displayed?.value != null) return displayed;
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i].value != null) return history[i];
    }
    return displayed;
  }
}
