import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../state/app_controller.dart';

/// Shown after the 14-day sensor life ends, during the 12h grace window.
class SensorGraceBanner extends StatelessWidget {
  const SensorGraceBanner({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final wear = controller.wear;
    if (wear == null) return const SizedBox.shrink();
    final now = DateTime.now();
    if (!now.isAfter(wear.expiresAt)) return const SizedBox.shrink();
    final hoursOver = now.difference(wear.expiresAt).inHours;
    final graceHoursLeft = (12 - hoursOver).clamp(0, 12);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppPalette.hexFFFEF3C7,
        borderRadius: AppRadii.r16,
        border: Border.all(color: AppPalette.hexFFF59E0B),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppPalette.hexFFD97706,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sensor Grace Period Active',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                    color: AppPalette.hexFF92400E,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '14-day lifespan reached. $graceHoursLeft hours grace remaining before replacement required.',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppPalette.hexFFB45309,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
