import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../../core/theme/app_theme.dart';
import '../../../services/api_service.dart';
import '../data/google_auth_service.dart';
import '../../../state/app_controller.dart';
import '../../../core/widgets/brand_header.dart';
import '../../../core/widgets/custom_text_field.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/pill_button.dart';
import 'signup_screen.dart';
import 'forgot_password_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool obscurePassword = true;
  bool signingIn = false;
  String? validationError;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> _onSignIn() async {
    final email = emailController.text.trim();
    final password = passwordController.text;

    if (email.isEmpty) {
      setState(() => validationError = 'Please enter your email address.');
      return;
    }
    if (password.isEmpty) {
      setState(() => validationError = 'Please enter your password.');
      return;
    }

    setState(() {
      validationError = null;
      signingIn = true;
    });
    widget.controller.clearError();
    try {
      await widget.controller.login(email, password);
      // Unverified accounts are routed to EmailVerificationScreen via root.
    } catch (_) {
      if (!mounted) return;
      if (widget.controller.needsEmailVerification) return;
      setState(() {
        validationError =
            widget.controller.error ?? 'Login failed. Check email and password.';
      });
    } finally {
      if (mounted) setState(() => signingIn = false);
    }
  }

  /// Google Play Services needs real internet; USB adb reverse only covers our API.
  static Future<bool> _googleReachable() async {
    try {
      final result = await InternetAddress.lookup('accounts.google.com')
          .timeout(const Duration(seconds: 2));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _onGoogleSignIn() async {
    setState(() {
      validationError = null;
      signingIn = true;
    });
    try {
      if (!await _googleReachable()) {
        setState(() {
          validationError =
              'Google sign-in needs phone Wi‑Fi or mobile data. '
              'Turn on network, or use email login (local API works over USB).';
        });
        return;
      }
      final account = await GoogleAuthService.signIn();
      if (account == null) {
        // Hub closed with no account — usually cancel, or Play Services failed quietly.
        if (!await _googleReachable()) {
          setState(() {
            validationError =
                'Google sign-in needs phone Wi‑Fi or mobile data. '
                'Or use email login.';
          });
        }
        return;
      }
      final auth = await account.authentication;
      final idToken = auth.idToken;
      if (idToken == null || idToken.isEmpty) {
        setState(() {
          validationError =
              'Google did not return an ID token. Check GOOGLE_SERVER_CLIENT_ID '
              '(Web client) in .env, or sign in with email.';
        });
        return;
      }
      await widget.controller.googleLogin(
        idToken: idToken,
        fullName: account.displayName,
        email: account.email,
        photoUrl: account.photoUrl,
      );
    } on ApiException catch (e) {
      setState(() {
        validationError = e.statusCode == 503 || e.isQueueBusy
            ? 'Server is waking up. Tap Google again in a moment.'
            : (e.message.isNotEmpty
                ? e.message
                : 'Google sign-in failed. Try again, or sign in with email.');
      });
    } catch (e, stack) {
      debugPrint('[Login] Google sign-in failed: $e');
      debugPrintStack(stackTrace: stack);
      setState(() => validationError = _googleSignInErrorMessage(e));
    } finally {
      if (mounted) setState(() => signingIn = false);
    }
  }

  static String _googleSignInErrorMessage(Object e) {
    final raw = e.toString();
    final lower = raw.toLowerCase();
    if (raw.contains('ApiException: 10') ||
        lower.contains('developer_error') ||
        lower.contains('statuscode=10')) {
      return 'Google sign-in is not set up for this debug install. '
          'Add the Android debug SHA-1 in Firebase, or sign in with email.';
    }
    if (raw.contains('ApiException: 7') || lower.contains('network_error')) {
      return 'Network error during Google sign-in. Check connection, or use email.';
    }
    if (raw.contains('ApiException: 12500') ||
        lower.contains('sign_in_failed')) {
      return 'Google sign-in failed on this device. Try email login, or update Google Play services.';
    }
    if (lower.contains('google_server_client_id') ||
        lower.contains('not configured')) {
      return 'Google client ID is missing. Use email login, or fix .env GOOGLE_SERVER_CLIENT_ID.';
    }
    return 'Google sign-in failed. Try again, or sign in with email.';
  }

  @override
  Widget build(BuildContext context) {
    // Prefer local validation; ignore SDK/sensor noise on the auth screen.
    final raw = widget.controller.error;
    final lower = raw?.toLowerCase() ?? '';
    final isSensorNoise = lower.contains('sdk') ||
        lower.contains('sensor monitoring') ||
        lower.contains('cgm');
    final errorMessage =
        validationError ?? (isSensorNoise ? null : raw);

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  const BrandHeader(),
                  const SizedBox(height: 38),

                  // Welcome back!
                  Row(
                    children: const [
                      Text(
                        'Welcome back!',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.darkPurple,
                        ),
                      ),
                      SizedBox(width: 8),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Sign in to continue to your dashboard.',
                    style: TextStyle(
                      fontSize: 14,
                      color: AppTheme.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Error banner matching screenshot
                  if (errorMessage != null && errorMessage.isNotEmpty)
                    ErrorBanner(
                      errorMessage,
                      onClose: () {
                        setState(() => validationError = null);
                        widget.controller.clearError();
                      },
                    ),

                  const SizedBox(height: 8),
                  CustomUnderlineField(
                    controller: emailController,
                    label: 'Email',
                    hintText: 'you@example.com',
                    prefixIcon: Icons.mail_outline_rounded,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 22),
                  CustomUnderlineField(
                    controller: passwordController,
                    label: 'Password',
                    hintText: 'Enter your password',
                    prefixIcon: Icons.lock_outline_rounded,
                    obscureText: obscurePassword,
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        color: AppTheme.primaryPurple,
                        size: 22,
                      ),
                      onPressed: () =>
                          setState(() => obscurePassword = !obscurePassword),
                    ),
                  ),

                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () async {
                        setState(() => validationError = null);
                        final resetEmail = await Navigator.of(context)
                            .push<String>(
                              MaterialPageRoute(
                                builder: (_) => ForgotPasswordScreen(
                                  controller: widget.controller,
                                  initialEmail: emailController.text.trim(),
                                ),
                              ),
                            );
                        if (resetEmail != null &&
                            resetEmail.isNotEmpty &&
                            mounted) {
                          emailController.text = resetEmail;
                          passwordController.clear();
                        }
                      },
                      child: const Text(
                        'Forgot password?',
                        style: TextStyle(
                          color: AppTheme.darkPurple,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),
                  PillButton(
                    text: 'Sign In',
                    loading: signingIn,
                    onPressed: signingIn ? null : _onSignIn,
                  ),

                  const SizedBox(height: 18),
                  Row(
                    children: const [
                      Expanded(child: Divider(color: AppPalette.hexFFECEAF4)),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          'or',
                          style: TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: AppPalette.hexFFECEAF4)),
                    ],
                  ),

                  const SizedBox(height: 18),
                  PillButton(
                    variant: PillButtonVariant.outlineCyan,
                    text: 'Continue with Google',
                    icon: SvgPicture.asset(
                      'assets/images/google_g.svg',
                      width: 20,
                      height: 20,
                    ),
                    onPressed: _onGoogleSignIn,
                  ),

                  const SizedBox(height: 26),
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        const Text(
                          "Don't have an account? ",
                          style: TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        GestureDetector(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    SignupScreen(controller: widget.controller),
                              ),
                            );
                          },
                          child: const Text(
                            'Create Account',
                            style: TextStyle(
                              color: AppTheme.darkPurple,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 40),
                  // Security footer matching screenshot 091529
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Icon(
                        Icons.shield_outlined,
                        color: AppTheme.primaryPurple,
                        size: 24,
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Your health data is secure',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.darkPurple,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'We protect your privacy and keep your data safe at all times.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textMuted,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
