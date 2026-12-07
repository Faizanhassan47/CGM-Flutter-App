import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ui_perf.dart';
import '../../../state/app_controller.dart';
import 'widgets/home_header.dart';
import 'widgets/home_sensor_session_sync.dart';
import 'widgets/home_telemetry_section.dart';
import 'widgets/reminder_home_cards.dart';

/// Home tab — composes header, verified sensor session, telemetry, reminders.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.onSwitchTab,
    this.isActive = true,
    this.activeTabListenable,
    this.tabIndex = 0,
  });

  final AppController controller;
  final ValueChanged<int> onSwitchTab;
  final bool isActive;
  final ValueListenable<int>? activeTabListenable;
  final int tabIndex;

  @override
  Widget build(BuildContext context) {
    return HomeSensorSessionSync(
      controller: controller,
      isActive: isActive,
      child: ColoredBox(
        color: AppColors.background,
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppTheme.primaryPurple,
            onRefresh: () async {
              // Pull reading only — do not call reconnect (that flaps GATT).
              await controller.refreshLiveGlucose();
              // Dashboard/DB after; never force BLE restore on scroll-refresh.
              await controller.ensureHomeReadingsLoaded(force: true);
            },
            child: ListView(
              cacheExtent: UiPerf.listCacheExtent(context),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                HomeHeader(controller: controller),
                const SizedBox(height: 16),
                HomeTelemetrySection(
                  controller: controller,
                  isActive: isActive,
                  activeTabListenable: activeTabListenable,
                  tabIndex: tabIndex,
                ),
                const SizedBox(height: 14),
                ReminderHomeCards(api: controller.api),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
