import 'dart:async';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../state/app_controller.dart';
import '../../domain/glucose_statistics.dart';
import '../../domain/glucose_unit_converter.dart';
import '../../domain/sensor_status_resolver.dart';
import 'home_chart.dart';
import 'home_reading_card.dart';
import 'home_stat_grid.dart';
import 'sensor_grace_banner.dart';
import 'sensor_warmup_card.dart';
import 'waiting_for_sensor_card.dart';

/// Grace banner + warm-up / waiting + reading + chart + stats.
class HomeTelemetrySection extends StatelessWidget {
  const HomeTelemetrySection({
    super.key,
    required this.controller,
    this.isActive = true,
    this.activeTabListenable,
    this.tabIndex = 0,
  });

  final AppController controller;
  final bool isActive;
  final ValueListenable<int>? activeTabListenable;
  final int tabIndex;

  @override
  Widget build(BuildContext context) {
    Widget body() {
      return ValueListenableBuilder<int>(
        valueListenable: controller.telemetryRevision,
        builder: (context, _, __) {
          final isBleLive =
              controller.connection == CgmConnectionState.connected;
          final hasPaired = controller.hasPairedSensor;
          final showDisconnectError = controller.showSensorDisconnectedError;
          final isConnected = isBleLive ||
              (hasPaired &&
                  controller.connection != CgmConnectionState.scanning &&
                  !showDisconnectError);

          final status = SensorStatusResolver.resolve(
            activeSensorSession: controller.activeSensorSession,
            pastWarmupByAge: controller.pastWarmupBySensorAge,
            knownBleSkipsWarmup: controller.knownBleSkipsWarmup,
            suppressWarmupReadings: controller.suppressWarmupReadings,
            awaitingReady: controller.isAwaitingSensorReady,
          );

          final sample = GlucoseStatistics.latestUsable(
            displayed: controller.homeDisplayedLatest,
            history: controller.history,
          );
          final mg = GlucoseUnitConverter.toMgDlRounded(sample?.value);
          final isMmol = GlucoseUnitConverter.prefersMmol(
            controller.preferredGlucoseUnit,
          );
          final lowT = controller.targetLow;
          final highT = controller.targetHigh;
          final isUrgentLow = mg != null && mg < 55;
          final inTarget = mg != null && mg >= lowT && mg <= highT;
          final showReading = mg != null && !status.hideLive && hasPaired;
          final wearStart = controller.wear?.activatedAt.toLocal();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SensorGraceBanner(controller: controller),
              if (status.showWarmupTimer) ...[
                SensorWarmupCard(
                  endAt: status.effectiveWarmupEnd!,
                  startedAt: wearStart ?? controller.sensorLifeStartedAt,
                  onFinished: () =>
                      unawaited(controller.checkWarmupFinished()),
                ),
                const SizedBox(height: 14),
              ] else if (status.awaitingReady) ...[
                const WaitingForSensorCard(),
                const SizedBox(height: 14),
              ],
              if (!status.hideLive) ...[
                HomeReadingCard(
                  controller: controller,
                  mg: showReading ? mg : null,
                  isBleLive: isBleLive,
                  showDisconnectError: showDisconnectError,
                  inTarget: inTarget,
                  isUrgentLow: isUrgentLow,
                  isHigh: showReading && mg > highT,
                  scannedAt: showReading
                      ? (controller.lastReadingDisplayAt ??
                          sample?.measuredAt.toLocal())
                      : null,
                ),
                const SizedBox(height: 14),
                RepaintBoundary(
                  child: HomeChart(
                    samples: controller.history,
                    latest: controller.homeDisplayedLatest,
                    low: lowT,
                    high: highT,
                    mmol: isMmol,
                    connected: isConnected,
                    bleLive: isBleLive,
                    warming: false,
                    sensorActiveSince: controller.wear?.activatedAt,
                    api: controller.api,
                    onConnect: () => unawaited(
                      openHomeDeviceConnection(context, controller),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                HomeStatGrid(
                  controller: controller,
                  isConnected: isConnected,
                ),
              ],
            ],
          );
        },
      );
    }

    final tabListenable = activeTabListenable;
    if (tabListenable == null) {
      if (!isActive) return const SizedBox(height: 320);
      return body();
    }
    return ValueListenableBuilder<int>(
      valueListenable: tabListenable,
      builder: (context, active, _) {
        if (active != tabIndex) return const SizedBox(height: 320);
        return body();
      },
    );
  }
}
