import 'package:flutter/material.dart';

import '../widgets/bluetooth_interrupted_dialog.dart';

/// App-wide navigation helpers for error recovery (unavailable screens)
/// and global overlays (Bluetooth interruption dialog).
class AppNavigation {
  AppNavigation._();

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  /// Registered by [MainShell] to switch the bottom tab (0 = Home).
  static void Function(int tabIndex)? goToMainTab;

  static bool _bluetoothDialogVisible = false;

  /// True while the global Bluetooth interruption dialog is on screen.
  static bool get isBluetoothInterruptedDialogVisible =>
      _bluetoothDialogVisible;

  /// Pop any pushed routes, then open the Home tab.
  static void goHome() {
    final nav = navigatorKey.currentState;
    if (nav != null) {
      nav.popUntil((route) => route.isFirst);
    }
    goToMainTab?.call(0);
  }

  /// Context for root overlays / dialogs (null when navigator is not ready).
  static BuildContext? get overlayContext {
    final nav = navigatorKey.currentState;
    if (nav == null) return null;
    return nav.overlay?.context ?? nav.context;
  }

  /// Show the global Bluetooth-off dialog. No-ops if navigator missing or
  /// the dialog is already visible. Returns when the dialog is dismissed.
  static Future<void> showBluetoothInterruptedDialog({
    required Future<bool> Function() onEnableBluetooth,
    required VoidCallback onContinueWithoutMonitoring,
  }) async {
    if (_bluetoothDialogVisible) return;
    final ctx = overlayContext;
    if (ctx == null || !ctx.mounted) return;

    _bluetoothDialogVisible = true;
    try {
      await showDialog<void>(
        context: ctx,
        barrierDismissible: false,
        useRootNavigator: true,
        routeSettings: const RouteSettings(name: bluetoothInterruptedRouteName),
        builder: (dialogContext) => BluetoothInterruptedDialog(
          onEnableBluetooth: onEnableBluetooth,
          onContinueWithoutMonitoring: () {
            onContinueWithoutMonitoring();
            if (dialogContext.mounted) {
              Navigator.of(dialogContext, rootNavigator: true).pop();
            }
          },
        ),
      );
    } catch (e, stack) {
      debugPrint('[AppNavigation] BT dialog failed: $e\n$stack');
    } finally {
      _bluetoothDialogVisible = false;
    }
  }

  /// Dismiss the Bluetooth interruption dialog if it is showing.
  static void dismissBluetoothInterruptedDialog() {
    if (!_bluetoothDialogVisible) return;
    final nav = navigatorKey.currentState;
    if (nav == null) {
      _bluetoothDialogVisible = false;
      return;
    }
    try {
      // Pop while the top route is our dialog; stop at anything else.
      nav.popUntil((route) {
        if (route.settings.name == bluetoothInterruptedRouteName) {
          return false;
        }
        return true;
      });
    } catch (e) {
      debugPrint('[AppNavigation] dismiss BT dialog: $e');
    } finally {
      _bluetoothDialogVisible = false;
    }
  }
}
