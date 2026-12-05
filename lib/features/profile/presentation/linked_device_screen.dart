import 'dart:async';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/page_top_bar.dart';
import '../../../core/widgets/pill_button.dart';
import '../../../services/sensor_unpair_guard.dart';
import '../../../state/app_controller.dart';
import '../../onboarding/presentation/pairing_guide_screen.dart';

/// Sensor Management — reconnect + protected advanced removal.
class LinkedDeviceScreen extends StatelessWidget {
  const LinkedDeviceScreen({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isConnected =
            controller.connection == CgmConnectionState.connected;
        final guard = SensorUnpairGuard.instance;
        final life = guard.getSensorRemainingLife(controller);
        final gate = guard.evaluate(controller);
        final serialNumber =
            controller.activeDevice?['serialNumber']?.toString() ??
            controller.wear?.transmitterSn ??
            controller.wear?.sensorSn ??
            controller.wear?.deviceId ??
            controller.activeSensor?['sensorIdentifier']?.toString() ??
            '—';
        final protected = gate == SensorUnpairGate.warmingUp ||
            gate == SensorUnpairGate.activeProtected;

        return Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              children: [
                PageTopBar(
                  title: 'Sensor Management',
                  subtitle: 'Connection and lifespan protection',
                  leading: PageTopAction(
                    icon: Icons.chevron_left,
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'CGM Sensor',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  serialNumber,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.darkPurple,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      isConnected
                          ? Icons.bluetooth_connected_rounded
                          : Icons.bluetooth_disabled_rounded,
                      size: 18,
                      color: isConnected ? AppColors.success : AppColors.danger,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isConnected ? 'Connected' : 'Disconnected',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color:
                            isConnected ? AppColors.success : AppColors.danger,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadii.r20,
                    border: Border.all(color: AppPalette.hexFFEFEBF6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Sensor lifespan remaining',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        life?.formatted ?? '—',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryPurple,
                        ),
                      ),
                      if (life != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          life.dayLabel,
                          style: const TextStyle(
                            fontSize: 14,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        '14-day sensor',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (protected) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppPalette.hexFFE8F8F0,
                      borderRadius: AppRadii.r16,
                      border: Border.all(
                        color: AppPalette.hexFF00B894.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.shield_rounded,
                          color: AppPalette.hexFF00B894,
                          size: 22,
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Sensor protection active',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: AppTheme.textDark,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Your sensor is protected against accidental '
                                'unpairing during its active lifespan.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.35,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (Theme.of(context).platform == TargetPlatform.android) ...[
                  const SizedBox(height: 14),
                  Text(
                    'For uninterrupted monitoring while the screen is locked, '
                    'allow Circle to ignore battery optimizations in system settings.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: AppTheme.textMuted.withValues(alpha: 0.95),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                PillButton(
                  text: 'Reconnect sensor',
                  onPressed: () => unawaited(_reconnect(context)),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => unawaited(_advancedRemoval(context)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    side: BorderSide(
                      color: AppColors.danger.withValues(alpha: 0.45),
                    ),
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadii.r28,
                    ),
                  ),
                  child: const Text(
                    'Advanced sensor removal',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: () => openDeviceSetup(context, controller),
                  child: const Text(
                    'Pair a replacement sensor',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _reconnect(BuildContext context) async {
    try {
      await controller.reconnectSensor();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reconnecting to your sensor…')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Reconnect failed: $e')),
      );
    }
  }

  Future<void> _advancedRemoval(BuildContext context) async {
    final confirmed = await SensorUnpairGuard.instance.requestSensorUnpair(
      context,
      controller,
    );
    if (!confirmed || !context.mounted) return;

    try {
      await controller.permanentlyUnpairSensor(
        confirmPhrase: 'UNPAIR',
        acknowledgeCannotRepair: true,
        acknowledgeLifeLost: true,
        acknowledgeMonitoringStops: true,
        acknowledgeReplacementRequired: true,
        reason: 'user_confirmed_advanced_removal',
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sensor permanently unpaired.')),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not unpair: $e')),
      );
    }
  }
}
