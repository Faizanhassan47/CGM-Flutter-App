import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../state/app_controller.dart';
import '../../domain/glucose_statistics.dart';

/// Three equal summary cards under the live reading (avg / life / status).
class HomeStatGrid extends StatelessWidget {
  const HomeStatGrid({
    super.key,
    required this.controller,
    required this.isConnected,
  });

  final AppController controller;
  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final avg = isConnected
        ? GlucoseStatistics.averageMgDlLast(history: controller.history)
        : null;
    final wear = controller.wear;
    String life = '--';
    String lifeNote = '';
    var status = isConnected ? 'Ready' : 'Offline';
    var statusNote = '';
    if (wear != null || controller.sensorLifeStartedAt != null) {
      final days = controller.sensorLifeRemainingDays;
      life = '${days}d';
      lifeNote = days > 0 ? 'until expiry' : 'replace sensor';
      if (isConnected && controller.isSensorWarming) {
        status = 'Warming up';
        statusNote = 'Sensor preparing';
      } else if (controller.isAwaitingSensorReady) {
        status = 'Waiting';
        statusNote = 'Confirming sensor readiness';
      }
    }

    return SizedBox(
      height: 108,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _HomeStatTile(
              icon: Icons.medication_outlined,
              bg: AppColors.primarySoft,
              fg: AppColors.primary,
              title: 'Average',
              value: avg == null ? '--' : '$avg',
              note: 'mg/dL · 12h',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _HomeStatTile(
              icon: Icons.touch_app_outlined,
              bg: AppColors.primarySoft,
              fg: AppColors.primary,
              title: 'Sensor life',
              value: life,
              note: lifeNote.isEmpty ? '14-day life' : lifeNote,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _HomeStatTile(
              icon: Icons.bolt,
              bg: AppColors.primarySoft,
              fg: AppColors.success,
              title: 'Status',
              value: status,
              note: statusNote.isEmpty
                  ? (isConnected ? 'Streaming' : 'No link')
                  : statusNote,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeStatTile extends StatelessWidget {
  const _HomeStatTile({
    required this.icon,
    required this.bg,
    required this.fg,
    required this.title,
    required this.value,
    required this.note,
  });

  final IconData icon;
  final Color bg;
  final Color fg;
  final String title;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) {
    const titleColor = AppColors.textSecondary;
    const valueColor = AppColors.textPrimary;
    final compactValue = value.length > 7;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: titleColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(icon, size: 16, color: fg),
            ],
          ),
          const Spacer(),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compactValue ? 16 : 22,
              fontWeight: FontWeight.w800,
              color: valueColor,
              height: 1.05,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note.isEmpty ? ' ' : note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: titleColor, height: 1.1),
          ),
        ],
      ),
    );
  }
}
