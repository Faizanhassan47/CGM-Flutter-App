import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_theme.dart';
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

/// Glucose title, refresh, last-reading time, and range label (no BLE chip).
class HomeReadingCard extends StatelessWidget {
  const HomeReadingCard({
    super.key,
    required this.controller,
    required this.mg,
    required this.inTarget,
    required this.isUrgentLow,
    required this.isHigh,
    required this.scannedAt,
  });

  final AppController controller;
  final int? mg;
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
    final chipColor = isUrgentLow || isHigh || (mg != null && !inTarget)
        ? AppColors.danger
        : AppColors.success;
    final refreshing = controller.refreshingLive;
    final readingAt = scannedAt ?? lastSample?.measuredAt;
    final readingTime = readingAt == null
        ? null
        : DateFormat.jm().format(readingAt.toLocal());

    final rangeLabel = mg == null
        ? null
        : isUrgentLow
            ? 'Urgent low'
            : isHigh
                ? 'Above range'
                : inTarget
                    ? 'In range'
                    : 'Below range';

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
        if (readingTime != null) ...[
          const SizedBox(height: 6),
          Text(
            'Last reading at $readingTime',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        if (rangeLabel != null) ...[
          const SizedBox(height: 6),
          Text(
            rangeLabel,
            style: TextStyle(
              color: chipColor,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ],
      ],
    );
  }
}
