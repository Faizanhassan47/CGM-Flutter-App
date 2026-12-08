import 'dart:async';
import 'dart:ui';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/constants/app_config.dart';
import 'core/constants/app_routes.dart';
// API path catalog: core/constants/api_routes.dart (used by ApiService).
import 'core/theme/app_theme.dart';
import 'core/utils/app_error_report.dart';
import 'core/utils/app_navigation.dart';
import 'core/utils/trusted_wall_clock.dart';
import 'core/utils/warmup_trusted_clock.dart';
import 'core/widgets/app_loading.dart';
import 'core/widgets/component_unavailable.dart';
import 'features/auth/presentation/email_verification_screen.dart';
import 'features/auth/presentation/forgot_password_screen.dart';
import 'features/auth/presentation/login_screen.dart';
import 'features/auth/presentation/signup_screen.dart';
import 'features/alerts/presentation/alerts_screen.dart';
import 'features/shell/presentation/app_update_gate.dart';
import 'features/history/presentation/history_screen.dart';
import 'features/shell/presentation/main_shell.dart';
import 'features/onboarding/presentation/device_onboarding_gate.dart';
import 'features/onboarding/presentation/device_setup_screen.dart';
import 'features/onboarding/presentation/pairing_guide_screen.dart';
import 'features/onboarding/presentation/patient_profile_setup_screen.dart';
import 'features/onboarding/presentation/sensor_warmup_screen.dart';
import 'features/onboarding/presentation/welcome_screen.dart';
import 'features/profile/presentation/diet_assistant_screen.dart';
import 'features/profile/presentation/family_circle_screen.dart';
import 'features/profile/presentation/linked_device_screen.dart';
import 'features/profile/presentation/notification_preferences_screen.dart';
import 'features/profile/presentation/personal_info_screen.dart';
import 'features/profile/presentation/profile_screen.dart';
import 'features/profile/presentation/sleep_monitoring_screen.dart';
import 'features/reports/presentation/reports_screen.dart';
import 'features/wellness/presentation/daily_activities_screen.dart';
import 'features/wellness/presentation/meal_reminders_screen.dart';
import 'features/wellness/presentation/reminder_settings_screen.dart';
import 'features/wellness/presentation/water_reminders_screen.dart';
import 'features/wellness/presentation/wellness_history_screen.dart';
import 'features/wellness/presentation/wellness_screen.dart';
import 'services/api_service.dart';
import 'services/app_update_service.dart';
import 'services/bluetooth/cgm_fgs_entry.dart';
import 'services/bluetooth_connection_guard.dart';
import 'services/glucose/background_glucose_uploader.dart';
import 'services/notification_service.dart';
import 'state/app_controller.dart';

/// Set by [CircleApp] so FGS "flush" pokes can use the live controller.
AppController? _fgsFlushController;

void _onFgsTaskData(Object data) {
  if (data != 'cgm_flush_uploads') return;
  final c = _fgsFlushController;
  if (c == null || !c.authenticated) return;
  unawaited(c.flushPendingUploads());
}

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // Required so Android FGS can talk to the main isolate after the app
    // is backgrounded / relaunched for continuous BLE glucose collection.
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onFgsTaskData);
    // App-owned FGS entry: keep-alive + flush on each new sensor reading.
    FlutterForegroundServiceController.entryPoint = cgmAppFgsEntryPoint;

    FlutterError.onError = (FlutterErrorDetails details) {
      if (kDebugMode) {
        FlutterError.presentError(details);
      }
      reportAppError('Flutter Framework', details.exception, details.stack);
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      reportAppError('Platform', error, stack);
      return true;
    };

    // Patient-facing fallback — Reload routes back to Home.
    ErrorWidget.builder = (FlutterErrorDetails details) {
      reportAppError('Widget Build', details.exception, details.stack);
      return const Directionality(
        textDirection: TextDirection.ltr,
        child: ComponentUnavailableView(),
      );
    };

    // Keep decoded image memory bounded on ~2GB RAM phones.
    // Tighter in release; slightly higher in debug for hot-reload UX.
    PaintingBinding.instance.imageCache.maximumSize = kReleaseMode ? 16 : 24;
    PaintingBinding.instance.imageCache.maximumSizeBytes =
        kReleaseMode ? 16 << 20 : 24 << 20;

    try {
      await AppConfig.load();
      await WarmupTrustedClock.prime();
      await TrustedWallClock.prime();
      // Sensor measureTime uses this clock — phone +2h jumps are ignored.
      DeviceClockSkew.now = TrustedWallClock.nowLocal;
      await BackgroundGlucoseUploader.persistApiBaseUrl(AppConfig.apiBaseUrl);
    } catch (error, stack) {
      reportAppError('AppConfig', error, stack);
      runApp(const StartupErrorApp());
      return;
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    } catch (error, stack) {
      reportAppError('Firebase', error, stack);
    }

    runApp(const CircleApp());
  }, (error, stack) {
    reportAppError('Unhandled Async Error', error, stack);
  });
}

/// Shown only when essential configuration cannot load.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: Colors.red),
                SizedBox(height: 16),
                Text(
                  'Unable to start Circle CGM',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 12),
                Text(
                  'Live glucose monitoring is unavailable. '
                  'Please restart the application.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CircleApp extends StatefulWidget {
  const CircleApp({super.key});

  @override
  State<CircleApp> createState() => _CircleAppState();
}

class _CircleAppState extends State<CircleApp> with WidgetsBindingObserver {
  late final AppController controller = AppController(ApiService());
  AppUpdatePolicy? updatePolicy;
  /// false = show welcome until prefs confirm it was already seen.
  bool? _welcomeSeen = false;

  @override
  void initState() {
    super.initState();
    _fgsFlushController = controller;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_safeInitializeController());
    // Defer store/update check so it does not compete with first Home paint.
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) unawaited(_checkUpdates());
    });
    unawaited(_loadWelcomeSeen());
  }

  Future<void> _safeInitializeController() async {
    try {
      await controller.initialize();
    } catch (error, stack) {
      reportAppError('AppController.initialize', error, stack);
    }
  }

  Future<void> _loadWelcomeSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 2));
      if (!mounted) return;
      setState(
        () => _welcomeSeen = prefs.getBool('circle_welcome_seen') ?? false,
      );
    } catch (error, stack) {
      reportAppError('SharedPreferences.welcome', error, stack);
      if (mounted) setState(() => _welcomeSeen = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Foreground again — allow global BT dialog; sync adapter.
      BluetoothConnectionGuard.instance.setAppForeground(true);
      // Wall-clock warmup + offline upload queue continue while app is closed.
      unawaited(() async {
        try {
          await controller.onAppResumed();
        } catch (error, stack) {
          reportAppError('AppController.onAppResumed', error, stack);
        }
      }());
      return;
    }
    // Screen lock often hits inactive first — keep FGS/BLE alive without
    // treating inactive as "background" for the BT-off dialog (system sheets).
    if (state == AppLifecycleState.inactive) {
      unawaited(() async {
        try {
          await controller.ensureBleBackgroundCollection();
        } catch (error, stack) {
          reportAppError('AppController.bleBackground.inactive', error, stack);
        }
      }());
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      BluetoothConnectionGuard.instance.setAppForeground(false);
      // Keep BLE + foreground service alive when the user leaves the UI.
      unawaited(() async {
        try {
          await controller.ensureBleBackgroundCollection();
        } catch (error, stack) {
          reportAppError('AppController.bleBackground', error, stack);
        }
      }());
    }
  }

  Future<void> _finishWelcome() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('circle_welcome_seen', true);
    } catch (error, stack) {
      reportAppError('SharedPreferences.finishWelcome', error, stack);
    }
    if (mounted) setState(() => _welcomeSeen = true);
  }

  Future<void> _checkUpdates() async {
    try {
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
    } catch (error, stack) {
      reportAppError('AppUpdateService', error, stack);
    }
  }

  /// Named screen routes (push with [Navigator.pushNamed]).
  /// Auth gate still uses [home] below.
  Map<String, WidgetBuilder> get _appRoutes => {
        AppRoutes.welcome: (_) => WelcomeScreen(onDone: _finishWelcome),
        AppRoutes.login: (_) => LoginScreen(controller: controller),
        AppRoutes.signup: (_) => SignupScreen(controller: controller),
        AppRoutes.forgotPassword: (_) =>
            ForgotPasswordScreen(controller: controller),
        AppRoutes.emailVerification: (_) => EmailVerificationScreen(
              controller: controller,
              email: controller.pendingEmailVerification ?? '',
            ),
        AppRoutes.patientProfileSetup: (_) =>
            PatientProfileSetupScreen(controller: controller),
        AppRoutes.deviceOnboarding: (_) =>
            DeviceOnboardingGate(controller: controller),
        AppRoutes.deviceSetup: (_) => DeviceSetupScreen(controller: controller),
        AppRoutes.pairingGuide: (_) => const PairingGuideScreen(),
        AppRoutes.sensorWarmup: (_) =>
            SensorWarmupScreen(controller: controller),
        AppRoutes.home: (_) => MainShell(controller: controller),
        AppRoutes.history: (_) => HistoryScreen(controller: controller),
        AppRoutes.alerts: (_) => AlertsScreen(controller: controller),
        AppRoutes.reports: (_) => ReportsScreen(controller: controller),
        AppRoutes.profile: (_) => ProfileScreen(controller: controller),
        AppRoutes.personalInfo: (_) =>
            PersonalInfoScreen(controller: controller),
        AppRoutes.linkedDevice: (_) =>
            LinkedDeviceScreen(controller: controller),
        AppRoutes.familyCircle: (_) =>
            FamilyCircleScreen(controller: controller),
        AppRoutes.dietAssistant: (_) =>
            DietAssistantScreen(api: controller.api),
        AppRoutes.sleepMonitoring: (_) =>
            SleepMonitoringScreen(controller: controller),
        AppRoutes.notificationPreferences: (_) =>
            NotificationPreferencesScreen(controller: controller),
        AppRoutes.wellness: (_) => WellnessScreen(api: controller.api),
        AppRoutes.wellnessHistory: (_) =>
            WellnessHistoryScreen(api: controller.api),
        AppRoutes.dailyActivities: (_) =>
            DailyActivitiesScreen(api: controller.api),
        AppRoutes.mealReminders: (_) =>
            MealRemindersScreen(api: controller.api),
        AppRoutes.waterReminders: (_) =>
            WaterRemindersScreen(api: controller.api),
        AppRoutes.reminderSettings: (_) =>
            ReminderSettingsScreen(api: controller.api),
      };

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Circle',
      navigatorKey: AppNavigation.navigatorKey,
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
      routes: _appRoutes,
      // Listen to sessionRevision — NOT the full controller — so glucose /
      // history ticks never rebuild MainShell from the app root.
      home: ValueListenableBuilder<int>(
        valueListenable: controller.sessionRevision,
        builder: (context, _, __) {
          if (updatePolicy?.state == UpdateState.mandatoryUpdate) {
            return AppUpdateGate(policy: updatePolicy!);
          }
          // Cold-start splash only. Auth/_run must not flip loading, and even
          // if it did, never trap an already-authenticated user on SplashView.
          if (controller.loading && !controller.authenticated) {
            return const SplashView();
          }

          final Widget screen;
          if (controller.needsEmailVerification) {
            screen = EmailVerificationScreen(
              controller: controller,
              email: controller.pendingEmailVerification!,
            );
          } else if (!controller.authenticated) {
            // Prefer login over indefinite splash if prefs are still loading.
            if (_welcomeSeen == false) {
              screen = WelcomeScreen(onDone: _finishWelcome);
            } else {
              screen = LoginScreen(controller: controller);
            }
          } else if (!controller.profileCompleted) {
            screen = PatientProfileSetupScreen(controller: controller);
          } else if (controller.needsDeviceSetup) {
            screen = DeviceOnboardingGate(controller: controller);
          } else if (controller.needsSensorWarmup) {
            // New sensor → warm-up page. Known/old BLE skips to Home.
            screen = SensorWarmupScreen(controller: controller);
          } else {
            screen = MainShell(controller: controller);
          }

          // Uniform branded busy overlay (same mark as splash / post-login).
          if (screen is SplashView) return screen;
          return AppBusyGate(
            busyListenable: controller.busyRevision,
            isBusy: () => controller.isAppBusy && controller.sdkReady,
            message: controller.authenticated ? 'Loading...' : 'Signing in...',
            child: screen,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    if (identical(_fgsFlushController, controller)) {
      _fgsFlushController = null;
    }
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
