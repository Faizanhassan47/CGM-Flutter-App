import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../screens/alerts/alerts_screen.dart';
import 'package:intl/intl.dart';
import '../../../core/constants/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/ui_perf.dart';
import '../../../state/app_controller.dart';
import '../../../core/widgets/app_animations.dart';
import '../../../core/widgets/app_loading.dart';
import '../../../core/widgets/page_top_bar.dart';
import '../../../screens/onboarding/device_setup_screen.dart';
import '../../../screens/wellness/daily_activities_screen.dart';
import '../../../screens/wellness/meal_reminders_screen.dart';
import '../../../screens/wellness/water_reminders_screen.dart';
import '../../../screens/wellness/wellness_screen.dart';
import '../../../services/bluetooth_connection_guard.dart';
import '../data/sensor_session_store.dart';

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

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning,';
    if (hour < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  Widget _buildTelemetrySection() {
    Widget body() {
      return ValueListenableBuilder<int>(
        valueListenable: controller.telemetryRevision,
        builder: (context, _, __) {
          final isBleLive =
              controller.connection == CgmConnectionState.connected;
          final hasPaired = controller.hasPairedSensor;
          // Red disconnect only when nothing is paired — not during reopen reconnect.
          final showDisconnectError = controller.showSensorDisconnectedError;
          // Treat paired+reconnecting as "still linked" for status chrome.
          final isConnected = isBleLive ||
              (hasPaired &&
                  controller.connection != CgmConnectionState.scanning &&
                  !showDisconnectError);
          final heating = controller.isSensorWarming;
          final awaitingReady = controller.isAwaitingSensorReady;
          final warmupEnd = controller.sensorWarmupEndAt;
          final sessionStatus =
              '${controller.activeSensorSession?['status'] ?? ''}'
                  .toLowerCase();
          // DB `sensor_sessions.status=active` wins over local wear/SDK clocks.
          final sessionActive =
              sessionStatus == 'active' || sessionStatus == 'ended';
          // Day-11 etc.: sensor already past 2h warm-up — never invent countdown.
          final pastWarmupByAge = controller.pastWarmupBySensorAge;
          // BLE already in CGMDevices → no cooldown timer on Home.
          final knownBle = controller.knownBleSkipsWarmup;
          // Home live card: 5‑min cadence (or reload). Falls back to history.
          // After reopen, keep last reading until a fresh BLE frame arrives.
          GlucoseSample? sample = controller.homeDisplayedLatest;
          if (sample?.value == null) {
            for (var i = controller.history.length - 1; i >= 0; i--) {
              if (controller.history[i].value != null) {
                sample = controller.history[i];
                break;
              }
            }
          }
          final sampleVal = sample?.value;
          final double? rawMg = sampleVal != null
              ? (sampleVal > 30 ? sampleVal : sampleVal * 18.0182)
              : null;
          final int? mg = rawMg?.round();
          final isMmol = controller.preferredGlucoseUnit.toLowerCase().contains(
            'mmol',
          );
          final lowT = controller.targetLow;
          final highT = controller.targetHigh;
          final isUrgentLow = mg != null && mg < 55;
          final inTarget = mg != null && mg >= lowT && mg <= highT;
          final hideLive = !sessionActive &&
              !pastWarmupByAge &&
              !knownBle &&
              controller.suppressWarmupReadings;
          // Show last reading even while BLE reconnects after app reopen.
          final showReading = mg != null && !hideLive && hasPaired;

          // Prefer live controller deadline. Ignore local wear+120m inventing
          // a warm-up when the backend session is already active / sensor aged /
          // BLE already stored in CGMDevices.
          final wearStart = controller.wear?.activatedAt.toLocal();
          final wearEnds = (sessionActive || pastWarmupByAge || knownBle)
              ? null
              : wearStart?.add(
                  Duration(
                    minutes: AppConfig.sensorWarmupMinutes.clamp(0, 24 * 60),
                  ),
                );
          final sessionEnds = SensorSessionStore.warmupEndsAt(
            controller.activeSensorSession,
          )?.toLocal();
          DateTime? effectiveWarmupEnd;
          if (!sessionActive && !pastWarmupByAge && !knownBle) {
            for (final candidate in [warmupEnd, wearEnds, sessionEnds]) {
              if (candidate == null) continue;
              if (!DateTime.now().isBefore(candidate)) continue;
              if (effectiveWarmupEnd == null ||
                  candidate.isAfter(effectiveWarmupEnd)) {
                effectiveWarmupEnd = candidate;
              }
            }
          }
          final showWarmupTimer = !sessionActive &&
              !pastWarmupByAge &&
              !knownBle &&
              effectiveWarmupEnd != null &&
              (heating ||
                  sample?.warmup == true ||
                  SensorSessionStore.isWarmingUp(
                    controller.activeSensorSession,
                  ) ||
                  (wearEnds != null &&
                      DateTime.now().isBefore(wearEnds)));

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _graceBanner(),
              if (showWarmupTimer) ...[
                _SensorWarmupCard(
                  endAt: effectiveWarmupEnd,
                  startedAt: wearStart ?? controller.sensorLifeStartedAt,
                  onFinished: () =>
                      unawaited(controller.checkWarmupFinished()),
                ),
                const SizedBox(height: 14),
              ] else if (awaitingReady) ...[
                const _WaitingForSensorCard(),
                const SizedBox(height: 14),
              ],
              // Hide live glucose until warm-up clock + BLE readiness complete.
              if (!hideLive) ...[
                _readingCard(
                  context,
                  mg: showReading ? mg : null,
                  isConnected: isConnected,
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
                _todayChart(
                  context,
                  lowT,
                  highT,
                  isConnected,
                  isMmol,
                  bleLive: isBleLive,
                  warming: false,
                ),
                const SizedBox(height: 14),
                _statGrid(isConnected),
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

  @override
  Widget build(BuildContext context) {
    // Reminder cards stay outside the glucose listener so API-backed widgets
    // are not rebuilt on every telemetry tick.
    return ColoredBox(
      color: AppColors.background,
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppTheme.primaryPurple,
          onRefresh: () async {
            // Pull-to-refresh: live reading → DB instantly (every time).
            await controller.refreshLiveGlucose();
          },
          child: ListView(
            cacheExtent: UiPerf.listCacheExtent(context),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final displayName = controller.fullName.trim().isNotEmpty
                      ? controller.fullName.trim().split(' ').first
                      : 'Visole';
                  final warmupEnd = controller.sensorWarmupEndAt;
                  String subtitle;
                  if (warmupEnd != null &&
                      DateTime.now().isBefore(warmupEnd)) {
                    final left = warmupEnd.difference(DateTime.now());
                    final h = left.inHours;
                    final m = left.inMinutes.remainder(60);
                    final s = left.inSeconds.remainder(60);
                    final clock =
                        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
                    subtitle = '$_greeting · Warm-up $clock';
                  } else if (controller.wear == null &&
                      controller.sensorLifeStartedAt == null) {
                    subtitle = _greeting;
                  } else {
                    final days = controller.sensorLifeRemainingDays;
                    final life = days > 0
                        ? '$days days left on this sensor'
                        : 'Replace this sensor';
                    subtitle = '$_greeting · $life';
                  }
                  return PageTopBar(
                    title: displayName,
                    subtitle: subtitle,
                    trailing: PageTopAction(
                      tooltip: 'Alerts',
                      icon: Icons.notifications_none_rounded,
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                AlertsScreen(controller: controller),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),
              _buildTelemetrySection(),
              const SizedBox(height: 14),
              _ReminderHomeCards(api: controller.api),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _graceBanner() {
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

  Widget _readingCard(
    BuildContext context, {
    required int? mg,
    required bool isConnected,
    required bool isBleLive,
    required bool showDisconnectError,
    required bool inTarget,
    required bool isUrgentLow,
    required bool isHigh,
    required DateTime? scannedAt,
  }) {
    GlucoseSample? lastSample = controller.homeDisplayedLatest;
    if (lastSample?.value == null) {
      for (var i = controller.history.length - 1; i >= 0; i--) {
        if (controller.history[i].value != null) {
          lastSample = controller.history[i];
          break;
        }
      }
    }
    final warming = controller.suppressWarmupReadings;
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
                  // Reload icon: same as pull — live reading → DB instantly.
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
          onTap: !isBleLive ? () => _openDeviceConnection(context) : null,
          child: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: !isBleLive
                  ? AppColors.danger
                  : AppColors.textSecondary,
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
        // BLE disconnected → route to device setup / connection screen.
        if (!isBleLive) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _openDeviceConnection(context),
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

  void _openDeviceConnection(BuildContext context) {
    // Phone Bluetooth off → ask OS to enable first; else open pairing/setup.
    if (!controller.bluetoothAdapterOn) {
      unawaited(() async {
        final ok = await BluetoothConnectionGuard.requestEnableBluetooth();
        if (!context.mounted) return;
        if (!ok) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => DeviceSetupScreen(controller: controller),
            ),
          );
        }
      }());
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeviceSetupScreen(controller: controller),
      ),
    );
  }

  Widget _todayChart(
    BuildContext context,
    double lowT,
    double highT,
    bool isConnected,
    bool mmol, {
    bool bleLive = false,
    bool warming = false,
  }) {
    return RepaintBoundary(
      child: _HomeChart(
        samples: controller.history,
        latest: controller.homeDisplayedLatest,
        low: lowT,
        high: highT,
        mmol: mmol,
        connected: isConnected,
        bleLive: bleLive,
        warming: warming,
        sensorActiveSince: controller.wear?.activatedAt,
        api: controller.api,
        onConnect: () => _openDeviceConnection(context),
      ),
    );
  }

  Widget _statGrid(bool isConnected) {
    final cutoff = DateTime.now().subtract(const Duration(hours: 12));
    final values = <double>[];
    if (isConnected) {
      // History is sorted ascending — walk from the end and stop early.
      for (var i = controller.history.length - 1; i >= 0; i--) {
        final s = controller.history[i];
        if (!s.measuredAt.isAfter(cutoff)) break;
        if (s.value == null) continue;
        values.add(s.value! > 30 ? s.value! : s.value! * 18.0182);
      }
    }
    final avg = values.isEmpty
        ? null
        : (values.reduce((a, b) => a + b) / values.length).round();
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
    // One row of three equal cards under live reading.
    return SizedBox(
      height: 108,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _stat(
              Icons.medication_outlined,
              AppColors.primarySoft,
              AppColors.primary,
              'Average',
              avg == null ? '--' : '$avg',
              'mg/dL · 12h',
              false,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _stat(
              Icons.touch_app_outlined,
              AppColors.primarySoft,
              AppColors.primary,
              'Sensor life',
              life,
              lifeNote.isEmpty ? '14-day life' : lifeNote,
              false,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _stat(
              Icons.bolt,
              AppColors.primarySoft,
              AppColors.success,
              'Status',
              status,
              statusNote.isEmpty
                  ? (isConnected ? 'Streaming' : 'No link')
                  : statusNote,
              false,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(
    IconData icon,
    Color bg,
    Color fg,
    String title,
    String value,
    String note,
    bool filled,
  ) {
    final titleColor = filled ? Colors.white70 : AppColors.textSecondary;
    final valueColor = filled ? Colors.white : AppColors.textPrimary;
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

  Widget _buildSensorStatusCard(BuildContext context, bool isConnected) {
    return InkWell(
      borderRadius: AppRadii.r20,
      onTap: () {
        if (!isConnected) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DeviceSetupScreen(controller: controller),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'CGM Sensor is connected and streaming telemetry normally.',
              ),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadii.r20,
          border: Border.all(color: AppPalette.hexFFEFEBF6, width: 1.2),
        ),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                if (isConnected)
                  const SubtlePulseIndicator(
                    color: AppTheme.successGreen,
                    size: 26,
                  ),
                Icon(
                  isConnected
                      ? Icons.sensors_rounded
                      : Icons.sensors_off_rounded,
                  color: isConnected
                      ? AppTheme.successGreen
                      : AppTheme.primaryPurple,
                  size: 24,
                ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Sensor status',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    controller.showSensorDisconnectedError
                        ? 'Not connected'
                        : controller.isBleConnected
                            ? 'Connected'
                            : 'Reconnecting...',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: controller.showSensorDisconnectedError
                          ? AppColors.danger
                          : controller.isBleConnected
                              ? AppTheme.successGreen
                              : AppTheme.darkPurple,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right,
              color: AppTheme.textMuted,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectCgmBanner(BuildContext context) {
    return Container(
      padding: AppInsets.all18,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppPalette.hexFF512DA8, AppPalette.hexFF673AB7],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: AppRadii.r22,
      ),
      child: Row(
        children: [
          Container(
            padding: AppInsets.all10,
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.18),
              borderRadius: AppRadii.r14,
            ),
            child: const Icon(Icons.wifi, color: AppColors.surface, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Connect a CGM sensor',
                  style: TextStyle(
                    color: AppColors.surface,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'See live glucose data on your dashboard',
                  style: TextStyle(color: AppColors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.surface,
              foregroundColor: AppTheme.primaryPurple,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              minimumSize: const Size(80, 36),
            ),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DeviceSetupScreen(controller: controller),
                ),
              );
            },
            child: const Text(
              'Connect',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryCyanCard(
    BuildContext context,
    int? mg,
    String statusText,
    double lowT,
    double highT, {
    required bool isConnected,
    String unitStr = 'mg/dL',
    String displayGlucose = '--',
    String targetStr = '80-130',
    bool isUrgentLow = false,
    bool isHigh = false,
  }) {
    if (!isConnected) {
      return Container(
        padding: AppInsets.all22,
        decoration: BoxDecoration(
          color: AppPalette.hexFF00B2E2,
          borderRadius: AppRadii.r26,
          boxShadow: [
            BoxShadow(
              color: AppPalette.hexFF00B2E2.withValues(alpha: 0.25),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Glucose Telemetry',
                  style: TextStyle(
                    color: AppColors.surface,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface.withValues(alpha: 0.22),
                    borderRadius: AppRadii.r12,
                  ),
                  child: const Text(
                    'OFFLINE',
                    style: TextStyle(
                      color: AppColors.surface,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            const Icon(
              Icons.sensors_off_rounded,
              color: AppColors.surface,
              size: 38,
            ),
            const SizedBox(height: 12),
            const Text(
              'Connect your CGM sensor to view live glucose telemetry.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.surface,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DeviceSetupScreen(controller: controller),
                  ),
                );
              },
              icon: const Icon(Icons.add_link_rounded, size: 18),
              label: const Text('Connect sensor'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.surface,
                side: const BorderSide(color: AppColors.white70),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ],
        ),
      );
    }

    // Range bar dot calculation (40 - 300)
    final double? clamped = mg?.clamp(40, 300).toDouble();
    final double? ratio = clamped != null ? (clamped - 40) / (300 - 40) : null;

    // Color logic:
    // When reading goes high (> targetHigh) -> changes color to purple (AppTheme.primaryPurple / #5E2B97)
    // When normal (in target) -> cyan/blue (#00B2E2)
    // When urgent low -> red (#DC2626)
    final Color cardBgColor = isUrgentLow
        ? AppPalette.hexFFDC2626
        : (isHigh ? AppPalette.hexFF5E2B97 : AppPalette.hexFF00B2E2);

    return Container(
      padding: AppInsets.all22,
      decoration: BoxDecoration(
        color: cardBgColor,
        borderRadius: AppRadii.r26,
        boxShadow: [
          BoxShadow(
            color: cardBgColor.withValues(alpha: 0.35),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Glucose Telemetry',
                  style: TextStyle(
                    color: AppColors.surface,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // LIVE / OFFLINE Badge
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.22),
                      borderRadius: AppRadii.r12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: isConnected
                                ? AppPalette.hexFF4ADE80
                                : AppColors.white70,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isConnected ? 'LIVE' : 'CACHED',
                          style: const TextStyle(
                            color: AppColors.surface,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Trend Pill
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.22),
                      borderRadius: AppRadii.r12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isHigh ? 'High ' : (isUrgentLow ? 'Low ' : 'Stable '),
                          style: const TextStyle(
                            color: AppColors.surface,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 22),

          // Glucose Display
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                displayGlucose,
                style: const TextStyle(
                  color: AppColors.surface,
                  fontSize: 66,
                  fontWeight: FontWeight.w900,
                  height: 1,
                  letterSpacing: -1,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    unitStr,
                    style: const TextStyle(
                      color: AppColors.surface,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Target: $targetStr',
                    style: const TextStyle(
                      color: AppColors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => onSwitchTab(1), // go to history
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.surface.withValues(alpha: 0.3),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_forward_rounded,
                    color: AppColors.surface,
                    size: 22,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // In target tag banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.25),
              borderRadius: AppRadii.r16,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.remove_red_eye_outlined,
                  color: AppColors.surface,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    statusText,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.surface,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Range slider bar: 40 ... Target Range (80-130 mg/dL) ... 300
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final barWidth = constraints.maxWidth;
              return Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: 5,
                    width: barWidth,
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.3),
                      borderRadius: AppRadii.r3,
                    ),
                  ),
                  // Target corridor highlight segment
                  Positioned(
                    left: barWidth * ((90 - 40) / (300 - 40)),
                    width: barWidth * ((130 - 90) / (300 - 40)),
                    child: Container(
                      height: 5,
                      color: AppColors.surface.withValues(alpha: 0.8),
                    ),
                  ),
                  // Current reading dot
                  if (ratio != null)
                    Positioned(
                      left: (ratio * barWidth - 6).clamp(0.0, barWidth - 12),
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: const BoxDecoration(
                          color: AppColors.surface,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.black26,
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),

          // Bottom line: "Updated just now", "View History >"
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: const [
                  Icon(
                    Icons.access_time_rounded,
                    size: 14,
                    color: AppColors.white70,
                  ),
                  SizedBox(width: 5),
                  Text(
                    'Updated just now',
                    style: TextStyle(
                      color: AppColors.surface,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              GestureDetector(
                onTap: () => onSwitchTab(1),
                child: const Text(
                  'View History >',
                  style: TextStyle(
                    color: AppColors.surface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTodayAtAGlance(bool isConnected) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Today at a glance',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.darkPurple,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Your current sensor summary',
                  style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
                ),
              ],
            ),
            Builder(
              builder: (context) {
                final pct = controller.sensorLifePercent;
                final color = pct <= 15
                    ? AppTheme.dangerRed
                    : pct <= 40
                    ? AppTheme.warningOrange
                    : AppPalette.hexFF15803D;
                final bg = pct <= 15
                    ? AppPalette.hexFFFFF5F5
                    : pct <= 40
                    ? AppPalette.hexFFFFF9F0
                    : AppPalette.hexFFDCFCE7;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: AppRadii.r12,
                  ),
                  child: Text(
                    '$pct%',
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 14),
        Builder(
          builder: (context) {
            final wear = controller.wear;
            final daysLeft = controller.sensorLifeRemainingDays;
            String lifeText = '$daysLeft days left';
            if (wear != null || controller.sensorLifeStartedAt != null) {
              final now = DateTime.now();
              if (controller.isSensorWarming) {
                lifeText = 'Warming up';
              } else if (controller.isAwaitingSensorReady) {
                lifeText = 'Waiting for sensor';
              } else if (daysLeft <= 0) {
                lifeText = 'Expires today';
              } else if (daysLeft == 1) {
                lifeText = '1 day left';
              } else {
                lifeText = '$daysLeft days left';
              }
            }
            return Row(
              children: [
                Expanded(
                  child: _buildMetricMiniCard(
                    icon: Icons.memory_rounded,
                    iconColor: AppPalette.hexFF00B2E2,
                    iconBg: AppPalette.hexFFE0F7FD,
                    title: 'Sensor',
                    subtitle: isConnected
                        ? 'Connected'
                        : (wear != null ? 'Reconnecting' : 'Standby'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildMetricMiniCard(
                    icon: Icons.access_time_filled_rounded,
                    iconColor: AppTheme.primaryPurple,
                    iconBg: AppTheme.lightPurpleBg,
                    title: 'Life left',
                    subtitle: lifeText,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildMetricMiniCard(
                    icon: Icons.sync_rounded,
                    iconColor: AppPalette.hexFF10B981,
                    iconBg: AppPalette.hexFFD1FAE5,
                    title: 'Last sync',
                    subtitle: DateFormat.jm().format(DateTime.now()),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildMetricMiniCard({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r18,
        border: Border.all(color: AppPalette.hexFFEFEBF6, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: AppInsets.all7,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: AppRadii.r10,
            ),
            child: Icon(icon, color: iconColor, size: 18),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.textMuted,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppTheme.textDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDietAssistantCard(
    int? currentMg,
    double lowTarget,
    double highTarget,
    List<dynamic> historySamples,
  ) {
    final now = DateTime.now();
    final twelveHoursAgo = now.subtract(const Duration(hours: 12));

    // Filter samples within the last 12 hours
    final recentSamples = historySamples.where((s) {
      if (s.value == null || s.warmup == true || s.abnormal == true) {
        return false;
      }
      return s.measuredAt.isAfter(twelveHoursAgo) &&
          s.measuredAt.isBefore(now.add(const Duration(minutes: 5)));
    }).toList();

    int? avg12h;
    int lowCount12h = 0;
    int highCount12h = 0;
    double? trendDiff12h;

    if (recentSamples.isNotEmpty) {
      final values = recentSamples
          .map<double>((s) => s.value! * 18.0182)
          .toList();
      final sum = values.reduce((a, b) => a + b);
      avg12h = (sum / values.length).round();

      lowCount12h = values.where((v) => v < lowTarget).length;
      highCount12h = values.where((v) => v > highTarget).length;

      if (values.length >= 2) {
        trendDiff12h = values.last - values.first;
      }
    }

    final effectiveMg = currentMg ?? avg12h;

    if (effectiveMg == null) {
      return Container(
        padding: AppInsets.all18,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadii.r22,
          border: Border.all(color: AppPalette.hexFFEFEBF6, width: 1.2),
        ),
        child: Row(
          children: const [
            Icon(
              Icons.info_outline_rounded,
              color: AppTheme.textMuted,
              size: 24,
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Connect sensor to view personalized diet recommendations based on your 12-hour report.',
                style: TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final String title;
    final String advice;
    final List<String> foods;
    final Color badgeColor;
    final IconData icon;

    // Decision based on 12-hour report context and current status
    if (effectiveMg < 55) {
      title = 'Urgent Hypoglycemia Ã¢â‚¬Â¢ Fast-Acting Carbs';
      advice =
          'Your glucose dropped critically. Take 15g of fast-acting carbohydrates immediately and re-test in 15 minutes (Rule of 15).';
      foods = [
        '1/2 cup fruit juice',
        '3-4 glucose tablets',
        '1 tbsp honey / syrup',
        '1/2 can regular soda',
      ];
      badgeColor = AppPalette.hexFFEF4444;
      icon = Icons.warning_amber_rounded;
    } else if (effectiveMg < lowTarget || lowCount12h >= 3) {
      title = 'Below Target Ã¢â‚¬Â¢ Hypo Stabilization';
      advice =
          'Your 12-hour history reflects dips below ${lowTarget.round()} mg/dL. Prioritize complex carbs paired with healthy fats and protein to prevent hypoglycemia.';
      foods = [
        'Apple slices with peanut butter',
        'Whole grain toast with avocado',
        'Greek yogurt with walnuts',
        'Handful of mixed nuts & dried fruit',
      ];
      badgeColor = AppPalette.hexFFF97316;
      icon = Icons.cookie_outlined;
    } else if (effectiveMg > 220 || highCount12h >= 8) {
      title = 'High Glucose Load Ã¢â‚¬Â¢ Hydration & Low GI';
      advice =
          'Over the last 12 hours, readings trended above ${highTarget.round()} mg/dL ($highCount12h times). Avoid refined sugars and simple carbs; hydrate generously.';
      foods = [
        'Pure mineral water (16-20 oz)',
        'Steamed broccoli & grilled salmon',
        'Leafy greens with olive oil',
        'Celery sticks & unsalted almonds',
      ];
      badgeColor = AppPalette.hexFF8B5CF6;
      icon = Icons.water_drop_outlined;
    } else if (effectiveMg > highTarget) {
      title = 'Elevated Glucose Ã¢â‚¬Â¢ Fiber & Lean Protein';
      advice =
          'Recent levels are slightly above target. Choose high-fiber foods to slow absorption and take a light 15-minute walk.';
      foods = [
        'Spinach & kale salad',
        'Grilled chicken or tofu bowl',
        'Chia seed pudding (unsweetened)',
        'Cucumber slices with hummus',
      ];
      badgeColor = AppPalette.hexFF8B5CF6;
      icon = Icons.eco_rounded;
    } else {
      title = 'Optimal Glycemic Control Ã¢â‚¬Â¢ Balanced Diet';
      advice =
          'Excellent stability over the past 12 hours. Maintain your metabolic state with whole grains, lean proteins, and unsaturated fats.';
      foods = [
        'Quinoa bowl with avocado & chicken',
        'Steel-cut oats with flaxseeds',
        'Steamed asparagus & tofu',
        'Raw blueberries with cottage cheese',
      ];
      badgeColor = AppPalette.hexFF10B981;
      icon = Icons.restaurant_rounded;
    }

    return Container(
      padding: AppInsets.all18,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r22,
        border: Border.all(color: AppPalette.hexFFEFEBF6, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: AppInsets.all6,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.restaurant_menu_rounded,
                      color: badgeColor,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Smart Diet Assistant',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.darkPurple,
                        ),
                      ),
                      Text(
                        'Based on last 12 hours report',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: AppRadii.r12,
                ),
                child: Text(
                  currentMg != null
                      ? '$currentMg mg/dL'
                      : (avg12h != null ? 'Avg $avg12h' : '--'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 12-Hour Summary Stat Pills
          if (recentSamples.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: AppRadii.r14,
                border: Border.all(color: AppColors.surfaceBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _build12hStatItem(
                    label: '12h Avg',
                    value: avg12h != null ? '$avg12h' : '--',
                    unit: 'mg/dL',
                  ),
                  Container(
                    width: 1,
                    height: 24,
                    color: AppPalette.hexFFE5DCF4,
                  ),
                  _build12hStatItem(
                    label: '12h Trend',
                    value: trendDiff12h == null
                        ? 'Stable'
                        : (trendDiff12h > 15
                              ? '+${trendDiff12h.round()}'
                              : (trendDiff12h < -15
                                    ? '${trendDiff12h.round()}'
                                    : 'Stable')),
                    unit: trendDiff12h != null && trendDiff12h.abs() > 15
                        ? 'mg/dL'
                        : 'flat',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Guidance Box
          Container(
            padding: AppInsets.all14,
            decoration: BoxDecoration(
              color: AppPalette.hexFFF9F9FC,
              borderRadius: AppRadii.r16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: AppInsets.all8,
                      decoration: BoxDecoration(
                        color: badgeColor,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: AppColors.surface, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            advice,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textMuted,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: AppPalette.hexFFECEAF4),
                const SizedBox(height: 10),
                const Text(
                  'Recommended Options for Your 12h Profile:',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: foods.map((f) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: AppRadii.r12,
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_rounded,
                            size: 13,
                            color: badgeColor,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            f,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textDark,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '* Medical Note: Dynamic suggestions automatically adapt according to your 12-hour continuous glucose pattern.',
            style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _build12hStatItem({
    required String label,
    required String value,
    required String unit,
    Color? valueColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: valueColor ?? AppTheme.darkPurple,
          ),
        ),
        Text(
          unit,
          style: const TextStyle(fontSize: 9.5, color: AppTheme.textMuted),
        ),
      ],
    );
  }

  Widget _buildTargetRangeCard(double lowT, double highT) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.r20,
        border: Border.all(color: AppPalette.hexFFEFEBF6, width: 1.2),
      ),
      child: Row(
        children: [
          Container(
            padding: AppInsets.all6,
            decoration: const BoxDecoration(
              color: AppPalette.hexFFDCFCE7,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check,
              color: AppPalette.hexFF15803D,
              size: 18,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Target range',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textDark,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Recommended glucose corridor',
                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
          Text(
            '${lowT.round()} ${highT.round()} mg/dL',
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: AppPalette.hexFF15803D,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown after the warm-up clock ends until BLE confirms the sensor is ready.
class _WaitingForSensorCard extends StatelessWidget {
  const _WaitingForSensorCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: AppColors.primaryBorder.withValues(alpha: 0.65),
        ),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Waiting for sensor',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.3,
            ),
          ),
          SizedBox(height: 8),
          Text(
            'Warm-up time is complete. Keep the sensor connected so Circle can confirm it is ready for glucose monitoring.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: 16),
          Text(
            'Sensor status',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Verifying readiness',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.primary,
            ),
          ),
          SizedBox(height: 14),
          Text(
            'Glucose reading',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            '-- mg/dL',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Warm-up card with a full local HH:MM:SS countdown (wall-clock based).
class _SensorWarmupCard extends StatefulWidget {
  const _SensorWarmupCard({
    required this.endAt,
    this.startedAt,
    this.onFinished,
  });
  final DateTime endAt;
  final DateTime? startedAt;
  final VoidCallback? onFinished;

  @override
  State<_SensorWarmupCard> createState() => _SensorWarmupCardState();
}

class _SensorWarmupCardState extends State<_SensorWarmupCard>
    with WidgetsBindingObserver {
  Timer? _tick;
  bool _finishedNotified = false;

  Duration get _totalWarmup {
    if (widget.startedAt != null) {
      final span = widget.endAt.difference(widget.startedAt!);
      if (span.inSeconds > 0) return span;
    }
    return Duration(minutes: AppConfig.sensorWarmupMinutes.clamp(1, 24 * 60));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startTicker();
  }

  void _startTicker() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      _maybeFinish();
    });
  }

  void _maybeFinish() {
    if (_finishedNotified) return;
    if (DateTime.now().toUtc().isBefore(widget.endAt.toUtc())) return;
    _finishedNotified = true;
    // Defer so parent rebuilds don't fight an in-progress route transition.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onFinished?.call();
    });
  }

  @override
  void didUpdateWidget(covariant _SensorWarmupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.endAt != widget.endAt) {
      _finishedNotified = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted) setState(() {});
      _startTicker();
      _maybeFinish();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    super.dispose();
  }

  String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 99 * 3600);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final remaining =
        widget.endAt.toUtc().difference(DateTime.now().toUtc());
    final left = remaining.isNegative ? Duration.zero : remaining;
    final startAt = widget.startedAt?.toLocal() ??
        widget.endAt.subtract(_totalWarmup);
    final elapsedMs = DateTime.now().difference(startAt).inMilliseconds;
    final remainingFraction =
        (1.0 - (elapsedMs / _totalWarmup.inMilliseconds)).clamp(0.0, 1.0);
    final readyAt = DateFormat.jm().format(widget.endAt.toLocal());
    final startedLabel = DateFormat.jm().format(startAt);
    final lowEnd = UiPerf.isLowEndLayout(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, lowEnd ? 18 : 22, 20, lowEnd ? 18 : 22),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: AppColors.primaryBorder.withValues(alpha: 0.65),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Sensor warm-up',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          const Row(
            children: [
              Icon(Icons.bluetooth_connected_rounded,
                  size: 16, color: AppColors.success),
              SizedBox(width: 6),
              Text(
                'Connected',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.success,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Your sensor is preparing for glucose monitoring.',
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: lowEnd ? 16 : 20),
          Center(
            child: SizedBox(
              width: lowEnd ? 180 : 210,
              height: lowEnd ? 180 : 210,
              child: CustomPaint(
                painter: _WarmupRingPainter(
                  progress: remainingFraction.toDouble(),
                  trackColor: AppColors.primaryBorder.withValues(alpha: 0.35),
                  progressColor: AppColors.primary,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _fmt(left),
                        style: TextStyle(
                          fontSize: lowEnd ? 30 : 36,
                          height: 1,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                          letterSpacing: -1.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'remaining',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: lowEnd ? 14 : 18),
          Text(
            'Started $startedLabel · Ready at $readyAt',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Sensor status',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Warming up',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Glucose reading',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '-- mg/dL',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Use a blood glucose meter if you need to check your glucose during warm-up.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _WarmupRingPainter extends CustomPainter {
  _WarmupRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final stroke = size.shortestSide * 0.08;
    final radius = (size.shortestSide - stroke) / 2;
    const start = -math.pi / 2;

    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    final arc = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, track);
    final sweep = (math.pi * 2) * progress.clamp(0.0, 1.0);
    if (sweep > 0.001) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WarmupRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.trackColor != trackColor;
  }
}

class _ReminderHomeCards extends StatefulWidget {
  const _ReminderHomeCards({required this.api});
  final dynamic api;
  @override
  State<_ReminderHomeCards> createState() => _ReminderHomeCardsState();
}

class _ReminderHomeCardsState extends State<_ReminderHomeCards> {
  Map<String, dynamic>? summary;
  String mealNext = '';
  String waterNext = '';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await widget.api.getWellnessToday();
      final reminders = await widget.api.getWellnessReminders();
      if (!mounted) return;
      setState(() {
        summary = value;
        mealNext = _nextMeal(reminders['schedules']);
        waterNext = _nextWater(reminders['settings']);
      });
    } catch (_) {}
  }

  String _nextMeal(dynamic raw) {
    final now = TimeOfDay.now();
    final minutesNow = now.hour * 60 + now.minute;
    var best = 24 * 60 + 1;
    String label = '';
    for (final item in (raw as List?) ?? const []) {
      final map = item is Map ? item : null;
      if (map == null) continue;
      final parts = '${map['reminderTime'] ?? ''}'.split(':');
      if (parts.length < 2) continue;
      final mins =
          (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
      final delta = mins >= minutesNow
          ? mins - minutesNow
          : mins + 24 * 60 - minutesNow;
      if (delta < best) {
        best = delta;
        label =
            '${map['customName'] ?? map['mealType'] ?? 'Meal'} · ${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}';
      }
    }
    return label;
  }

  String _nextWater(dynamic raw) {
    if (raw is! Map) return '';
    if (raw['waterEnabled'] == false) return '';
    final interval =
        int.tryParse('${raw['waterIntervalMinutes'] ?? 120}') ?? 120;
    if (raw['quietHoursEnabled'] != false &&
        _inQuiet(
          '${raw['quietStart'] ?? '22:00'}',
          '${raw['quietEnd'] ?? '07:00'}',
        )) {
      return 'Quiet until ${raw['quietEnd'] ?? '07:00'}';
    }
    if (interval <= 0) return '';
    return 'Every $interval min';
  }

  bool _inQuiet(String start, String end) {
    int minutes(String value) {
      final parts = value.split(':');
      if (parts.length < 2) return 0;
      return (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
    }

    final now = DateTime.now().hour * 60 + DateTime.now().minute;
    final from = minutes(start);
    final to = minutes(end);
    if (from == to) return false;
    if (from < to) return now >= from && now < to;
    return now >= from || now < to;
  }

  @override
  Widget build(BuildContext context) {
    final meals = (summary?['meals'] as List?)?.length ?? 0;
    final water = (summary?['waterMl'] as num?)?.toInt() ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Today',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        _glanceRow(
          context,
          Icons.restaurant_outlined,
          AppColors.primary,
          'Meals',
          '$meals logged',
          mealNext,
          MealRemindersScreen(api: widget.api),
        ),
        const SizedBox(height: 8),
        _glanceRow(
          context,
          Icons.water_drop_outlined,
          AppColors.primary,
          'Water',
          '$water mL',
          waterNext,
          WaterRemindersScreen(api: widget.api),
        ),
      ],
    );
  }

  Widget _glanceRow(
    BuildContext context,
    IconData icon,
    Color color,
    String title,
    String value,
    String next,
    Widget page,
  ) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (next.isNotEmpty)
                      Text(
                        next,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                value,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Icon(Icons.chevron_right, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    IconData icon,
    Color color,
    String title,
    String value,
    String action,
    Widget page,
  ) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () =>
          Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: color.withValues(alpha: 0.12),
              foregroundColor: color,
              child: Icon(icon, size: 21),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              action,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _WellnessHomeCard extends StatefulWidget {
  const _WellnessHomeCard({required this.api});
  final dynamic api;
  @override
  State<_WellnessHomeCard> createState() => _WellnessHomeCardState();
}

class _WellnessHomeCardState extends State<_WellnessHomeCard> {
  Map<String, dynamic>? summary;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await widget.api.getWellnessToday();
      if (mounted) setState(() => summary = value);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final meals = (summary?['meals'] as List?)?.length ?? 0;
    final water = (summary?['waterMl'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.health_and_safety_outlined),
        title: const Text('Daily Wellness'),
        subtitle: Text('$meals meals logged  Ã¢â‚¬Â¢  $water mL water'),
        trailing: TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => WellnessScreen(api: widget.api)),
          ),
          child: const Text('Open'),
        ),
      ),
    );
  }
}

class _ChartTab {
  const _ChartTab({
    required this.id,
    required this.label,
    required this.span,
    required this.fetchHours,
  });
  final int id;
  final String label;
  final Duration span;
  /// Hours sent to history API (0 = live / local only).
  final int fetchHours;
}

class _HomeChart extends StatefulWidget {
  const _HomeChart({
    required this.samples,
    this.latest,
    required this.low,
    required this.high,
    required this.mmol,
    required this.connected,
    required this.onConnect,
    required this.api,
    this.bleLive = false,
    this.warming = false,
    this.sensorActiveSince,
  });
  final List<GlucoseSample> samples;
  final GlucoseSample? latest;
  final double low;
  final double high;
  final bool mmol;
  final bool connected;
  /// True only when BLE is actually connected (not "reconnecting" hold).
  final bool bleLive;
  final bool warming;
  /// Sensor session start — used with history age to unlock chart tabs.
  final DateTime? sensorActiveSince;
  final VoidCallback onConnect;
  final dynamic api;

  @override
  State<_HomeChart> createState() => _HomeChartState();
}

class _HomeChartState extends State<_HomeChart>
    with SingleTickerProviderStateMixin {
  int range = 0;
  int? picked;
  /// false = gauge (Live) / line spark; true = line trend of readings.
  bool _barMode = false;
  List<DateTime> marks = [];
  String? _pointsCacheKey;
  List<GlucoseSample> _cachedPoints = const [];
  List<GlucoseSample> _serverSamples = const [];
  String? _serverKey;
  bool _loadingServer = false;
  Timer? _unlockTimer;
  int _lastSeenGraphTabCount = 0;

  Duration get _sensorAge {
    final since = widget.sensorActiveSince;
    if (since == null) return Duration.zero;
    final age = DateTime.now().difference(since);
    return age.isNegative ? Duration.zero : age;
  }

  /// Tabs unlock only after the sensor has been active that long.
  List<_ChartTab> get _availableTabs {
    if (!widget.connected || widget.sensorActiveSince == null) {
      return const [];
    }
    final age = _sensorAge;
    final tabs = <_ChartTab>[
      const _ChartTab(
        id: 0,
        label: 'Live',
        span: Duration.zero,
        fetchHours: 0,
      ),
    ];
    if (age >= const Duration(minutes: 10)) {
      tabs.add(
        const _ChartTab(
          id: 1,
          label: '10m',
          span: Duration(minutes: 10),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(minutes: 30)) {
      tabs.add(
        const _ChartTab(
          id: 2,
          label: '30m',
          span: Duration(minutes: 30),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(hours: 1)) {
      tabs.add(
        const _ChartTab(
          id: 3,
          label: '1h',
          span: Duration(hours: 1),
          fetchHours: 1,
        ),
      );
    }
    if (age >= const Duration(hours: 6)) {
      tabs.add(
        const _ChartTab(
          id: 4,
          label: '6h',
          span: Duration(hours: 6),
          fetchHours: 6,
        ),
      );
    }
    if (age >= const Duration(hours: 12)) {
      tabs.add(
        const _ChartTab(
          id: 5,
          label: '12h',
          span: Duration(hours: 12),
          fetchHours: 12,
        ),
      );
    }
    return tabs;
  }

  static const _allGraphTabs = <_ChartTab>[
    _ChartTab(
      id: 1,
      label: '10m',
      span: Duration(minutes: 10),
      fetchHours: 1,
    ),
    _ChartTab(
      id: 2,
      label: '30m',
      span: Duration(minutes: 30),
      fetchHours: 1,
    ),
    _ChartTab(
      id: 3,
      label: '1h',
      span: Duration(hours: 1),
      fetchHours: 1,
    ),
    _ChartTab(
      id: 4,
      label: '6h',
      span: Duration(hours: 6),
      fetchHours: 6,
    ),
    _ChartTab(
      id: 5,
      label: '12h',
      span: Duration(hours: 12),
      fetchHours: 12,
    ),
  ];

  /// Graph tabs stay available after disconnect/restart so prior readings can
  /// still be reviewed from local DB / server history.
  List<_ChartTab> get _graphTabs => _allGraphTabs;

  /// Prefer stored same-day history over the current BLE session length so a
  /// reconnect at 10am still unlocks 6h/12h when 12am—6am readings exist.
  Duration get _unlockAge {
    final sensor = _sensorAge;
    final history = _historyCoverageAge;
    return history > sensor ? history : sensor;
  }

  bool _graphTabUnlocked(_ChartTab tab) {
    if (tab.id == 1) return true; // 10m always available in graph mode
    final age = _unlockAge;
    if (tab.id == 2) return age >= const Duration(minutes: 30);
    if (tab.id == 3) return age >= const Duration(hours: 1);
    if (tab.id == 4) return age >= const Duration(hours: 6);
    if (tab.id == 5) return age >= const Duration(hours: 12);
    return false;
  }

  /// How far back local+server samples reach (for unlocking tabs offline).
  Duration get _historyCoverageAge {
    final pool = <GlucoseSample>[
      ...widget.samples,
      ..._serverSamples,
    ];
    DateTime? oldest;
    final now = DateTime.now();
    for (final s in pool) {
      if (s.value == null) continue;
      final at = s.measuredAt.toLocal();
      if (oldest == null || at.isBefore(oldest)) oldest = at;
    }
    if (oldest == null) return Duration.zero;
    final age = now.difference(oldest);
    return age.isNegative ? Duration.zero : age;
  }

  /// Unlocked graph ranges only (for selection fallbacks).
  List<_ChartTab> get _unlockedGraphTabs =>
      _graphTabs.where(_graphTabUnlocked).toList(growable: false);

  _ChartTab get _currentTab {
    if (_barMode) {
      final unlocked = _unlockedGraphTabs;
      for (final t in unlocked) {
        if (t.id == range) return t;
      }
      // Default graph window is always 10m.
      return unlocked.isNotEmpty
          ? unlocked.first
          : _allGraphTabs.first;
    }
    final tabs = _availableTabs;
    for (final t in tabs) {
      if (t.id == range) return t;
    }
    return tabs.isEmpty
        ? const _ChartTab(
            id: 0,
            label: 'Live',
            span: Duration.zero,
            fetchHours: 0,
          )
        : tabs.first;
  }

  Duration get _span => _currentTab.span;
  int get _hours => _currentTab.fetchHours;

  late final AnimationController _draw;

  @override
  void initState() {
    super.initState();
    final reduceMotion = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    _draw = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: reduceMotion ? 0 : 280),
    );
    if (reduceMotion) {
      _draw.value = 1;
    } else {
      _draw.forward();
    }
    _loadMarks();
    _lastSeenGraphTabCount = _unlockedGraphTabs.length;
    // Re-evaluate unlocked tabs as sensor age crosses 10m / 1h / 6h.
    _unlockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final tabs = _barMode ? _unlockedGraphTabs : _availableTabs;
      // Only rebuild when the selected range is invalid or a new tab unlocks.
      if (tabs.every((t) => t.id != range)) {
        setState(() {
          range = tabs.isEmpty ? (_barMode ? 1 : 0) : tabs.first.id;
          picked = null;
        });
        return;
      }
      if (_barMode && tabs.length != _lastSeenGraphTabCount) {
        _lastSeenGraphTabCount = tabs.length;
        setState(() {});
      }
    });
    // Never fetch from build() — that caused wrong-build-scope crashes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureLiveServerFallback();
    });
  }

  @override
  void didUpdateWidget(covariant _HomeChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hadLocal = oldWidget.samples.any((s) => s.value != null);
    final hasLocal = widget.samples.any((s) => s.value != null);
    final lostLink = oldWidget.connected && !widget.connected;
    if ((hadLocal && !hasLocal) || lostLink) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (lostLink || _barMode) {
          _serverKey = null;
          unawaited(_loadServerRange(forLive: !_barMode || range == 0));
        } else {
          _ensureLiveServerFallback();
        }
      });
    }
  }

  void _ensureLiveServerFallback() {
    if (_loadingServer) return;
    // Chart mode / disconnected: always hydrate so restart still shows
    // previous readings from the server/DB for today / selected window.
    if (_barMode || !widget.connected) {
      if (_serverKey == null ||
          (_barMode && range > 0 && (_serverKey?.startsWith('live') ?? false))) {
        unawaited(_loadServerRange(forLive: range == 0 || !_barMode));
      }
      return;
    }
    if (range != 0) return;
    if (_serverKey == 'live6h') return;
    final hasLocal = widget.samples.any((s) => s.value != null);
    if (hasLocal) return;
    unawaited(_loadServerRange(forLive: true));
  }

  int get _hoursSinceLocalMidnight {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    return now.difference(start).inHours.clamp(1, 24) + 1;
  }

  Future<void> _loadServerRange({bool forLive = false}) async {
    // Prefer the selected tab window; always pull at least since local midnight
    // so same-day readings survive disconnect / reconnect / app reopen.
    var hours = forLive ? 12 : _hours;
    if (!forLive && hours <= 0) return;
    final dayHours = _hoursSinceLocalMidnight;
    if (hours < dayHours) hours = dayHours;
    if (hours < 12 && (_barMode || !widget.connected)) hours = 12;
    if (hours > 24) hours = 24;
    final key = forLive ? 'live12h' : 'r$range-h$hours';
    if (_serverKey == key || _loadingServer) return;
    _loadingServer = true;
    if (mounted) setState(() {});
    try {
      final mapped = <GlucoseSample>[];
      var pageNum = 1;
      var hasMore = true;
      // API hard-caps pageSize at 250 — page through a full day of samples.
      while (hasMore && pageNum <= 8) {
        final page = await widget.api.getGlucoseHistory(
          hours: hours,
          page: pageNum,
          pageSize: 250,
        );
        final rawItems = page['items'];
        if (rawItems is List) {
          for (final row in rawItems) {
            if (row is! Map) continue;
            final sample = AppController.sampleFromServerRow(
              Map<String, dynamic>.from(row),
            );
            if (sample != null) mapped.add(sample);
          }
        }
        hasMore = page['hasMore'] == true;
        pageNum++;
        if (rawItems is! List || rawItems.isEmpty) break;
      }
      mapped.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      if (!mounted) return;
      setState(() {
        _serverSamples = mapped;
        _serverKey = key;
        _pointsCacheKey = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _serverSamples = const [];
        _serverKey = key;
        _pointsCacheKey = null;
      });
    } finally {
      _loadingServer = false;
      if (mounted) setState(() {});
    }
  }

  List<GlucoseSample> _pointsForRange(BuildContext context) {
    // Merge local SDK/DB buffer with server hydrate so chart mode still works
    // after restart or sensor disconnect.
    final merged = <String, GlucoseSample>{};
    void take(GlucoseSample s) {
      if (s.value == null) return;
      final key = '${s.wearId}:${s.seq}:${s.measuredAt.toIso8601String()}';
      merged[key] = s;
    }
    for (final s in widget.samples) {
      take(s);
    }
    for (final s in _serverSamples) {
      take(s);
    }
    final source = merged.values.toList()
      ..sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
    final last = source.isEmpty ? null : source.last;
    final live = widget.latest;
    final key =
        '$range|$_barMode|${source.length}|${last?.seq}|${last?.wearId}|${live?.seq}|${live?.value}|${widget.connected}|$_serverKey|${widget.sensorActiveSince}';
    if (_pointsCacheKey == key) return _cachedPoints;
    // Live gauge uses a short window; chart tabs use their span. When
    // disconnected in chart mode with no span, fall back to "today".
    final cutoff = range == 0
        ? DateTime.now().subtract(
            _barMode
                ? Duration(hours: _hoursSinceLocalMidnight)
                : const Duration(minutes: 15),
          )
        : DateTime.now().subtract(_span);
    final raw = <GlucoseSample>[];
    for (var i = source.length - 1; i >= 0; i--) {
      final s = source[i];
      if (!s.measuredAt.isAfter(cutoff)) break;
      if (s.value != null) raw.add(s);
    }
    _cachedPoints = UiPerf.downsample(
      raw.reversed.toList(),
      maxPoints: UiPerf.isLowEndLayout(context) ? 48 : 96,
    );
    _pointsCacheKey = key;
    return _cachedPoints;
  }

  Future<void> _loadMarks() async {
    final from = DateTime.now()
        .toUtc()
        .subtract(const Duration(hours: 24))
        .toIso8601String();
    final found = <DateTime>[];
    try {
      final today = await widget.api.getWellnessToday(startUtc: from);
      for (final item in (today['meals'] as List?) ?? const []) {
        final at = DateTime.tryParse(
          '${item['occurredAtUtc'] ?? ''}',
        )?.toLocal();
        if (at != null) found.add(at);
      }
    } catch (_) {}
    try {
      final activities = await widget.api.getActivities(from: from);
      for (final item in activities) {
        if (item is! Map) continue;
        final at = DateTime.tryParse(
          '${item['occurredAtUtc'] ?? ''}',
        )?.toLocal();
        if (at != null) found.add(at);
      }
    } catch (_) {}
    if (mounted) setState(() => marks = found);
  }

  Future<void> _noteSheet() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DailyActivitiesScreen(api: widget.api)),
    );
    if (mounted) _loadMarks();
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    _draw.dispose();
    super.dispose();
  }

  void _select(int item) {
    final allowed = _barMode
        ? _unlockedGraphTabs.any((t) => t.id == item)
        : _availableTabs.any((t) => t.id == item);
    if (!allowed) return;
    setState(() {
      range = item;
      picked = null;
      _serverKey = null;
      _pointsCacheKey = null;
    });
    if (UiPerf.skipDecorativeMotion(context)) {
      _draw.value = 1;
    } else {
      _draw.forward(from: 0);
    }
    if (item > 0 || _barMode || !widget.connected) {
      unawaited(_loadServerRange());
    }
  }

  void _pick(double dx, double width, int count) {
    if (count < 2 || width <= 8) return;
    // Bar chart leaves room for the Y-axis gutter on the left.
    final left = _barMode ? 36.0 : 4.0;
    final usable = (width - left - 8).clamp(1.0, width);
    final t = ((dx - left) / usable).clamp(0.0, 1.0);
    setState(() => picked = (t * (count - 1)).round());
  }

  double _toMg(GlucoseSample s) {
    final v = s.value!;
    return v > 30 ? v : v * 18.0182;
  }

  /// Downsample dense history so the line trend stays smooth and readable.
  List<GlucoseSample> _bucketForTrend(
    List<GlucoseSample> samples, {
    int maxPoints = 48,
  }) {
    if (samples.length <= maxPoints) return samples;
    final out = <GlucoseSample>[];
    for (var i = 0; i < maxPoints; i++) {
      final start = (i * samples.length / maxPoints).floor();
      final end = (((i + 1) * samples.length / maxPoints).floor())
          .clamp(start + 1, samples.length);
      out.add(samples[end - 1]);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _barMode ? _unlockedGraphTabs : _availableTabs;
    if (_barMode) {
      if (range == 0 || tabs.every((t) => t.id != range)) {
        range = 1; // default graph tab
      }
    } else if (tabs.isNotEmpty && tabs.every((t) => t.id != range)) {
      range = tabs.first.id;
    }
    final rawPoints = widget.warming ? const <GlucoseSample>[] : _pointsForRange(context);
    final points = _barMode ? _bucketForTrend(rawPoints) : rawPoints;
    final values = points.map(_toMg).toList();
    final times = points.map((s) => s.measuredAt).toList();
    String shown(double mg) =>
        widget.mmol ? (mg / 18.0182).toStringAsFixed(1) : mg.round().toString();
    // Live tip matches Home card (5â€‘min cadence / reload via homeDisplayedLatest).
    // Never show a live reading while the 2-hour warmup timer is active.
    final liveSample = widget.warming
        ? null
        : (range == 0 && widget.latest?.value != null
            ? widget.latest!
            : (points.isNotEmpty ? points.last : null));
    final liveMg = liveSample == null ? null : _toMg(liveSample);
    final focus = values.isEmpty
        ? 0
        : (picked ?? values.length - 1).clamp(0, values.length - 1);
    final focusLabel = values.isEmpty
        ? ''
        : _barMode
        ? shown(values[focus])
        : '${shown(values[focus])}\n${DateFormat('h:mm a').format(times[focus])}';
    final delta = values.length < 2 ? 0.0 : values.last - values.first;
    final trend = delta.abs() < 8 ? 0 : delta.sign.toInt();
    Widget chartToggle() {
      Widget chip({
        required IconData icon,
        required String tip,
        required bool selected,
        required VoidCallback onTap,
      }) {
        return Tooltip(
          message: tip,
          child: Material(
            color: selected ? AppColors.primary : AppColors.primarySoft,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(
                  icon,
                  size: 18,
                  color: selected ? Colors.white : AppColors.primary,
                ),
              ),
            ),
          ),
        );
      }

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(
            icon: Icons.speed_rounded,
            tip: 'Live gauge / line',
            selected: !_barMode,
            onTap: () {
              if (_barMode) {
                setState(() {
                  _barMode = false;
                  range = 0;
                  picked = null;
                  _pointsCacheKey = null;
                });
              }
            },
          ),
          const SizedBox(width: 6),
          chip(
            icon: Icons.show_chart_rounded,
            tip: 'Line trend — all readings',
            selected: _barMode,
            onTap: () {
              if (!_barMode) {
                setState(() {
                  _barMode = true;
                  // Always open graph on 10m; longer tabs unlock over time.
                  range = 1;
                  picked = null;
                  _pointsCacheKey = null;
                  _serverKey = null; // force reload for this window
                });
                if (UiPerf.skipDecorativeMotion(context)) {
                  _draw.value = 1;
                } else {
                  _draw.forward(from: 0);
                }
                unawaited(_loadServerRange());
              }
            },
          ),
        ],
      );
    }

    Widget softRangeTabs() {
      // Always show 10m / 30m / 1h / 6h; locked ranges stay visible but muted.
      final items = _graphTabs;
      if (items.isEmpty) return const SizedBox.shrink();
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color(0xFFF0F1F3),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            for (final tab in items)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final unlocked = _graphTabUnlocked(tab);
                    final selected = range == tab.id && unlocked;
                    return GestureDetector(
                      onTap: unlocked
                          ? () => _select(tab.id)
                          : () {
                              final need = tab.id == 2
                                  ? '30 minutes'
                                  : tab.id == 3
                                  ? '1 hour'
                                  : tab.id == 4
                                  ? '6 hours'
                                  : '12 hours';
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Available after $need of readings (today or this session)',
                                  ),
                                  behavior: SnackBarBehavior.floating,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(
                          color: selected ? Colors.white : Colors.transparent,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: selected
                              ? [
                                  BoxShadow(
                                    color:
                                        Colors.black.withValues(alpha: 0.07),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : null,
                        ),
                        child: Text(
                          tab.label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                selected ? FontWeight.w800 : FontWeight.w600,
                            color: selected
                                ? const Color(0xFF1C1C1E)
                                : unlocked
                                ? const Color(0xFF8E8E93)
                                : const Color(0xFFC7C7CC),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    }

    Widget paintChart(double progress, BoxConstraints constraints) {
      final painter = _barMode
          ? _TrendLinePainter(
              values: values,
              times: times,
              label: focusLabel,
              index: focus,
              low: widget.low,
              high: widget.high,
              progress: progress,
              mmol: widget.mmol,
            )
          : _SparkPainter(
              values: values,
              times: times,
              label: focusLabel,
              index: focus,
              low: widget.low,
              high: widget.high,
              marks: marks,
              progress: progress,
            );
      return GestureDetector(
        onTapDown: (details) => _pick(
          details.localPosition.dx,
          constraints.maxWidth,
          values.length,
        ),
        child: CustomPaint(
          painter: painter,
          child: const SizedBox.expand(),
        ),
      );
    }

    final showTrendPlot = _barMode && values.isNotEmpty;
    final showLinePlot = !_barMode && range != 0 && values.length >= 2;
    final showGauge = !_barMode && range == 0 && liveMg != null;

    return Container(
      padding: EdgeInsets.fromLTRB(14, 14, 14, _barMode ? 14 : 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: _barMode ? null : Border.all(color: AppColors.surfaceBorder),
        boxShadow: _barMode
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_barMode) ...[
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Glucose trend',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    chartToggle(),
                  ],
                ),
                if (_graphTabs.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  softRangeTabs(),
                ],
              ] else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.bleLive ? 'Live readings' : 'Last reading',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    chartToggle(),
                  ],
                ),
              const SizedBox(height: 12),
              SizedBox(
                height: values.isNotEmpty || liveMg != null ? 250 : 190,
                child: showTrendPlot
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          return UiPerf.skipDecorativeMotion(context)
                              ? paintChart(1.0, constraints)
                              : AnimatedBuilder(
                                  animation: _draw,
                                  builder: (_, __) => paintChart(
                                    Curves.easeOutCubic.transform(_draw.value),
                                    constraints,
                                  ),
                                );
                        },
                      )
                    : (!widget.connected && !_barMode)
                    ? GestureDetector(
                        onTap: widget.onConnect,
                        child: const Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              'Device is not connected. Connect your device to see live glucose readings.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.danger,
                                fontWeight: FontWeight.w700,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                      )
                    : showGauge
                    ? GestureDetector(
                        onTap: _noteSheet,
                        child: _LiveGauge(
                          mg: liveMg!,
                          text: shown(liveMg),
                          unit: widget.mmol ? 'mmol/L' : 'mg/dL',
                          low: widget.low,
                          high: widget.high,
                          trend: trend,
                        ),
                      )
                    : showLinePlot
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          return UiPerf.skipDecorativeMotion(context)
                              ? paintChart(1.0, constraints)
                              : AnimatedBuilder(
                                  animation: _draw,
                                  builder: (_, __) => paintChart(
                                    Curves.easeOutCubic.transform(_draw.value),
                                    constraints,
                                  ),
                                );
                        },
                      )
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text(
                            widget.warming
                                ? 'Sensor is warming up. Live readings will appear after the 2-hour calibration.'
                                : !widget.connected
                                ? (_barMode
                                    ? (_loadingServer
                                        ? 'Loading today\'s readings...'
                                        : 'No saved readings in this time range yet.')
                                    : 'Device is not connected. Connect your device to see live glucose readings.')
                                : _barMode
                                ? (_loadingServer
                                    ? 'Loading today\'s readings...'
                                    : 'No readings yet for this time range')
                                : range == 0
                                ? 'Collecting live glucose readings'
                                : 'Collecting ${_currentTab.label} trend...',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: widget.warming
                                  ? AppColors.primary
                                  : !widget.connected
                                  ? AppColors.danger
                                  : AppColors.textSecondary,
                              fontWeight: widget.warming || !widget.connected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
          if (_loadingServer)
            Positioned.fill(
              child: ColoredBox(
                color: AppColors.surface.withValues(alpha: 0.78),
                child: const Center(
                  child: AppLoadingMark(compact: true, message: 'Loading...'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveGauge extends StatelessWidget {
  const _LiveGauge({
    required this.mg,
    required this.text,
    required this.unit,
    required this.low,
    required this.high,
    required this.trend,
  });
  final double mg;
  final String text;
  final String unit;
  final double low;
  final double high;
  final int trend;

  @override
  Widget build(BuildContext context) {
    final color = mg < low || mg > high ? AppColors.danger : AppColors.success;
    final arrow = trend > 0
        ? Icons.trending_up_rounded
        : trend < 0
        ? Icons.trending_down_rounded
        : Icons.trending_flat_rounded;
    return CustomPaint(
      painter: _GaugePainter(mg: mg),
      child: Center(
        child: Container(
          width: 118,
          height: 118,
          decoration: const BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(arrow, color: color, size: 22),
              Text(
                text,
                style: TextStyle(
                  fontSize: 40,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({required this.mg});
  final double mg;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 + 8);
    final radius = math.min(size.width, size.height) / 2 - 8;
    const start = math.pi * 0.85;
    const sweep = math.pi * 1.3;
    final track = Paint()
      ..color = AppColors.primarySoft
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    final arc = Paint()
      ..color = AppColors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(rect, start, sweep, false, track);
    final t = ((mg - 40) / 260).clamp(0.0, 1.0);
    canvas.drawArc(rect, start, sweep * t, false, arc);
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) =>
      oldDelegate.mg != mg;
}

class _TrendLinePainter extends CustomPainter {
  _TrendLinePainter({
    required this.values,
    required this.times,
    required this.label,
    required this.index,
    required this.progress,
    required this.low,
    required this.high,
    this.mmol = false,
  });
  final List<double> values;
  final List<DateTime> times;
  final String label;
  final int index;
  final double progress;
  final double low;
  final double high;
  final bool mmol;

  static const _accent = AppColors.primary;
  static const _grid = Color(0xFFD8D9DD);
  static const _axis = Color(0xFFAEAEB2);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width < 40 || size.height < 40) return;
    const leftGutter = 36.0;
    const bottomGutter = 26.0;
    const topGutter = 36.0;
    final plot = Rect.fromLTWH(
      leftGutter,
      topGutter,
      size.width - leftGutter - 8,
      size.height - topGutter - bottomGutter,
    );

    final dataMin = values.reduce((a, b) => a < b ? a : b);
    final dataMax = values.reduce((a, b) => a > b ? a : b);
    var minV = (dataMin - 20).clamp(40.0, 300.0);
    var maxV = (dataMax + 20).clamp(minV + 40.0, 400.0);
    minV = (minV / 20).floor() * 20.0;
    maxV = (maxV / 20).ceil() * 20.0;
    if (maxV <= minV) maxV = minV + 40;
    final span = maxV - minV;
    double yOf(double v) =>
        plot.bottom - ((v - minV) / span).clamp(0.0, 1.0) * plot.height;
    double xOf(int i) => values.length == 1
        ? plot.center.dx
        : plot.left + plot.width * i / (values.length - 1);

    const ticks = 5;
    final dashPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    for (var i = 0; i <= ticks; i++) {
      final v = maxV - (span * i / ticks);
      final y = yOf(v);
      _drawDashedLine(
        canvas,
        Offset(plot.left, y),
        Offset(plot.right, y),
        dashPaint,
      );
      final axisText = mmol
          ? (v / 18.0182).toStringAsFixed(0)
          : v.round().toString();
      final tp = TextPainter(
        text: TextSpan(
          text: axisText,
          style: const TextStyle(
            color: _axis,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plot.left - tp.width - 8, y - tp.height / 2));
    }

    // Target range band.
    final bandTop = yOf(high).clamp(plot.top, plot.bottom);
    final bandBottom = yOf(low).clamp(plot.top, plot.bottom);
    canvas.drawRect(
      Rect.fromLTRB(
        plot.left,
        math.min(bandTop, bandBottom),
        plot.right,
        math.max(bandTop, bandBottom),
      ),
      Paint()..color = AppColors.success.withValues(alpha: 0.12),
    );

    final n = values.length;
    final focus = index.clamp(0, n - 1);
    final points = <Offset>[
      for (var i = 0; i < n; i++) Offset(xOf(i), yOf(values[i])),
    ];

    final linePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }
    final metrics = linePath.computeMetrics().toList();
    final drawn = metrics.isEmpty
        ? linePath
        : metrics.first.extractPath(
            0,
            metrics.first.length * progress.clamp(0.0, 1.0),
          );

    // Soft fill under the visible line.
    if (points.length >= 2) {
      final fill = Path.from(drawn)
        ..lineTo(points[focus].dx, plot.bottom)
        ..lineTo(points.first.dx, plot.bottom)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(plot.left, plot.top),
            Offset(plot.left, plot.bottom),
            [
              _accent.withValues(alpha: 0.22),
              _accent.withValues(alpha: 0.02),
            ],
          ),
      );
    }

    canvas.drawPath(
      drawn,
      Paint()
        ..color = _accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final focusPt = points[focus];
    canvas.drawLine(
      Offset(focusPt.dx, focusPt.dy),
      Offset(focusPt.dx, plot.bottom),
      Paint()
        ..color = _grid
        ..strokeWidth = 1,
    );
    canvas.drawCircle(focusPt, 5.5, Paint()..color = _accent);
    canvas.drawCircle(focusPt, 2.4, Paint()..color = Colors.white);

    final tip = TextPainter(
      text: TextSpan(
        text: label.isEmpty ? values[focus].round().toString() : label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w800,
          height: 1.1,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    const tipPadX = 12.0;
    const tipPadY = 7.0;
    final tipW = tip.width + tipPadX * 2;
    final tipH = tip.height + tipPadY * 2;
    final tipLeft = (focusPt.dx - tipW / 2).clamp(4.0, size.width - tipW - 4);
    final tipTop = (focusPt.dy - tipH - 14).clamp(2.0, size.height);
    final tipRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(tipLeft, tipTop, tipW, tipH),
      const Radius.circular(12),
    );
    canvas.drawRRect(tipRect, Paint()..color = _accent);
    final caret = Path()
      ..moveTo(focusPt.dx - 6, tipTop + tipH - 0.5)
      ..lineTo(focusPt.dx, tipTop + tipH + 7)
      ..lineTo(focusPt.dx + 6, tipTop + tipH - 0.5)
      ..close();
    canvas.drawPath(caret, Paint()..color = _accent);
    tip.paint(canvas, Offset(tipLeft + tipPadX, tipTop + tipPadY));

    final labelCount = math.min(5, n);
    for (var i = 0; i < labelCount; i++) {
      final idx = labelCount == 1
          ? 0
          : ((n - 1) * i / (labelCount - 1)).round();
      final text = _xLabel(times[idx], times);
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: idx == focus ? const Color(0xFF1C1C1E) : _axis,
            fontSize: 11,
            fontWeight: idx == focus ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final x = (xOf(idx) - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }
  }

  String _xLabel(DateTime t, List<DateTime> all) {
    if (all.length >= 2) {
      final span = all.last.difference(all.first).abs();
      if (span >= const Duration(days: 1)) {
        return DateFormat('E').format(t).substring(0, 1);
      }
    }
    return DateFormat('h:mm').format(t);
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 4.0;
    const gap = 4.0;
    final total = (b.dx - a.dx).abs();
    var x = a.dx;
    while (x < b.dx) {
      final end = math.min(x + dash, b.dx);
      canvas.drawLine(Offset(x, a.dy), Offset(end, a.dy), paint);
      x += dash + gap;
      if (x >= a.dx + total) break;
    }
  }

  @override
  bool shouldRepaint(covariant _TrendLinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.label != label ||
      oldDelegate.index != index ||
      oldDelegate.progress != progress ||
      oldDelegate.low != low ||
      oldDelegate.high != high ||
      oldDelegate.mmol != mmol;
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({
    required this.values,
    required this.times,
    required this.label,
    required this.index,
    required this.progress,
    required this.low,
    required this.high,
    required this.marks,
  });
  final List<double> values;
  final List<DateTime> times;
  final String label;
  final int index;
  final double progress;
  final double low;
  final double high;
  final List<DateTime> marks;
  static const line = AppColors.primary;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width < 40 || size.height < 40) return;
    const bottomGutter = 22.0;
    final plot = Rect.fromLTWH(
      4,
      28,
      size.width - 8,
      size.height - 28 - bottomGutter,
    );
    final minV = values.reduce((a, b) => a < b ? a : b) - 12;
    final maxV = values.reduce((a, b) => a > b ? a : b) + 18;
    final span = (maxV - minV).abs() < 1 ? 1.0 : (maxV - minV);
    double yOf(double v) => plot.bottom - ((v - minV) / span) * plot.height;
    double xOf(int i) => plot.left + plot.width * i / (values.length - 1);
    final bandTop = yOf(high).clamp(plot.top, plot.bottom);
    final bandBottom = yOf(low).clamp(plot.top, plot.bottom);
    canvas.drawRect(
      Rect.fromLTRB(plot.left, bandTop, plot.right, bandBottom),
      Paint()..color = AppColors.success.withValues(alpha: 0.14),
    );

    final path = Path();
    final points = <Offset>[];
    for (var i = 0; i < values.length; i++) {
      final p = Offset(xOf(i), yOf(values[i]));
      points.add(p);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    final metrics = path.computeMetrics().toList();
    final drawn = metrics.isEmpty
        ? path
        : metrics.first.extractPath(
            0,
            metrics.first.length * progress.clamp(0, 1),
          );
    canvas.drawPath(
      drawn,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final last = points[index.clamp(0, points.length - 1)];
    canvas.drawLine(
      Offset(last.dx, last.dy),
      Offset(last.dx, plot.bottom),
      Paint()
        ..color = AppColors.surfaceBorder
        ..strokeWidth = 1,
    );
    canvas.drawCircle(last, 5, Paint()..color = AppColors.primary);
    canvas.drawCircle(last, 2.2, Paint()..color = AppColors.surface);
    for (final mark in marks) {
      var nearest = 0;
      var best = 1 << 30;
      for (var i = 0; i < times.length; i++) {
        final gap = times[i].difference(mark).inMinutes.abs();
        if (gap < best) {
          best = gap;
          nearest = i;
        }
      }
      if (best > 30) continue;
      canvas.drawCircle(
        points[nearest].translate(0, -12),
        5,
        Paint()..color = AppColors.primary,
      );
    }

    final badge = TextPainter(
      text: TextSpan(
        children: [
          for (final line in label.split('\n'))
            TextSpan(
              text: line == label.split('\n').first ? '$line\n' : line,
              style: line == label.split('\n').first
                  ? const TextStyle(
                      fontSize: 15,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    )
                  : const TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: ui.TextDirection.ltr,
    )..layout();
    final maxX = size.width - badge.width;
    final maxY = (last.dy - badge.height - 8).clamp(0.0, size.height);
    badge.paint(
      canvas,
      Offset(
        maxX <= 0 ? 0 : (last.dx - badge.width / 2).clamp(0.0, maxX),
        maxY,
      ),
    );

    for (var i = 0; i < 5; i++) {
      final index = ((values.length - 1) * i / 4).round();
      final tp = TextPainter(
        text: TextSpan(
          text: DateFormat('h:mm').format(times[index]),
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      final limit = size.width - tp.width;
      final x = limit <= 0
          ? 0.0
          : (xOf(index) - tp.width / 2).clamp(0.0, limit);
      tp.paint(canvas, Offset(x, size.height - tp.height));
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.label != label ||
      oldDelegate.index != index ||
      oldDelegate.marks.length != marks.length ||
      oldDelegate.progress != progress;
}
