import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Route name used to detect / dismiss the global BT-off dialog.
const String bluetoothInterruptedRouteName = 'bluetooth_interrupted_dialog';

/// Foreground warning when phone Bluetooth is off during CGM monitoring.
class BluetoothInterruptedDialog extends StatefulWidget {
  const BluetoothInterruptedDialog({
    super.key,
    required this.onEnableBluetooth,
    required this.onContinueWithoutMonitoring,
  });

  /// Platform Bluetooth enable (Android turnOn / iOS best-effort).
  final Future<bool> Function() onEnableBluetooth;
  final VoidCallback onContinueWithoutMonitoring;

  @override
  State<BluetoothInterruptedDialog> createState() =>
      _BluetoothInterruptedDialogState();
}

class _BluetoothInterruptedDialogState
    extends State<BluetoothInterruptedDialog> {
  bool _enabling = false;

  Future<void> _onEnable() async {
    if (_enabling) return;
    setState(() => _enabling = true);
    try {
      await widget.onEnableBluetooth();
      // Dialog stays open until the Connection Guard sees adapter ON and
      // dismisses it — keeps the warning visible if the user cancels the OS
      // prompt.
    } catch (_) {
      // Never crash from a failed enable request.
    } finally {
      if (mounted) setState(() => _enabling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
        contentPadding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.danger.withValues(alpha: 0.12),
              ),
              child: const Icon(
                Icons.bluetooth_disabled_rounded,
                color: AppColors.danger,
                size: 40,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Bluetooth Disabled',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Your CGM sensor has lost its connection. Continuous glucose '
              'monitoring is currently interrupted.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppPalette.hexFFFEF3C7,
                borderRadius: AppRadii.r12,
                border: Border.all(color: AppPalette.hexFFF59E0B),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: AppPalette.hexFFD97706,
                    size: 20,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live glucose readings and high/low glucose alerts may '
                      'be unavailable.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: AppPalette.hexFF92400E,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _enabling ? null : _onEnable,
                icon: _enabling
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.bluetooth_rounded, size: 20),
                label: Text(
                  _enabling ? 'Enabling…' : 'Enable Bluetooth',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryPurple,
                  foregroundColor: AppColors.surface,
                  disabledBackgroundColor:
                      AppTheme.primaryPurple.withValues(alpha: 0.55),
                  shape: RoundedRectangleBorder(borderRadius: AppRadii.r28),
                  elevation: 0,
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: TextButton(
                onPressed: _enabling
                    ? null
                    : widget.onContinueWithoutMonitoring,
                child: const Text(
                  'Continue without monitoring',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: AppTheme.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
