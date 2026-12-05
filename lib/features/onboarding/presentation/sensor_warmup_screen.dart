import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../features/home/data/sensor_session_store.dart';
import '../../../state/app_controller.dart';
import 'sensor_warmup_card.dart';

/// Full-screen warm-up gate after login / device setup.
///
/// Shown only for **new** sensors (`sensor_sessions.status = warming_up`).
/// Old / known BLE hardware skips this (see devices + sensor-sessions APIs)
/// and goes straight to Home.
class SensorWarmupScreen extends StatefulWidget {
  const SensorWarmupScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SensorWarmupScreen> createState() => _SensorWarmupScreenState();
}

class _SensorWarmupScreenState extends State<SensorWarmupScreen> {
  Timer? _poll;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // Keep session clock fresh; when warm-up ends, root leaves this screen.
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(c.checkWarmupFinished());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(c.loadActiveDeviceAndSensor());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  DateTime? get _endAt {
    final fromSession =
        SensorSessionStore.warmupEndsAt(c.activeSensorSession)?.toLocal();
    if (fromSession != null) return fromSession;
    return c.sensorWarmupEndAt;
  }

  DateTime? get _startedAt {
    final session = c.activeSensorSession;
    final raw = session?['activatedAt'] ??
        session?['activated_at'] ??
        session?['startedAt'];
    final parsed = raw == null ? null : DateTime.tryParse('$raw')?.toLocal();
    return parsed ??
        c.wear?.activatedAt.toLocal() ??
        c.sensorLifeStartedAt;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final end = _endAt;
        final awaiting = c.isAwaitingSensorReady && !c.isSensorWarming;

        return Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Sensor warm-up',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.darkPurple,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    awaiting
                        ? 'Warm-up time is done. Waiting for the sensor to confirm it is ready…'
                        : 'Your new sensor needs time to settle before live glucose is shown.',
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Expanded(
                    child: SingleChildScrollView(
                      child: end != null && !awaiting
                          ? SensorWarmupCard(
                              endAt: end,
                              startedAt: _startedAt,
                              onFinished: () =>
                                  unawaited(c.checkWarmupFinished()),
                            )
                          : _AwaitingReadyCard(
                              sensorId: c.activeSensor?['sensorIdentifier']
                                      ?.toString() ??
                                  c.wear?.sensorSn ??
                                  c.wear?.deviceId,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AwaitingReadyCard extends StatelessWidget {
  const _AwaitingReadyCard({this.sensorId});

  final String? sensorId;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: AppColors.primaryBorder.withValues(alpha: 0.65),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 18),
          const Text(
            'Almost ready',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            sensorId != null && sensorId!.trim().isNotEmpty
                ? 'Finishing setup for $sensorId'
                : 'Confirming sensor readiness with the server…',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
