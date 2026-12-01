import 'dart:async';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/app_config.dart';
import 'core/app_theme.dart';
import 'screens/auth/email_verification_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/main_shell.dart';
import 'screens/onboarding/device_onboarding_gate.dart';
import 'screens/onboarding/patient_profile_setup_screen.dart';
import 'screens/onboarding/welcome_screen.dart';
import 'services/api_service.dart';
import 'services/notification_service.dart';
import 'services/app_update_service.dart';
import 'screens/app_update_gate.dart';
import 'features/floating_widget/widgets/floating_glucose_widget.dart';
import 'state/app_controller.dart';
import 'widgets/app_loading.dart';

/// Overlay isolate entry — required by flutter_overlay_window.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Material(
        type: MaterialType.transparency,
        child: FloatingGlucoseWidget(),
      ),
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep decoded image memory bounded on ~2GB RAM phones.
  PaintingBinding.instance.imageCache.maximumSize = 24;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 24 << 20;
  await AppConfig.load();

  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    debugPrint('[Firebase] Startup initialization note: $e');
  }

  // In release APKs, Flutter defaults to a blank/white container on unhandled errors.
  // This custom ErrorWidget ensures any startup error is visibly readable instead of a white screen.
  ErrorWidget.builder = (FlutterErrorDetails details) {
    debugPrint('[UI ERROR] ${details.exceptionAsString()}');
    if (details.stack != null) {
      debugPrintStack(stackTrace: details.stack);
    }
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Colors.white,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 48),
                  const SizedBox(height: 12),
                  const Text(
                    'Application Startup Error',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    details.exceptionAsString(),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 13,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    details.stack?.toString() ?? '',
                    style: const TextStyle(color: Colors.black54, fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  };

  runApp(const CircleApp());
}

class CircleApp extends StatefulWidget {
  const CircleApp({super.key});

  @override
  State<CircleApp> createState() => _CircleAppState();
}

class _CircleAppState extends State<CircleApp> with WidgetsBindingObserver {
  late final AppController controller = AppController(ApiService());
  AppUpdatePolicy? updatePolicy;
  bool? _welcomeSeen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller.initialize();
    // Defer store/update check so it does not compete with first Home paint.
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) unawaited(_checkUpdates());
    });
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _welcomeSeen = prefs.getBool('circle_welcome_seen') ?? false);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Wall-clock warmup + offline upload queue continue while app is closed.
      unawaited(controller.onAppResumed());
    }
  }

  Future<void> _finishWelcome() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('circle_welcome_seen', true);
    if (mounted) setState(() => _welcomeSeen = true);
  }

  Future<void> _checkUpdates() async {
    final policy = await AppUpdateService.instance.check();
    if (mounted) setState(() => updatePolicy = policy);
    if (mounted &&
        policy.state == UpdateState.optionalUpdate &&
        !AppUpdateService.instance.optionalShown) {
      AppUpdateService.instance.markOptionalShown();
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Update Available'),
          content: Text(
            policy.releaseNotes.isEmpty
                ? (policy.message.isEmpty
                      ? 'A new version of Circle CGM is available.'
                      : policy.message)
                : policy.releaseNotes,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                AppUpdateService.instance.launchUpdate(
                  policy,
                  mandatory: false,
                );
              },
              child: const Text('Update Now'),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Circle',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.themeData.copyWith(
        // Fade-only transitions are cheaper than slide+fade on weak GPUs.
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: _FadePageTransition(),
            TargetPlatform.iOS: _FadePageTransition(),
          },
        ),
      ),
      // Listen to sessionRevision — NOT the full controller — so glucose /
      // history ticks never rebuild MainShell from the app root.
      home: ValueListenableBuilder<int>(
        valueListenable: controller.sessionRevision,
        builder: (context, _, __) {
          if (updatePolicy?.state == UpdateState.mandatoryUpdate) {
            return AppUpdateGate(policy: updatePolicy!);
          }
          if (controller.loading && !controller.sdkReady) {
            return const SplashView();
          }

          final Widget screen;
          if (controller.needsEmailVerification) {
            screen = EmailVerificationScreen(
              controller: controller,
              email: controller.pendingEmailVerification!,
            );
          } else if (!controller.authenticated) {
            if (_welcomeSeen == null) {
              screen = const SplashView();
            } else if (_welcomeSeen == false) {
              screen = WelcomeScreen(onDone: _finishWelcome);
            } else {
              screen = LoginScreen(controller: controller);
            }
          } else if (!controller.profileCompleted) {
            screen = PatientProfileSetupScreen(controller: controller);
          } else if (controller.needsDeviceSetup) {
            screen = DeviceOnboardingGate(controller: controller);
          } else {
            screen = MainShell(controller: controller);
          }

          // Uniform branded busy overlay (same mark as splash / post-login).
          if (screen is SplashView) return screen;
          return AppBusyGate(
            busyListenable: controller.busyRevision,
            isBusy: () => controller.isAppBusy && controller.sdkReady,
            message: controller.authenticated ? 'Loading…' : 'Signing in…',
            child: screen,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    CgmSdk.dispose();
    super.dispose();
  }
}

class _FadePageTransition extends PageTransitionsBuilder {
  const _FadePageTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    );
  }
}

class SplashView extends StatelessWidget {
  const SplashView({super.key});

  @override
  Widget build(BuildContext context) => const AppLoadingView();
}
