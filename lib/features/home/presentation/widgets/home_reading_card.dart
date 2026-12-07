import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/ble_connection_status.dart';
import '../../../../services/bluetooth_connection_guard.dart';
import '../../../../state/app_controller.dart';
import '../../../onboarding/presentation/device_setup_screen.dart';
import '../../domain/glucose_statistics.dart';

/// Opens device setup / Bluetooth enable from Home.
Future<void> openHomeDeviceConnection(
  BuildContext context,
  AppController controller,
) async {
  if (!controller.bluetoothAdapterOn) {
    final ok = await BluetoothConnectionGuard.requestEnableBluetooth();
    if (!context.mounted) return;
    if (!ok) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DeviceSetupScreen(controller: controller),
        ),
      );
    }
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeviceSetupScreen(controller: controller),
    ),
  );
}

/// Live glucose title row, BLE status chip, and last-reading subtitle.
class HomeReadingCard extends StatelessWidget {
  const HomeReadingCard({
    super.key,
    required this.controller,
    required this.mg,
    required this.isBleLive,
    required this.showDisconnectError,
    required this.inTarget,
    required this.isUrgentLow,
    required this.isHigh,
    required this.scannedAt,
  });

  final AppController controller;
  final int? mg;
  final bool isBleLive;
  final bool showDisconnectError;
  final bool inTarget;
  final bool isUrgentLow;
  final bool isHigh;
  final DateTime? scannedAt;

  @override
  Widget build(BuildContext context) {
    final lastSample = GlucoseStatistics.latestUsable(
      displayed: controller.homeDisplayedLatest,
      history: controller.history,
    );
    final link = controller.bleConnectionStatus;
    final btOff = !controller.bluetoothAdapterOn;
    // Warm-up is gated on SensorWarmupScreen — Home always shows live UI.
    const warming = false;
    final label = showDisconnectError
        ? 'No sensor'
        : !isBleLive
            ? 'Reconnecting'
            : mg == null
                ? 'Waiting'
                : isUrgentLow
                    ? 'Urgent low'
                    : isHigh
                        ? 'Above range'
                        : inTarget
                            ? 'In range'
                            : 'Below range';
    final chipColor = isUrgentLow || isHigh || (mg != null && !inTarget)
        ? AppColors.danger
        : AppColors.success;
    final refreshing = controller.refreshingLive;
    final readingAt = scannedAt ?? lastSample?.measuredAt;
    final readingTime = readingAt == null
        ? null
        : DateFormat.jm().format(readingAt.toLocal());

    final statusChip = BleConnectionStatus.forHome(
      bluetoothOn: !btOff,
      showDisconnectError: showDisconnectError,
      isBleLive: link.isLive || controller.isSdkBleLinked,
      base: link,
      hasReading: mg != null,
      hasFreshLive: controller.hasFreshLiveGlucose,
    );

    final subtitle = btOff
        ? (readingTime == null
            ? 'Turn on Bluetooth to resume live monitoring'
            : 'Bluetooth is off. Last reading $readingTime')
        : showDisconnectError
            ? (readingTime == null
                ? 'No sensor linked'
                : 'Sensor not connected. Last reading $readingTime')
            : !isBleLive
                ? (readingTime == null
                    ? 'Trying to reach your sensor…'
                    : controller.isLiveGlucoseStale
                        ? 'Link up but no new reading since $readingTime — recovering…'
                        : 'Reconnecting automatically… last reading $readingTime')
                : readingTime == null
                    ? 'Sensor linked — waiting for first reading'
                    : 'Last reading at $readingTime';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Your glucose',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Refresh sensor reading',
              onPressed: refreshing
                  ? null
                  : () => unawaited(controller.refreshLiveGlucose()),
              icon: refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.primary,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded, size: 22),
              color: AppColors.primary,
              style: IconButton.styleFrom(
                backgroundColor: AppColors.primarySoft,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _HomeBleStatusChip(status: statusChip),
        const SizedBox(height: 6),
        Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: !isBleLive || btOff
                ? AppColors.danger
                : AppColors.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (mg != null && !warming) ...[
          const SizedBox(height: 6),
          Text(
            !isBleLive ? 'Last reading' : label,
            style: TextStyle(
              color: !isBleLive ? AppColors.textSecondary : chipColor,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ],
      ],
    );
  }
}

class _HomeBleStatusChip extends StatelessWidget {
  const _HomeBleStatusChip({required this.status});

  final BleConnectionStatus status;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: status.color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: status.color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(status.icon, size: 16, color: status.color),
            const SizedBox(width: 6),
            Text(
              status.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: status.color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
