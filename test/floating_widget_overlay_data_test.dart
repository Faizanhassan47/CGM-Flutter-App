import 'package:aima_cgm/features/floating_widget/models/floating_widget_settings.dart';
import 'package:aima_cgm/features/floating_widget/models/overlay_glucose_data.dart';
import 'package:aima_cgm/features/floating_widget/utils/overlay_position_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OverlayGlucoseData', () {
    test('serializes and deserializes', () {
      final original = OverlayGlucoseData(
        valueMgDl: 112,
        unit: 'mg/dL',
        displayValue: '112',
        trend: OverlayGlucoseTrend.rising,
        measuredAtIso: DateTime(2026, 1, 1, 12).toIso8601String(),
        connection: OverlayConnectionStatus.connected,
        fresh: true,
        range: OverlayGlucoseRange.inRange,
        history: [
          OverlayHistoryPoint(
            atIso: DateTime(2026, 1, 1, 11, 50).toIso8601String(),
            mgDl: 100,
          ),
          OverlayHistoryPoint(
            atIso: DateTime(2026, 1, 1, 12).toIso8601String(),
            mgDl: 112,
          ),
        ],
      );
      final roundTrip = OverlayGlucoseData.fromJson(original.toJson());
      expect(roundTrip.valueMgDl, 112);
      expect(roundTrip.displayValue, '112');
      expect(roundTrip.trend, OverlayGlucoseTrend.rising);
      expect(roundTrip.history.length, 2);
      expect(roundTrip.fresh, isTrue);
    });

    test('classifies ranges with thresholds', () {
      expect(
        OverlayGlucoseRangeX.classify(
          mgDl: 50,
          targetLow: 90,
          targetHigh: 130,
          urgentLow: 55,
          urgentHigh: 250,
        ),
        OverlayGlucoseRange.urgentLow,
      );
      expect(
        OverlayGlucoseRangeX.classify(
          mgDl: 80,
          targetLow: 90,
          targetHigh: 130,
          urgentLow: 55,
          urgentHigh: 250,
        ),
        OverlayGlucoseRange.low,
      );
      expect(
        OverlayGlucoseRangeX.classify(
          mgDl: 110,
          targetLow: 90,
          targetHigh: 130,
          urgentLow: 55,
          urgentHigh: 250,
        ),
        OverlayGlucoseRange.inRange,
      );
      expect(
        OverlayGlucoseRangeX.classify(
          mgDl: 180,
          targetLow: 90,
          targetHigh: 130,
          urgentLow: 55,
          urgentHigh: 250,
        ),
        OverlayGlucoseRange.high,
      );
      expect(
        OverlayGlucoseRangeX.classify(
          mgDl: 260,
          targetLow: 90,
          targetHigh: 130,
          urgentLow: 55,
          urgentHigh: 250,
        ),
        OverlayGlucoseRange.urgentHigh,
      );
    });

    test('computeOverlayTrend uses rate of change', () {
      final now = DateTime(2026, 1, 1, 12);
      final rising = computeOverlayTrend([
        OverlayHistoryPoint(
          atIso: now.subtract(const Duration(minutes: 15)).toIso8601String(),
          mgDl: 100,
        ),
        OverlayHistoryPoint(atIso: now.toIso8601String(), mgDl: 130),
      ]);
      expect(rising, isNot(OverlayGlucoseTrend.unavailable));
      expect(
        [
          OverlayGlucoseTrend.slowlyRising,
          OverlayGlucoseTrend.rising,
          OverlayGlucoseTrend.rapidlyRising,
        ].contains(rising),
        isTrue,
      );

      expect(computeOverlayTrend(const []), OverlayGlucoseTrend.unavailable);
    });
  });

  group('FloatingWidgetSettings', () {
    test('round-trips json', () {
      const s = FloatingWidgetSettings(
        enabled: true,
        chartMinutes: 120,
        size: FloatingWidgetSize.large,
        posX: 12,
        posY: 40,
      );
      final again = FloatingWidgetSettings.fromJson(s.toJson());
      expect(again.enabled, isTrue);
      expect(again.chartMinutes, 120);
      expect(again.size, FloatingWidgetSize.large);
      expect(again.posX, 12);
    });
  });

  group('OverlayPositionManager', () {
    test('clamps into screen', () {
      final c = OverlayPositionManager.clamp(
        x: 900,
        y: -20,
        screenW: 360,
        screenH: 640,
        widgetW: 96,
        widgetH: 96,
      );
      expect(c.x, lessThanOrEqualTo(360 - 96));
      expect(c.y, greaterThanOrEqualTo(8));
    });

    test('snaps to nearest edge', () {
      final left = OverlayPositionManager.snapToNearestEdge(
        x: 20,
        y: 100,
        screenW: 360,
        screenH: 640,
        widgetW: 96,
        widgetH: 96,
      );
      expect(left.x, 8);

      final right = OverlayPositionManager.snapToNearestEdge(
        x: 280,
        y: 100,
        screenW: 360,
        screenH: 640,
        widgetW: 96,
        widgetH: 96,
      );
      expect(right.x, 360 - 96 - 8);
    });
  });
}
