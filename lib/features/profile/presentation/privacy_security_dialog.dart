import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../state/app_controller.dart';
import '../../../core/widgets/custom_text_field.dart';
import '../../../core/widgets/pill_button.dart';

class PrivacySecurityModal extends StatefulWidget {
  const PrivacySecurityModal({super.key, required this.controller});
  final AppController controller;

  static Future<void> show(BuildContext context, AppController controller) async {
    // Capture before the sheet — password change notifies the profile Listenable
    // and can unmount this context, which would skip the toast.
    final messenger = ScaffoldMessenger.of(context);
    final message = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => PrivacySecurityModal(controller: controller),
    );
    if (message == null || message.isEmpty) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 88),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  @override
  State<PrivacySecurityModal> createState() => _PrivacySecurityModalState();
}

class _PrivacySecurityModalState extends State<PrivacySecurityModal> {
  final currentPwController = TextEditingController();
  final newPwController = TextEditingController();
  final confirmPwController = TextEditingController();

  bool obscureCurrent = true;
  bool obscureNew = true;
  bool obscureConfirm = true;
  String? currentPasswordError;
  String? newPasswordError;
  String? confirmPasswordError;

  bool _changingPassword = false;
  bool _deletingAccount = false;
  String? _actionError;

  bool get requiresCurrentPassword => widget.controller.hasPassword;
  bool get _busy => _changingPassword || _deletingAccount;

  @override
  void initState() {
    super.initState();
    // Use cached "me" — do not hit GET /api/Profile from this dialog.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(widget.controller.hydrateMeFromLocal());
    });
  }

  @override
  void dispose() {
    currentPwController.dispose();
    newPwController.dispose();
    confirmPwController.dispose();
    super.dispose();
  }

  void _closeWithMessage(String message) {
    if (!mounted) return;
    Navigator.of(context).pop(message);
  }

  Future<void> _onChangePassword() async {
    if (_busy) return;

    final isSettingFirstPassword = !requiresCurrentPassword;
    final current = currentPwController.text;
    final next = newPwController.text;
    final confirm = confirmPwController.text;

    final currentError = requiresCurrentPassword && current.isEmpty
        ? 'Enter your current password.'
        : null;
    final newError = next.isEmpty
        ? 'Enter a new password.'
        : next.length < 8
            ? 'Password must contain at least 8 characters.'
            : null;
    final confirmError = confirm.isEmpty
        ? 'Confirm your new password.'
        : next != confirm
            ? 'Passwords do not match.'
            : null;

    setState(() {
      currentPasswordError = currentError;
      newPasswordError = newError;
      confirmPasswordError = confirmError;
      _actionError = null;
    });

    if (currentError != null || newError != null || confirmError != null) {
      return;
    }

    setState(() => _changingPassword = true);
    try {
      await widget.controller.changePassword(
        requiresCurrentPassword ? current : null,
        next,
      );
      _closeWithMessage(
        isSettingFirstPassword
            ? 'Password set successfully!'
            : 'Password changed successfully!',
      );
    } catch (e) {
      if (!mounted) return;
      final message = widget.controller.error?.trim().isNotEmpty == true
          ? widget.controller.error!
          : e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      setState(() {
        _changingPassword = false;
        if (requiresCurrentPassword &&
            message.toLowerCase().contains('current password')) {
          currentPasswordError = message;
          _actionError = null;
        } else if (message.toLowerCase().contains('at least 8') ||
            message.toLowerCase().contains('8–128') ||
            message.toLowerCase().contains('8-128')) {
          newPasswordError = message;
          _actionError = null;
        } else {
          // Keep errors inside this sheet — ScaffoldMessenger snackbars land
          // on the Profile scaffold behind the modal.
          _actionError = message;
        }
      });
    }
  }

  Future<void> _onDeleteAccount() async {
    if (_busy) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Account?'),
        content: const Text(
          'Your account will be deleted and active sensors will stop. This signs you out. You can register again later with the same email if needed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.dangerRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.surface),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _deletingAccount = true);
    try {
      await widget.controller.deleteAccount();
      _closeWithMessage('Your account has been deleted.');
    } catch (e) {
      if (!mounted) return;
      final message = widget.controller.error?.trim().isNotEmpty == true
          ? widget.controller.error!
          : 'Delete failed: $e';
      setState(() {
        _deletingAccount = false;
        _actionError = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final requiresCurrent = widget.controller.hasPassword;
        // Bottom sheets zero out MediaQuery.padding — use viewPadding for
        // the phone nav/gesture bar, plus viewInsets for the keyboard.
        final bottomInset = MediaQuery.viewPaddingOf(context).bottom +
            MediaQuery.viewInsetsOf(context).bottom;
        return Padding(
          padding: EdgeInsets.only(
            left: 24,
            right: 24,
            top: 24,
            bottom: bottomInset + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Privacy & Security',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.darkPurple,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          requiresCurrent
                              ? 'Change your password or manage your\naccount.'
                              : 'Set a password or manage your\naccount.',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        color: AppTheme.darkPurple,
                        size: 24,
                      ),
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                if (_actionError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.dangerRed.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.dangerRed.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _actionError!,
                      style: const TextStyle(
                        color: AppTheme.dangerRed,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                Container(
                  padding: AppInsets.all20,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadii.r22,
                    border: Border.all(
                      color: AppPalette.hexFFEFEBF6,
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        requiresCurrent ? 'Change password' : 'Set password',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.darkPurple,
                        ),
                      ),
                      const SizedBox(height: 18),

                      if (requiresCurrent) ...[
                        CustomUnderlineField(
                          controller: currentPwController,
                          label: 'Current password',
                          hintText: 'Enter current password',
                          obscureText: obscureCurrent,
                          errorText: currentPasswordError,
                          onChanged: (_) {
                            if (currentPasswordError != null) {
                              setState(() => currentPasswordError = null);
                            }
                          },
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscureCurrent
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: AppTheme.primaryPurple,
                              size: 20,
                            ),
                            onPressed: () => setState(
                              () => obscureCurrent = !obscureCurrent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],

                      CustomUnderlineField(
                        controller: newPwController,
                        label: 'New password',
                        hintText: 'At least 8 characters',
                        obscureText: obscureNew,
                        errorText: newPasswordError,
                        onChanged: (_) {
                          if (newPasswordError != null ||
                              confirmPasswordError != null) {
                            setState(() {
                              newPasswordError = null;
                              confirmPasswordError = null;
                            });
                          }
                        },
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureNew
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: AppTheme.primaryPurple,
                            size: 20,
                          ),
                          onPressed: () =>
                              setState(() => obscureNew = !obscureNew),
                        ),
                      ),
                      const SizedBox(height: 18),

                      CustomUnderlineField(
                        controller: confirmPwController,
                        label: 'Confirm new password',
                        hintText: 'Enter new password again',
                        obscureText: obscureConfirm,
                        errorText: confirmPasswordError,
                        onChanged: (_) {
                          if (confirmPasswordError != null) {
                            setState(() => confirmPasswordError = null);
                          }
                        },
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureConfirm
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: AppTheme.primaryPurple,
                            size: 20,
                          ),
                          onPressed: () => setState(
                            () => obscureConfirm = !obscureConfirm,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      PillButton(
                        text: requiresCurrent
                            ? 'Change Password'
                            : 'Set Password',
                        loading: _changingPassword,
                        onPressed: _onChangePassword,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                Container(
                  padding: AppInsets.all20,
                  decoration: BoxDecoration(
                    color: AppPalette.hexFFFFF1F2,
                    borderRadius: AppRadii.r22,
                    border: Border.all(
                      color: AppPalette.hexFFFFE4E6,
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Delete account',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppPalette.hexFFE11D48,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Permanently delete your account and sign out. You can register again later with the same email if needed.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textMuted,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 18),

                      PillButton(
                        variant: PillButtonVariant.danger,
                        text: 'Delete Account',
                        loading: _deletingAccount,
                        onPressed: _onDeleteAccount,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    );
  }
}
