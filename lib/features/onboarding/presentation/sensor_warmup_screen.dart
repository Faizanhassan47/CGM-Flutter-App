import 'dart:async';

import 'package:flutter/material.dart';

import '../../../api/axios_instance.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/trusted_wall_clock.dart';
import '../../../core/utils/warmup_trusted_clock.dart';
import '../../../features/home/data/sensor_session_store.dart';
import '../../../state/app_controller.dart';
import 'sensor_warmup_card.dart';

/// Full-screen warm-up gate after login / device setup.
///
/// Shown only for **new** sensors (`sensor_sessions.status = warming_up`).
/// Countdown uses [WarmupTrustedClock] (monotonic) + periodic server refresh
/// so changing the phone clock cannot skip warm-up.
class SensorWarmupScreen extends StatefulWidget {
  const SensorWarmupScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SensorWarmupScreen> createState() => _SensorWarmupScreenState();
}

class _SensorWarmupScreenState extends State<SensorWarmupScreen> {
  Timer? _localTick;
  Timer? _serverTick;
  bool _loggingOut = false;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    AxiosInstance.warmupNetworkLock = true;
    unawaited(WarmupTrustedClock.prime());
    unawaited(_refreshFromServer());
    // Local monotonic tick — finish only when trusted remaining hits zero.
    _localTick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      final ends = SensorSessionStore.warmupEndsAt(c.activeSensorSession);
      if (!WarmupTrustedClock.isStillWarming(endsAtUtcFallback: ends)) {
        unawaited(c.finishWarmupLocally());
      }
    });
    // Re-anchor from server UTC every minute while online.
    _serverTick = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_refreshFromServer());
    });
  }

  Future<void> _refreshFromServer() async {
    try {
      final session = await c.api.getSensorSession();
      if (!mounted || session == null) return;
      await c.applyEmbeddedSensorSession(session);
      // Live API — remainingSeconds: 0 is trusted (server UTC).
      await WarmupTrustedClock.anchorFromSession(
        session,
        accountId: c.userEmail.trim().toLowerCase(),
        fromServer: true,
      );
      // Absolute UTC from server: now ≈ warmupEndsAt − remainingSeconds.
      final ends = SensorSessionStore.warmupEndsAt(session);
      final serverRem =
          session['remainingSeconds'] ?? session['remaining_seconds'];
      if (ends != null && serverRem is num) {
        await TrustedWallClock.reanchorFromServerUtc(
          ends.subtract(Duration(seconds: serverRem.round())),
        );
      }
      final trustedRem = WarmupTrustedClock.remaining(
        endsAtUtcFallback: SensorSessionStore.warmupEndsAt(session),
      );
      if (trustedRem <= Duration.zero) {
        await c.finishWarmupLocally();
      }
    } catch (_) {
      // Offline — keep monotonic local countdown.
    }
  }

  @override
  void dispose() {
    _localTick?.cancel();
    _serverTick?.cancel();
    super.dispose();
  }

  DateTime? get _endAt {
    final trustedEnds = WarmupTrustedClock.endsAtUtc?.toLocal();
    if (trustedEnds != null) return trustedEnds;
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

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await c.logout();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Expanded(
                        child: Text(
                          'Sensor warm-up',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.darkPurple,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _loggingOut ? null : _logout,
                        icon: _loggingOut
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.logout, size: 18),
                        label: Text(_loggingOut ? 'Signing out…' : 'Log out'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.darkPurple,
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    awaiting
                        ? 'Warm-up time is done. Waiting for the sensor to confirm it is ready…'
                        : 'Your new sensor needs time to settle before live glucose is shown. Only account login/logout works until warm-up ends.',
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
                                  unawaited(c.finishWarmupLocally()),
                            )
                          : _AwaitingReadyCard(
                              sensorId: c.activeSensor?['sensorIdentifier']
                                      ?.toString() ??
                                  c.wear?.sensorSn ??
                                  c.wear?.deviceId,
                              onLogout: _loggingOut ? null : _logout,
                              loggingOut: _loggingOut,
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _loggingOut ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: Text(
                      _loggingOut ? 'Signing out…' : 'Log out of this account',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.darkPurple,
                      side: BorderSide(
                        color: AppColors.primaryBorder.withValues(alpha: 0.8),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      textStyle: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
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
  const _AwaitingReadyCard({
    this.sensorId,
    this.onLogout,
    this.loggingOut = false,
  });

  final String? sensorId;
  final VoidCallback? onLogout;
  final bool loggingOut;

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
                : 'Confirming sensor readiness…',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          if (onLogout != null) ...[
            const SizedBox(height: 20),
            TextButton(
              onPressed: loggingOut ? null : onLogout,
              child: Text(loggingOut ? 'Signing out…' : 'Log out instead'),
            ),
          ],
        ],
      ),
    );
  }
}
