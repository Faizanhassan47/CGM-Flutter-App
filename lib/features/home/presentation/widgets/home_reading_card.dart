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

/// Live glucose title row, status subtitle, and reconnect CTA.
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
    final subtitle = !controller.bluetoothAdapterOn
        ? (readingAt == null
            ? 'Bluetooth is off — live monitoring interrupted'
            : 'Bluetooth is off. Last reading ${DateFormat.jm().format(readingAt.toLocal())}')
        : showDisconnectError
            ? (lastSample == null
                ? 'Device is not connected'
                : 'Device is not connected. Last reading ${DateFormat.jm().format(lastSample.measuredAt.toLocal())}')
            : !isBleLive
                ? (readingAt == null
                    ? 'Reconnecting to sensor…'
                    : 'Reconnecting… last reading at ${DateFormat.jm().format(readingAt.toLocal())}')
                : readingAt == null
                    ? 'No reading yet'
                    : 'Last reading at ${DateFormat.jm().format(readingAt.toLocal())}';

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
        const SizedBox(height: 4),
        GestureDetector(
          onTap: !isBleLive
              ? () => unawaited(openHomeDeviceConnection(context, controller))
              : null,
          child: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: !isBleLive ? AppColors.danger : AppColors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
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
        if (!isBleLive) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () =>
                unawaited(openHomeDeviceConnection(context, controller)),
            icon: Icon(
              showDisconnectError
                  ? Icons.bluetooth_searching_rounded
                  : Icons.bluetooth_disabled_rounded,
              size: 20,
            ),
            label: Text(
              !controller.bluetoothAdapterOn
                  ? 'Enable Bluetooth'
                  : showDisconnectError
                      ? 'Connect sensor'
                      : 'Reconnect device',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
