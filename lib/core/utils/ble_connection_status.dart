import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shared Connected / Reconnecting / Disconnected labels for Home, Profile,
/// and Sensor Management so pair-list status never collapses soft reconnect
/// into a hard "Disconnected".
enum BleLinkUiKind { connected, reconnecting, disconnected }

class BleConnectionStatus {
  const BleConnectionStatus({
    required this.kind,
    required this.label,
    required this.icon,
    required this.color,
  });

  final BleLinkUiKind kind;
  final String label;
  final IconData icon;
  final Color color;

  bool get isLive => kind == BleLinkUiKind.connected;
  bool get isSoftLink =>
      kind == BleLinkUiKind.connected || kind == BleLinkUiKind.reconnecting;

  /// Derive UI status from the host [connection] value.
  /// Callers must set `reconnecting` during reopen/background restore so this
  /// does not treat a settled disconnect as forever-reconnecting.
  static BleConnectionStatus from({
    required CgmConnectionState connection,
    required bool hasPairedSensor,
  }) {
    if (connection == CgmConnectionState.connected) {
      return const BleConnectionStatus(
        kind: BleLinkUiKind.connected,
        label: 'Connected',
        icon: Icons.bluetooth_connected_rounded,
        color: AppColors.success,
      );
    }
    if (connection == CgmConnectionState.reconnecting ||
        connection == CgmConnectionState.connecting ||
        (hasPairedSensor && connection == CgmConnectionState.scanning)) {
      return const BleConnectionStatus(
        kind: BleLinkUiKind.reconnecting,
        label: 'Reconnecting…',
        icon: Icons.bluetooth_searching_rounded,
        color: AppTheme.primaryPurple,
      );
    }
    return const BleConnectionStatus(
      kind: BleLinkUiKind.disconnected,
      label: 'Disconnected',
      icon: Icons.bluetooth_disabled_rounded,
      color: AppColors.danger,
    );
  }

  /// Home-specific labels (Bluetooth off / live / waiting).
  /// [hasFreshLive] must be true for "Connected · live" — a GATT link alone
  /// can sit idle with a stale last reading.
  static BleConnectionStatus forHome({
    required bool bluetoothOn,
    required bool showDisconnectError,
    required bool isBleLive,
    required BleConnectionStatus base,
    required bool hasReading,
    bool hasFreshLive = true,
  }) {
    if (!bluetoothOn) {
      return const BleConnectionStatus(
        kind: BleLinkUiKind.disconnected,
        label: 'Bluetooth off',
        icon: Icons.bluetooth_disabled_rounded,
        color: AppColors.danger,
      );
    }
    if (showDisconnectError) {
      return const BleConnectionStatus(
        kind: BleLinkUiKind.disconnected,
        label: 'Not connected',
        icon: Icons.bluetooth_disabled_rounded,
        color: AppColors.danger,
      );
    }
    if (isBleLive && hasFreshLive) {
      return BleConnectionStatus(
        kind: BleLinkUiKind.connected,
        label: hasReading ? 'Connected · live' : 'Connected · waiting',
        icon: Icons.bluetooth_connected_rounded,
        color: AppColors.success,
      );
    }
    if (isBleLive && !hasFreshLive) {
      return const BleConnectionStatus(
        kind: BleLinkUiKind.reconnecting,
        label: 'Connected · no new reading',
        icon: Icons.bluetooth_searching_rounded,
        color: AppTheme.primaryPurple,
      );
    }
    return base;
  }
}
