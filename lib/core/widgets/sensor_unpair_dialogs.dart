import 'package:flutter/material.dart';

import '../../services/sensor_unpair_guard.dart';
import '../theme/app_theme.dart';

Future<void> showSensorUnpairBlockedDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      content: Text(
        message,
        style: const TextStyle(
          fontSize: 13.5,
          height: 1.4,
          color: AppTheme.textMuted,
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryPurple,
            foregroundColor: Colors.white,
          ),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// First confirmation — permanent unpairing warning.
Future<bool?> showSensorUnpairWarningDialog(
  BuildContext context, {
  required String sensorId,
  required SensorLifeRemaining? life,
  required bool expired,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      final remainingLabel = life?.formatted ?? '—';
      final dayLabel = life?.dayLabel ?? '';
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
        contentPadding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: AppColors.danger,
                size: 48,
              ),
              const SizedBox(height: 12),
              Text(
                expired
                    ? 'Remove expired sensor?'
                    : 'Do not unpair your sensor',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textDark,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                expired
                    ? 'This sensor has reached the end of its 14-day lifespan. '
                        'You can remove it to pair a replacement.'
                    : 'Your sensor is still active and has not reached the end '
                        'of its 14-day lifespan.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: AppTheme.textMuted,
                ),
              ),
              if (!expired) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: AppRadii.r12,
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Remaining sensor lifespan',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        remainingLabel,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryPurple,
                        ),
                      ),
                      if (dayLabel.isNotEmpty)
                        Text(
                          dayLabel,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'This action is irreversible.',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.danger,
                ),
              ),
              const SizedBox(height: 8),
              _bullet('This sensor cannot be paired again.'),
              _bullet('Remaining sensor lifespan will be lost.'),
              _bullet('Live glucose monitoring and alerts will stop.'),
              _bullet('A replacement sensor will be required.'),
              const SizedBox(height: 8),
              Text(
                'Sensor ID: $sensorId',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(ctx, false),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryPurple,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: AppRadii.r28),
              ),
              child: const Text('Keep sensor connected'),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              expired
                  ? 'Continue to removal'
                  : 'Continue to permanent removal',
              style: TextStyle(
                color: AppColors.danger.withValues(alpha: 0.9),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Second confirmation — checkboxes + type UNPAIR + email OTP (one screen).
/// Returns the 6-digit email code, or null if cancelled.
Future<String?> showSensorUnpairFinalConfirmDialog(
  BuildContext context, {
  required String sensorId,
  required SensorLifeRemaining? life,
  required Future<Map<String, dynamic>> Function() onSendOtp,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _FinalUnpairConfirm(
      sensorId: sensorId,
      life: life,
      onSendOtp: onSendOtp,
    ),
  );
}

class _FinalUnpairConfirm extends StatefulWidget {
  const _FinalUnpairConfirm({
    required this.sensorId,
    required this.life,
    required this.onSendOtp,
  });

  final String sensorId;
  final SensorLifeRemaining? life;
  final Future<Map<String, dynamic>> Function() onSendOtp;

  @override
  State<_FinalUnpairConfirm> createState() => _FinalUnpairConfirmState();
}

class _FinalUnpairConfirmState extends State<_FinalUnpairConfirm> {
  bool _ackRepair = false;
  bool _ackLife = false;
  bool _ackMonitor = false;
  bool _ackReplace = false;
  final _phrase = TextEditingController();
  final _code = TextEditingController();
  bool _sendingOtp = true;
  String? _emailHint;
  String? _otpError;

  bool get _ready =>
      _ackRepair &&
      _ackLife &&
      _ackMonitor &&
      _ackReplace &&
      _phrase.text.trim().toUpperCase() == 'UNPAIR' &&
      RegExp(r'^\d{6}$').hasMatch(_code.text.trim()) &&
      !_sendingOtp;

  @override
  void initState() {
    super.initState();
    _sendOtp();
  }

  Future<void> _sendOtp() async {
    setState(() {
      _sendingOtp = true;
      _otpError = null;
    });
    try {
      final res = await widget.onSendOtp();
      if (!mounted) return;
      setState(() {
        _emailHint = res['emailHint']?.toString();
        _sendingOtp = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _otpError = '$e';
        _sendingOtp = false;
      });
    }
  }

  @override
  void dispose() {
    _phrase.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lifeLabel = widget.life?.formatted ?? 'remaining lifespan';
    final hint = _emailHint?.trim();
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: AppRadii.r20),
      title: const Text(
        'Permanent sensor removal',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Sensor ID: ${widget.sensorId}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            _check(
              value: _ackRepair,
              label: 'I understand that this sensor cannot be paired again.',
              onChanged: (v) => setState(() => _ackRepair = v ?? false),
            ),
            _check(
              value: _ackLife,
              label:
                  'I understand that the remaining $lifeLabel will be lost.',
              onChanged: (v) => setState(() => _ackLife = v ?? false),
            ),
            _check(
              value: _ackMonitor,
              label:
                  'I understand that live glucose monitoring and alerts will stop.',
              onChanged: (v) => setState(() => _ackMonitor = v ?? false),
            ),
            _check(
              value: _ackReplace,
              label: 'I understand that I will need a replacement sensor.',
              onChanged: (v) => setState(() => _ackReplace = v ?? false),
            ),
            const SizedBox(height: 12),
            const Text(
              'Type UNPAIR to confirm',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phrase,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'UNPAIR',
                border: OutlineInputBorder(borderRadius: AppRadii.r12),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Email verification code',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _sendingOtp
                  ? 'Sending a 6-digit code to your email…'
                  : hint != null && hint.isNotEmpty
                      ? 'Enter the 6-digit code sent to $hint.'
                      : 'Enter the 6-digit code from your email.',
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: AppTheme.textMuted,
              ),
            ),
            if (_otpError != null) ...[
              const SizedBox(height: 6),
              Text(
                _otpError!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.danger,
                ),
              ),
              TextButton(
                onPressed: _sendingOtp ? null : _sendOtp,
                child: const Text('Resend code'),
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              enabled: !_sendingOtp,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                counterText: '',
                hintText: '6-digit code',
                border: OutlineInputBorder(borderRadius: AppRadii.r12),
              ),
            ),
            if (!_sendingOtp && _otpError == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _sendOtp,
                  child: const Text('Resend code'),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel removal'),
        ),
        ElevatedButton(
          onPressed: _ready
              ? () => Navigator.pop(context, _code.text.trim())
              : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppColors.danger.withValues(alpha: 0.35),
          ),
          child: const Text('Permanently unpair sensor'),
        ),
      ],
    );
  }

  Widget _check({
    required bool value,
    required String label,
    required ValueChanged<bool?> onChanged,
  }) {
    return CheckboxListTile(
      value: value,
      onChanged: onChanged,
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(label, style: const TextStyle(fontSize: 12.5, height: 1.3)),
    );
  }
}

Widget _bullet(String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('•  ', style: TextStyle(fontWeight: FontWeight.w700)),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, height: 1.35),
          ),
        ),
      ],
    ),
  );
}
