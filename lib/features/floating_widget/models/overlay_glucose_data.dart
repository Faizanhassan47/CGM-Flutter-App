import 'dart:ui';

import 'package:aima_style/app_styles.dart';

/// Compact payload pushed from the main app into the overlay isolate.
class OverlayGlucoseData {
  const OverlayGlucoseData({
    this.valueMgDl,
    this.unit = 'mg/dL',
    this.displayValue,
    this.trend = OverlayGlucoseTrend.unavailable,
    this.measuredAtIso,
    this.connection = OverlayConnectionStatus.disconnected,
    this.warmingUp = false,
    this.fresh = false,
    this.range = OverlayGlucoseRange.none,
    this.targetLow = 90,
    this.targetHigh = 130,
    this.urgentLow = 55,
    this.urgentHigh = 250,
    this.history = const [],
    this.chartMinutes = 60,
  });

  final double? valueMgDl;
  final String unit;
  /// Pre-formatted value in the user's preferred unit.
  final String? displayValue;
  final OverlayGlucoseTrend trend;
  final String? measuredAtIso;
  final OverlayConnectionStatus connection;
  final bool warmingUp;
  final bool fresh;
  final OverlayGlucoseRange range;
  final double targetLow;
  final double targetHigh;
  final double urgentLow;
  final double urgentHigh;
  final List<OverlayHistoryPoint> history;
  final int chartMinutes;

  DateTime? get measuredAt =>
      measuredAtIso == null ? null : DateTime.tryParse(measuredAtIso!);

  Duration? get age {
    final at = measuredAt;
    if (at == null) return null;
    return DateTime.now().difference(at.toLocal()).abs();
  }

  bool get hasReading => valueMgDl != null && displayValue != null;

  Color statusColor({bool dark = false}) {
    switch (range) {
      case OverlayGlucoseRange.urgentLow:
        return AppColors.dangerDark;
      case OverlayGlucoseRange.low:
        return AppColors.danger;
      case OverlayGlucoseRange.high:
        return AppColors.warning;
      case OverlayGlucoseRange.urgentHigh:
        return AppColors.primaryDark;
      case OverlayGlucoseRange.inRange:
        return AppColors.primary;
      case OverlayGlucoseRange.none:
        return dark ? AppColors.textSecondary : AppColors.textDisabled;
    }
  }

  String get statusLabel {
    if (warmingUp) return 'Warming up';
    if (connection == OverlayConnectionStatus.disconnected) {
      return hasReading ? 'Last known' : 'Disconnected';
    }
    if (connection == OverlayConnectionStatus.reconnecting) {
      return 'Reconnecting';
    }
    if (!hasReading) return 'No reading';
    if (!fresh) return 'Outdated';
    switch (range) {
      case OverlayGlucoseRange.urgentLow:
        return 'Urgent low';
      case OverlayGlucoseRange.low:
        return 'Low';
      case OverlayGlucoseRange.high:
        return 'High';
      case OverlayGlucoseRange.urgentHigh:
        return 'Urgent high';
      case OverlayGlucoseRange.inRange:
        return 'In range';
      case OverlayGlucoseRange.none:
        return 'Live';
    }
  }

  Map<String, dynamic> toJson() => {
        'valueMgDl': valueMgDl,
        'unit': unit,
        'displayValue': displayValue,
        'trend': trend.name,
        'measuredAtIso': measuredAtIso,
        'connection': connection.name,
        'warmingUp': warmingUp,
        'fresh': fresh,
        'range': range.name,
        'targetLow': targetLow,
        'targetHigh': targetHigh,
        'urgentLow': urgentLow,
        'urgentHigh': urgentHigh,
        'chartMinutes': chartMinutes,
        'history': history.map((e) => e.toJson()).toList(),
      };

  factory OverlayGlucoseData.fromJson(Map<String, dynamic> json) {
    final hist = <OverlayHistoryPoint>[];
    final raw = json['history'];
    if (raw is List) {
      for (final row in raw) {
        if (row is Map) {
          final p = OverlayHistoryPoint.fromJson(
            Map<String, dynamic>.from(row),
          );
          if (p != null) hist.add(p);
        }
      }
    }
    return OverlayGlucoseData(
      valueMgDl: (json['valueMgDl'] as num?)?.toDouble(),
      unit: json['unit']?.toString() ?? 'mg/dL',
      displayValue: json['displayValue']?.toString(),
      trend: OverlayGlucoseTrendX.parse(json['trend']?.toString()),
      measuredAtIso: json['measuredAtIso']?.toString(),
      connection:
          OverlayConnectionStatusX.parse(json['connection']?.toString()),
      warmingUp: json['warmingUp'] == true,
      fresh: json['fresh'] == true,
      range: OverlayGlucoseRangeX.parse(json['range']?.toString()),
      targetLow: (json['targetLow'] as num?)?.toDouble() ?? 90,
      targetHigh: (json['targetHigh'] as num?)?.toDouble() ?? 130,
      urgentLow: (json['urgentLow'] as num?)?.toDouble() ?? 55,
      urgentHigh: (json['urgentHigh'] as num?)?.toDouble() ?? 250,
      chartMinutes: (json['chartMinutes'] as num?)?.toInt() ?? 60,
      history: hist,
    );
  }

  static OverlayGlucoseData empty() => const OverlayGlucoseData();
}

class OverlayHistoryPoint {
  const OverlayHistoryPoint({required this.atIso, required this.mgDl});
  final String atIso;
  final double mgDl;

  DateTime? get at => DateTime.tryParse(atIso);

  Map<String, dynamic> toJson() => {'atIso': atIso, 'mgDl': mgDl};

  static OverlayHistoryPoint? fromJson(Map<String, dynamic> json) {
    final at = json['atIso']?.toString();
    final mg = (json['mgDl'] as num?)?.toDouble();
    if (at == null || mg == null) return null;
    return OverlayHistoryPoint(atIso: at, mgDl: mg);
  }
}

enum OverlayGlucoseTrend {
  rapidlyRising,
  rising,
  slowlyRising,
  stable,
  slowlyFalling,
  falling,
  rapidlyFalling,
  unavailable,
}

extension OverlayGlucoseTrendX on OverlayGlucoseTrend {
  String get arrow {
    switch (this) {
      case OverlayGlucoseTrend.rapidlyRising:
        return '↑↑';
      case OverlayGlucoseTrend.rising:
        return '↑';
      case OverlayGlucoseTrend.slowlyRising:
        return '↗';
      case OverlayGlucoseTrend.stable:
        return '→';
      case OverlayGlucoseTrend.slowlyFalling:
        return '↘';
      case OverlayGlucoseTrend.falling:
        return '↓';
      case OverlayGlucoseTrend.rapidlyFalling:
        return '↓↓';
      case OverlayGlucoseTrend.unavailable:
        return '–';
    }
  }

  IconDataCompat get iconName {
    switch (this) {
      case OverlayGlucoseTrend.rapidlyRising:
      case OverlayGlucoseTrend.rising:
        return IconDataCompat.trendingUp;
      case OverlayGlucoseTrend.slowlyRising:
        return IconDataCompat.northEast;
      case OverlayGlucoseTrend.stable:
        return IconDataCompat.trendingFlat;
      case OverlayGlucoseTrend.slowlyFalling:
        return IconDataCompat.southEast;
      case OverlayGlucoseTrend.falling:
      case OverlayGlucoseTrend.rapidlyFalling:
        return IconDataCompat.trendingDown;
      case OverlayGlucoseTrend.unavailable:
        return IconDataCompat.remove;
    }
  }

  static OverlayGlucoseTrend parse(String? raw) {
    for (final v in OverlayGlucoseTrend.values) {
      if (v.name == raw) return v;
    }
    return OverlayGlucoseTrend.unavailable;
  }
}

/// Avoid importing Material in the model layer for icons — map in UI.
enum IconDataCompat {
  trendingUp,
  northEast,
  trendingFlat,
  southEast,
  trendingDown,
  remove,
}

enum OverlayConnectionStatus { connected, reconnecting, disconnected }

extension OverlayConnectionStatusX on OverlayConnectionStatus {
  static OverlayConnectionStatus parse(String? raw) {
    for (final v in OverlayConnectionStatus.values) {
      if (v.name == raw) return v;
    }
    return OverlayConnectionStatus.disconnected;
  }
}

enum OverlayGlucoseRange {
  none,
  urgentLow,
  low,
  inRange,
  high,
  urgentHigh,
}

extension OverlayGlucoseRangeX on OverlayGlucoseRange {
  static OverlayGlucoseRange parse(String? raw) {
    for (final v in OverlayGlucoseRange.values) {
      if (v.name == raw) return v;
    }
    return OverlayGlucoseRange.none;
  }

  static OverlayGlucoseRange classify({
    required double? mgDl,
    required double targetLow,
    required double targetHigh,
    required double urgentLow,
    required double urgentHigh,
  }) {
    if (mgDl == null) return OverlayGlucoseRange.none;
    if (mgDl <= urgentLow) return OverlayGlucoseRange.urgentLow;
    if (mgDl < targetLow) return OverlayGlucoseRange.low;
    if (mgDl >= urgentHigh) return OverlayGlucoseRange.urgentHigh;
    if (mgDl > targetHigh) return OverlayGlucoseRange.high;
    return OverlayGlucoseRange.inRange;
  }
}

/// Rate-of-change trend from recent mg/dL history (same spirit as Home).
OverlayGlucoseTrend computeOverlayTrend(List<OverlayHistoryPoint> points) {
  if (points.length < 2) return OverlayGlucoseTrend.unavailable;
  final sorted = [...points]..sort((a, b) {
      final aa = a.at;
      final bb = b.at;
      if (aa == null || bb == null) return 0;
      return aa.compareTo(bb);
    });
  final last = sorted.last;
  final lastAt = last.at;
  if (lastAt == null) return OverlayGlucoseTrend.unavailable;
  final windowStart = lastAt.subtract(const Duration(minutes: 15));
  OverlayHistoryPoint? first;
  for (final p in sorted) {
    final at = p.at;
    if (at == null) continue;
    if (!at.isBefore(windowStart)) {
      first = p;
      break;
    }
  }
  first ??= sorted.length >= 2 ? sorted[sorted.length - 2] : null;
  if (first == null || first.at == null) return OverlayGlucoseTrend.unavailable;
  final minutes =
      lastAt.difference(first.at!).inSeconds / 60.0;
  if (minutes < 2) return OverlayGlucoseTrend.unavailable;
  final rate = (last.mgDl - first.mgDl) / minutes; // mg/dL per minute
  if (rate >= 3) return OverlayGlucoseTrend.rapidlyRising;
  if (rate >= 1.5) return OverlayGlucoseTrend.rising;
  if (rate >= 0.5) return OverlayGlucoseTrend.slowlyRising;
  if (rate <= -3) return OverlayGlucoseTrend.rapidlyFalling;
  if (rate <= -1.5) return OverlayGlucoseTrend.falling;
  if (rate <= -0.5) return OverlayGlucoseTrend.slowlyFalling;
  return OverlayGlucoseTrend.stable;
}
