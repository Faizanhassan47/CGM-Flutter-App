import 'dart:async';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/utils/app_log.dart';
import '../../core/utils/app_navigation.dart';
import '../notifications/notification_service.dart';

/// Notification action: request the OS to turn Bluetooth back on.
const String bluetoothEnableAction = 'enable_bluetooth';

/// Payload for the local "Glucose monitoring interrupted" alert.
const String bluetoothDisabledPayload = 'bluetooth:disabled';

/// Continuously watches phone Bluetooth ON/OFF (even off the Home tab) and:
/// - shows a **global foreground dialog** when BT is disabled during monitoring
/// - shows a **sticky local** interruption notification until BT is ON again
/// - requests BT enable from the dialog / notification action
/// - asks the host to reconnect the sensor + flush queued readings when BT returns
///
/// Does **not** clear sensor sessions or the 2h warm-up clock.
class BluetoothConnectionGuard {
  BluetoothConnectionGuard._();
  static final BluetoothConnectionGuard instance = BluetoothConnectionGuard._();

  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  Timer? _pollTimer;
  bool _started = false;
  bool _bluetoothOn = true;
  bool _monitoringInterrupted = false;
  bool _notifiedOff = false;
  bool _notifyInFlight = false;
  bool _dialogInFlight = false;
  /// App UI visible — never show Flutter dialogs while backgrounded.
  bool _appInForeground = true;

  /// Host provides: is a CGM session expected to be monitored right now?
  bool Function()? shouldMonitor;

  /// Host reconnects BLE collection + restores live path (session/warmup untouched).
  Future<void> Function()? onBluetoothRestored;

  /// Optional telemetry bump for UI ("Reconnecting" / last reading).
  void Function(bool bluetoothOn)? onAdapterChanged;

  bool get isBluetoothOn => _bluetoothOn;
  bool get isMonitoringInterrupted => _monitoringInterrupted;
  bool get isStarted => _started;
  bool get isAppInForeground => _appInForeground;

  /// Update from [WidgetsBindingObserver] — resume / pause / hidden.
  void setAppForeground(bool foreground) {
    final was = _appInForeground;
    _appInForeground = foreground;
    appLog('[BtGuard] appForeground=$foreground (was=$was)');
    if (foreground && !was) {
      unawaited(_onBecameForeground());
    } else if (!foreground && was && !_bluetoothOn) {
      unawaited(_presentStickyNotification());
    }
  }

  Future<void> _onBecameForeground() async {
    try {
      await CgmSdk.syncBluetoothAdapterState();
    } catch (_) {}
    final on = _readAdapterOn();
    if (on != _bluetoothOn) {
      await _onAdapterChanged(on);
      return;
    }
    if (!on) {
      await _handleBluetoothOff();
    }
  }

  Future<void> start() async {
    await _adapterSub?.cancel();
    _pollTimer?.cancel();
    _started = true;

    _bluetoothOn = _readAdapterOn();
    appLog('[BtGuard] start adapterOn=$_bluetoothOn');

    _adapterSub = FlutterBluePlus.adapterState.listen(
      (state) {
        appLog('[BtGuard] adapterState=${state.name}');
        if (state == BluetoothAdapterState.on) {
          unawaited(_onAdapterChanged(true));
        } else if (state == BluetoothAdapterState.off ||
            state == BluetoothAdapterState.turningOff) {
          unawaited(_onAdapterChanged(false));
        }
      },
      onError: (Object e) {
        appLog('[BtGuard] adapter stream error: $e');
      },
    );

    // Backup poll — OEM drops + re-show dialog if it was dismissed while BT off.
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final on = _readAdapterOn();
      if (on != _bluetoothOn) {
        appLog('[BtGuard] poll detected adapterOn=$on');
        unawaited(_onAdapterChanged(on));
        return;
      }
      if (!on && (shouldMonitor?.call() ?? false)) {
        if (_appInForeground &&
            !AppNavigation.isBluetoothInterruptedDialogVisible &&
            !_dialogInFlight) {
          unawaited(_presentForegroundDialog());
        }
        if (!_notifiedOff && !_notifyInFlight) {
          unawaited(_presentStickyNotification());
        }
      }
    });

    if (!_bluetoothOn) {
      await _handleBluetoothOff();
    }
  }

  bool _readAdapterOn() {
    try {
      final now = FlutterBluePlus.adapterStateNow;
      if (now == BluetoothAdapterState.off ||
          now == BluetoothAdapterState.turningOff) {
        return false;
      }
      if (now == BluetoothAdapterState.on) return true;
      return CgmSdk.isBluetoothAdapterOn;
    } catch (_) {
      return CgmSdk.isBluetoothAdapterOn;
    }
  }

  Future<void> stop() async {
    await _adapterSub?.cancel();
    _adapterSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _started = false;
    AppNavigation.dismissBluetoothInterruptedDialog();
  }

  /// Call on app resume — iOS/OEM may miss shade toggles while suspended.
  Future<void> syncOnResume() async {
    _appInForeground = true;
    if (!_started) await start();
    try {
      await CgmSdk.syncBluetoothAdapterState();
    } catch (_) {}
    final on = _readAdapterOn();
    appLog('[BtGuard] syncOnResume adapterOn=$on was=$_bluetoothOn');
    if (on != _bluetoothOn) {
      await _onAdapterChanged(on);
    } else if (on && _monitoringInterrupted) {
      await _handleBluetoothOn();
    } else if (!on) {
      await _handleBluetoothOff();
    }
  }

  Future<void> _onAdapterChanged(bool on) async {
    final changed = _bluetoothOn != on;
    _bluetoothOn = on;
    if (changed) onAdapterChanged?.call(on);
    if (on) {
      await _handleBluetoothOn();
    } else {
      await _handleBluetoothOff();
    }
  }

  Future<void> _handleBluetoothOff() async {
    _monitoringInterrupted = true;
    final watch = shouldMonitor?.call() ?? false;
    if (!watch) {
      appLog(
        '[BtGuard] BT off — skip alert (shouldMonitor=false). '
        'Still marked interrupted.',
      );
      return;
    }

    // Sticky notification until BT is back on (foreground or background).
    await _presentStickyNotification();
    if (_appInForeground) {
      await _presentForegroundDialog();
    }
  }

  Future<void> _presentForegroundDialog() async {
    if (!_appInForeground) return;
    if (_dialogInFlight ||
        AppNavigation.isBluetoothInterruptedDialogVisible) {
      appLog('[BtGuard] BT off — dialog already visible/in-flight');
      return;
    }

    await Future<void>.delayed(Duration.zero);
    if (!_appInForeground || _bluetoothOn) return;
    if (!(shouldMonitor?.call() ?? false)) return;

    _dialogInFlight = true;
    appLog('[BtGuard] BT off — showing foreground interruption dialog');
    try {
      await AppNavigation.showBluetoothInterruptedDialog(
        onEnableBluetooth: requestEnableBluetooth,
      );
    } catch (e, stack) {
      appLog('[BtGuard] dialog failed: $e\n$stack');
    } finally {
      _dialogInFlight = false;
    }

    // If still off after dialog closed (should only happen via guard dismiss),
    // poll will re-show; also try once immediately when still foreground.
    if (!_bluetoothOn &&
        _appInForeground &&
        (shouldMonitor?.call() ?? false) &&
        !AppNavigation.isBluetoothInterruptedDialogVisible) {
      unawaited(Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (!_bluetoothOn && _appInForeground) {
          unawaited(_presentForegroundDialog());
        }
      }));
    }
  }

  Future<void> _presentStickyNotification() async {
    if (_notifiedOff || _notifyInFlight) {
      appLog('[BtGuard] BT off — notify already shown/in-flight');
      return;
    }
    if (!(shouldMonitor?.call() ?? false)) return;

    _notifyInFlight = true;
    _notifiedOff = true;
    appLog('[BtGuard] BT off — showing sticky interruption notification');
    try {
      await NotificationService.instance.showBluetoothInterruptedNotification();
      appLog('[BtGuard] interruption notification posted');
    } catch (e, stack) {
      _notifiedOff = false;
      appLog('[BtGuard] notification failed: $e\n$stack');
    } finally {
      _notifyInFlight = false;
    }
  }

  Future<void> _handleBluetoothOn() async {
    final wasInterrupted = _monitoringInterrupted || _notifiedOff;
    _monitoringInterrupted = false;
    _notifiedOff = false;

    AppNavigation.dismissBluetoothInterruptedDialog();

    try {
      await NotificationService.instance.cancelBluetoothInterruptedNotification();
    } catch (_) {}
    if (!wasInterrupted && !(shouldMonitor?.call() ?? false)) return;

    appLog('[BtGuard] BT on — reconnect + resume monitoring');
    final restore = onBluetoothRestored;
    if (restore != null) {
      try {
        await restore();
      } catch (e) {
        appLog('[BtGuard] restore failed: $e');
      }
    }
  }

  /// Prompt the OS to enable Bluetooth (Android). iOS is limited by the system.
  static Future<bool> requestEnableBluetooth() async {
    try {
      await FlutterBluePlus.turnOn();
      return true;
    } catch (e) {
      appLog('[BtGuard] turnOn failed: $e');
      return false;
    }
  }
}

/// Handles "Enable Bluetooth" from the local interruption notification.
@pragma('vm:entry-point')
Future<void> handleBluetoothNotificationAction(
  NotificationResponse response,
) async {
  final action = response.actionId ?? '';
  final payload = (response.payload ?? '').toLowerCase();
  final isBt =
      action == bluetoothEnableAction ||
      payload == bluetoothDisabledPayload ||
      payload.contains('bluetooth');
  if (!isBt) return;
  appLog('[BtGuard] notification action=$action payload=$payload');
  await BluetoothConnectionGuard.requestEnableBluetooth();
}
