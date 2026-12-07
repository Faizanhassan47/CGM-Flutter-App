import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/device_time.dart';
import '../../core/widgets/sensor_unpair_dialogs.dart';
import '../../state/app_controller.dart';

/// Lifecycle / protection state for permanent sensor removal.
enum SensorUnpairGate {
  /// No wear / session — normal setup allowed.
  notActivated,

  /// Warm-up window — still protected.
  warmingUp,

  /// Active within 14-day lifespan — multi-step confirmation required.
  activeProtected,

  /// Past expires_at — allow removal with confirmation.
  expired,

  /// Temporary BLE loss — never unpair; offer reconnect.
  temporaryDisconnect,

  /// Phone Bluetooth off — never unpair.
  bluetoothOff,
}

/// Formats remaining sensor life from activation/expiry timestamps.
class SensorLifeRemaining {
  const SensorLifeRemaining({
    required this.remaining,
    required this.startedAt,
    required this.expiresAt,
    required this.dayOfLife,
    required this.lifeDays,
  });

  final Duration remaining;
  final DateTime startedAt;
  final DateTime expiresAt;
  final int dayOfLife;
  final int lifeDays;

  bool get isExpired => !remaining.isNegative && remaining == Duration.zero
      ? !DateTime.now().isBefore(expiresAt)
      : remaining <= Duration.zero || !DateTime.now().isBefore(expiresAt);

  String get formatted {
    if (remaining <= Duration.zero) return 'Expired';
    final days = remaining.inDays;
    final hours = remaining.inHours.remainder(24);
    if (days <= 0) {
      final mins = remaining.inMinutes.remainder(60);
      if (hours <= 0) return '$mins minutes';
      return '$hours hours, $mins minutes';
    }
    return '$days days, $hours hours';
  }

  String get dayLabel => 'Day $dayOfLife of $lifeDays';
}

/// Protects single-pairing sensors from accidental permanent unpair.
///
/// Temporary disconnect / Bluetooth OFF / logout must never call
/// [AppController.permanentlyUnpairSensor].
class SensorUnpairGuard {
  SensorUnpairGuard._();
  static final SensorUnpairGuard instance = SensorUnpairGuard._();

  static const lifeDays = 14;

  SensorLifeRemaining? getSensorRemainingLife(AppController c) {
    final started = _startedAt(c);
    if (started == null) return null;
    final expires = _expiresAt(c, started);
    final now = DateTime.now();
    var left = expires.difference(now);
    if (left.isNegative) left = Duration.zero;
    final elapsed = now.difference(started);
    final day = (elapsed.inDays + 1).clamp(1, lifeDays);
    return SensorLifeRemaining(
      remaining: left,
      startedAt: started,
      expiresAt: expires,
      dayOfLife: day,
      lifeDays: lifeDays,
    );
  }

  DateTime? _startedAt(AppController c) {
    final fromSession = DeviceTime.parseApi(
      c.activeSensorSession?['activatedAt'] ??
          c.activeSensorSession?['activated_at'] ??
          c.activeSensorSession?['startedAt'],
    );
    if (fromSession != null) return fromSession;
    return c.sensorLifeStartedAt;
  }

  DateTime _expiresAt(AppController c, DateTime started) {
    final fromSession = DeviceTime.parseApi(
      c.activeSensorSession?['expiresAt'] ??
          c.activeSensorSession?['expires_at'],
    );
    if (fromSession != null) return fromSession;
    final fromSensor = DeviceTime.parseApi(
      c.activeSensor?['expiresAt'] ?? c.activeSensor?['ExpiresAt'],
    );
    if (fromSensor != null) return fromSensor;
    final wearExp = c.wear?.expiresAt;
    if (wearExp != null) return wearExp.toLocal();
    return started.add(const Duration(days: lifeDays));
  }

  SensorUnpairGate evaluate(AppController c) {
    if (!c.bluetoothAdapterOn) return SensorUnpairGate.bluetoothOff;

    final hasWear = c.wear != null || c.hasPairedSensor || c.activeDevice != null;
    if (!hasWear && c.activeSensorSession == null) {
      return SensorUnpairGate.notActivated;
    }

    final life = getSensorRemainingLife(c);
    final sessionStatus =
        '${c.activeSensorSession?['status'] ?? ''}'.toLowerCase();

    if (c.isSensorWarming || sessionStatus == 'warming_up') {
      return SensorUnpairGate.warmingUp;
    }

    if (life != null &&
        (life.remaining <= Duration.zero ||
            !DateTime.now().isBefore(life.expiresAt))) {
      return SensorUnpairGate.expired;
    }

    // Temporary disconnect while still paired — never treat as unpair.
    final conn = c.connection;
    if (conn == CgmConnectionState.disconnected ||
        conn == CgmConnectionState.reconnecting) {
      if (hasWear) return SensorUnpairGate.temporaryDisconnect;
    }

    return SensorUnpairGate.activeProtected;
  }

  bool get isPermanentRemovalBlocked {
    return false; // evaluated per-controller via [evaluate]
  }

  bool allowsPermanentRemovalFlow(SensorUnpairGate gate) {
    switch (gate) {
      case SensorUnpairGate.bluetoothOff:
      case SensorUnpairGate.temporaryDisconnect:
      case SensorUnpairGate.notActivated:
        return false;
      case SensorUnpairGate.warmingUp:
      case SensorUnpairGate.activeProtected:
      case SensorUnpairGate.expired:
        return true;
    }
  }

  /// Opens protection dialogs. Returns the email OTP when the user confirms
  /// on the UNPAIR screen (OTP is entered on that same dialog).
  ///
  /// Temporary disconnect / BT off never auto-unpair — this entry is only for
  /// intentional Advanced sensor removal (malfunction / replacement).
  Future<String?> requestSensorUnpair(
    BuildContext context,
    AppController controller,
  ) async {
    final gate = evaluate(controller);
    if (gate == SensorUnpairGate.notActivated) {
      await showSensorUnpairBlockedDialog(
        context,
        title: 'No active sensor',
        message: 'There is no paired sensor to remove.',
      );
      return null;
    }

    // BT off / temporary disconnect never auto-unpair elsewhere; Advanced
    // removal still allows intentional early removal after confirmations.

    final life = getSensorRemainingLife(controller);
    final sensorId = _sensorId(controller);
    final expired = gate == SensorUnpairGate.expired ||
        (life != null && life.remaining <= Duration.zero);

    final first = await showSensorUnpairWarningDialog(
      context,
      sensorId: sensorId,
      life: life,
      expired: expired,
    );
    if (first != true || !context.mounted) return null;

    return showSensorUnpairFinalConfirmDialog(
      context,
      sensorId: sensorId,
      life: life,
      onSendOtp: () => controller.api.requestSensorUnpairOtp(),
    );
  }

  String _sensorId(AppController c) {
    return c.activeDevice?['serialNumber']?.toString() ??
        c.activeSensorSession?['sensorId']?.toString() ??
        c.wear?.sensorSn ??
        c.wear?.transmitterSn ??
        c.wear?.deviceId ??
        c.activeSensor?['sensorIdentifier']?.toString() ??
        '—';
  }

  /// Activation disclaimer — phone Settings forget can brick single-pair sensors.
  Future<bool> showActivationDisclaimer(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
        title: const Text(
          'Important sensor usage information',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: AppTheme.textDark,
          ),
        ),
        content: const Text(
          'This sensor is designed for single pairing and up to 14 days of '
          'continuous glucose monitoring. Do not forget or unpair this sensor '
          'from your phone\'s Bluetooth settings. Doing so may permanently '
          'disable its ability to reconnect, even to this phone.',
          style: TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: AppTheme.textMuted,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryPurple,
              foregroundColor: Colors.white,
            ),
            child: const Text('I understand'),
          ),
        ],
      ),
    );
    return result == true;
  }
}
