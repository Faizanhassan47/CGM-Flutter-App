import 'package:flutter/material.dart';

import '../../../../core/widgets/page_top_bar.dart';
import '../../../../state/app_controller.dart';
import '../../domain/sensor_status_resolver.dart';
import '../../../alerts/presentation/alerts_screen.dart';

/// Top bar: display name, warm-up / sensor-life subtitle, alerts action.
class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final displayName = controller.fullName.trim().isNotEmpty
            ? controller.fullName.trim().split(' ').first
            : 'Visole';
        final greeting = SensorStatusResolver.greetingFor(DateTime.now());
        final subtitle = SensorStatusResolver.headerSubtitle(
          greeting: greeting,
          activeSensorSession: controller.activeSensorSession,
          sensorWarmupEndAt: controller.sensorWarmupEndAt,
          wearActivatedAt: controller.wear?.activatedAt,
          sensorLifeStartedAt: controller.sensorLifeStartedAt,
          sensorLifeRemainingDays: controller.sensorLifeRemainingDays,
        );
        return PageTopBar(
          title: displayName,
          subtitle: subtitle,
          trailing: PageTopAction(
            tooltip: 'Alerts',
            icon: Icons.notifications_none_rounded,
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AlertsScreen(controller: controller),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
