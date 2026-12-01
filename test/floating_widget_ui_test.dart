import 'package:aima_cgm/features/floating_widget/models/floating_widget_settings.dart';
import 'package:aima_cgm/features/floating_widget/models/overlay_glucose_data.dart';
import 'package:aima_cgm/features/floating_widget/widgets/compact_glucose_widget.dart';
import 'package:aima_cgm/features/floating_widget/widgets/expanded_glucose_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('compact mode shows reading and unit', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompactGlucoseWidget(
            data: OverlayGlucoseData(
              valueMgDl: 112,
              displayValue: '112',
              unit: 'mg/dL',
              fresh: true,
              connection: OverlayConnectionStatus.connected,
              range: OverlayGlucoseRange.inRange,
              trend: OverlayGlucoseTrend.stable,
            ),
            settings: const FloatingWidgetSettings(),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('112'), findsOneWidget);
    expect(find.text('mg/dL'), findsOneWidget);
  });

  testWidgets('expanded mode shows branding and status', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExpandedGlucoseWidget(
            data: OverlayGlucoseData(
              valueMgDl: 55,
              displayValue: '55',
              unit: 'mg/dL',
              fresh: true,
              connection: OverlayConnectionStatus.connected,
              range: OverlayGlucoseRange.urgentLow,
              trend: OverlayGlucoseTrend.falling,
              measuredAtIso: DateTime.now().toIso8601String(),
            ),
            settings: const FloatingWidgetSettings(),
            onCollapse: () {},
            onClose: () {},
            onOpenApp: () {},
          ),
        ),
      ),
    );
    expect(find.text('Circle CGM'), findsOneWidget);
    expect(find.text('55'), findsOneWidget);
    expect(find.text('Urgent low'), findsOneWidget);
    expect(find.text('Open Circle'), findsOneWidget);
  });

  testWidgets('disconnected shows last known label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: ExpandedGlucoseWidget(
            data: OverlayGlucoseData(
              valueMgDl: 120,
              displayValue: '120',
              unit: 'mg/dL',
              fresh: false,
              connection: OverlayConnectionStatus.disconnected,
              range: OverlayGlucoseRange.inRange,
              measuredAtIso: DateTime.now()
                  .subtract(const Duration(minutes: 20))
                  .toIso8601String(),
            ),
            settings: const FloatingWidgetSettings(),
            onCollapse: () {},
            onClose: () {},
            onOpenApp: () {},
          ),
          ),
        ),
      ),
    );
    expect(find.text('Last known'), findsOneWidget);
    expect(find.textContaining('disconnected'), findsOneWidget);
  });
}
