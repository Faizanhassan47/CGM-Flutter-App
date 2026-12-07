import 'dart:async';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import '../../core/utils/app_error_report.dart';
import '../api_service.dart';
import '../bluetooth/connection_guard.dart';
import 'wellness_notification_actions.dart';
import 'wellness_reminder_log.dart';

/// Top-level background message handler for FCM.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('[FCM] background: ${message.messageId} data=${message.data}');
}

/// Foreground + background entry for meal/water + Bluetooth notification actions.
@pragma('vm:entry-point')
void wellnessNotificationAction(NotificationResponse response) {
  debugPrint(
    '[Notifications] action id=${response.id} '
    'action=${response.actionId} input=${response.input} '
    'payload=${response.payload}',
  );
  final action = response.actionId ?? '';
  final payload = (response.payload ?? '').toLowerCase();
  if (action == bluetoothEnableAction ||
      payload == bluetoothDisabledPayload ||
      payload.startsWith('bluetooth:')) {
    unawaited(handleBluetoothNotificationAction(response));
    return;
  }
  // Keep isolate alive long enough to POST / queue water.
  unawaited(handleWellnessNotificationAction(response));
}

NotificationDetails _mealNotificationDetails() {
  return const NotificationDetails(
    android: AndroidNotificationDetails(
      NotificationService.wellnessChannelId,
      'Wellness reminders',
      channelDescription: 'Optional meal and hydration reminders',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
      playSound: true,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      categoryIdentifier: NotificationService.mealCategoryId,
    ),
  );
}

NotificationDetails _waterNotificationDetails() {
  return NotificationDetails(
    android: AndroidNotificationDetails(
      NotificationService.wellnessChannelId,
      'Wellness reminders',
      channelDescription: 'Optional meal and hydration reminders',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
      playSound: true,
      enableVibration: true,
      actions: <AndroidNotificationAction>[
        const AndroidNotificationAction(
          waterAction250,
          '250 mL',
          showsUserInterface: false,
          cancelNotification: true,
        ),
        const AndroidNotificationAction(
          waterAction500,
          '500 mL',
          showsUserInterface: false,
          cancelNotification: true,
        ),
        AndroidNotificationAction(
          waterActionCustom,
          'Enter mL',
          showsUserInterface: false,
          cancelNotification: true,
          inputs: <AndroidNotificationActionInput>[
            AndroidNotificationActionInput(
              label: 'Amount in mL',
              allowFreeFormInput: true,
            ),
          ],
          semanticAction: SemanticAction.reply,
        ),
      ],
    ),
    iOS: const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      categoryIdentifier: NotificationService.waterCategoryId,
    ),
  );
}

/// FCM for glucose/server pushes + local scheduling for meal/water reminders.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const String urgentChannelId = 'cgm_urgent_channel';
  static const String wellnessChannelId = 'wellness_reminders_channel_v2';
  static const String bluetoothChannelId = 'cgm_bluetooth_guard_channel';
  static const String waterCategoryId = 'wellness_water_log_v1';
  static const String mealCategoryId = 'wellness_meal_v1';
  static const String bluetoothCategoryId = 'cgm_bluetooth_enable_v1';
  static const int wellnessIdStart = 200000;
  static const int sensorReadyNotificationId = 190001;
  static const int bluetoothInterruptedNotificationId = 190010;

  /// Dedup: local BLE alert already shown → skip same FCM when sync goes online.
  static String? lastLocalGlucoseAlertType;
  static DateTime? lastLocalGlucoseAlertAt;
  static const _localGlucoseAlertDedupe = Duration(minutes: 15);

  /// Call when a local (offline/BLE) glucose alert is shown.
  static void markLocalGlucoseAlert(String alertType) {
    lastLocalGlucoseAlertType = alertType;
    lastLocalGlucoseAlertAt = DateTime.now();
  }

  /// Suppress FCM only if THIS device already showed a local BLE alert.
  /// Parent phones never marked a local alert → they still get one push.
  static bool shouldSuppressFcmGlucoseAlert({required String alertType}) {
    final at = lastLocalGlucoseAlertAt;
    final type = lastLocalGlucoseAlertType;
    if (at == null || type == null || type.isEmpty) return false;
    if (type != alertType) return false;
    return DateTime.now().difference(at) < _localGlucoseAlertDedupe;
  }

  bool _initialized = false;
  bool _listenersBound = false;
  String? _fcmToken;
  ApiService? _api;
  bool _pushEnabled = true;

  /// Optional UI hook when a push arrives while the app is open.
  void Function(RemoteMessage message)? onForegroundMessage;

  String? get fcmToken => _fcmToken;

  Future<void> initialize({
    ApiService? apiService,
    bool pushEnabled = true,
  }) async {
    _pushEnabled = pushEnabled;
    if (apiService != null) _api = apiService;

    if (!_initialized) {
      try {
        await _initLocalNotifications();
      } catch (e, stack) {
        reportAppError('NotificationService.localInit', e, stack);
      }
      try {
        await Firebase.initializeApp();
        FirebaseMessaging.onBackgroundMessage(
          firebaseMessagingBackgroundHandler,
        );
        final settings = await _fcm.requestPermission(
          alert: true,
          announcement: false,
          badge: true,
          carPlay: false,
          criticalAlert: true,
          provisional: false,
          sound: true,
        );
        debugPrint(
          '[FCM] permission: ${settings.authorizationStatus}',
        );
        await _fcm.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
        _bindListeners();
        final initialMessage = await _fcm.getInitialMessage();
        if (initialMessage != null) {
          await _handleOpen(initialMessage);
        }
      } catch (e, stack) {
        reportAppError('NotificationService.fcmInit', e, stack);
      }
      _initialized = true;
    }

    try {
      await syncPushToken(apiService: _api, enabled: _pushEnabled);
    } catch (e, stack) {
      reportAppError('NotificationService.syncOnInit', e, stack);
    }
  }

  Future<void> _initLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    final darwinInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
      notificationCategories: <DarwinNotificationCategory>[
        DarwinNotificationCategory(
          waterCategoryId,
          actions: <DarwinNotificationAction>[
            DarwinNotificationAction.plain(
              waterAction250,
              '250 mL',
              options: <DarwinNotificationActionOption>{
                DarwinNotificationActionOption.foreground,
              },
            ),
            DarwinNotificationAction.plain(
              waterAction500,
              '500 mL',
              options: <DarwinNotificationActionOption>{
                DarwinNotificationActionOption.foreground,
              },
            ),
            DarwinNotificationAction.text(
              waterActionCustom,
              'Enter mL',
              buttonTitle: 'Log',
              placeholder: 'Amount in mL',
              options: <DarwinNotificationActionOption>{
                DarwinNotificationActionOption.foreground,
              },
            ),
          ],
        ),
        DarwinNotificationCategory(mealCategoryId),
        DarwinNotificationCategory(
          bluetoothCategoryId,
          actions: <DarwinNotificationAction>[
            DarwinNotificationAction.plain(
              bluetoothEnableAction,
              'Enable Bluetooth',
              options: <DarwinNotificationActionOption>{
                DarwinNotificationActionOption.foreground,
              },
            ),
          ],
        ),
      ],
    );
    final initSettings = InitializationSettings(
      android: androidInit,
      iOS: darwinInit,
    );
    await _localNotifications.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: wellnessNotificationAction,
      onDidReceiveBackgroundNotificationResponse: wellnessNotificationAction,
    );
    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          urgentChannelId,
          'CGM Urgent Alerts',
          description: 'High priority urgent glucose alerts and notifications',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          wellnessChannelId,
          'Wellness reminders',
          description: 'Optional meal and hydration reminders',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
        ),
      );
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          bluetoothChannelId,
          'Bluetooth connection',
          description:
              'Alerts when Bluetooth is off and live glucose monitoring is interrupted',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );
    }
  }

  void _bindListeners() {
    if (_listenersBound) return;
    _listenersBound = true;

    _fcm.onTokenRefresh.listen((newToken) {
      _fcmToken = newToken;
      debugPrint('[FCM] Token refreshed');
      unawaited(syncPushToken(apiService: _api, enabled: _pushEnabled));
    });

    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint(
        '[FCM] foreground: ${message.notification?.title} ${message.data}',
      );
      unawaited(_mirrorToInAppLog(message));
      unawaited(_showLocalFromFcm(message));
      onForegroundMessage?.call(message);
    });

    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint('[FCM] opened: ${message.data}');
      unawaited(_handleOpen(message));
    });
  }

  Future<void> syncPushToken({
    ApiService? apiService,
    bool enabled = true,
  }) async {
    _pushEnabled = enabled;
    if (apiService != null) _api = apiService;
    if (_api == null) return;
    try {
      _fcmToken ??= await _fcm.getToken();
      if (_fcmToken == null) {
        debugPrint('[FCM] No device token yet');
        return;
      }
      await _api!.registerPushNotificationToken(
        token: _fcmToken!,
        platform: Platform.isAndroid ? 'Android' : 'iOS',
        enabled: enabled,
      );
      debugPrint('[FCM] Token registered with API');
    } catch (e) {
      debugPrint('[FCM] Token sync error: $e');
    }
  }

  Future<void> _handleOpen(RemoteMessage message) async {
    await _mirrorToInAppLog(message);
  }

  Future<void> _mirrorToInAppLog(RemoteMessage message) async {
    final title = message.notification?.title ??
        message.data['title']?.toString() ??
        'Circle';
    final body = message.notification?.body ??
        message.data['body']?.toString() ??
        message.data['message']?.toString() ??
        '';
    final type = message.data['type']?.toString() ?? '';
    final id =
        'fcm:${message.messageId ?? DateTime.now().millisecondsSinceEpoch}';
    final isWellness =
        type.startsWith('wellness') || type.contains('meal') || type.contains('water');
    try {
      if (isWellness) {
        await WellnessReminderLog.add(
          id: id,
          title: title,
          message: body,
          at: DateTime.now(),
          severity: 'Warning',
          alertType: type.contains('water') ? 'water' : 'meal',
        );
      }
    } catch (e) {
      debugPrint('[FCM] in-app log failed: $e');
    }
  }

  Future<void> _showLocalFromFcm(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;
    final type = message.data['type']?.toString() ?? '';
    if (type == 'glucose_alert') {
      final alertType = message.data['alertType']?.toString() ?? '';
      if (shouldSuppressFcmGlucoseAlert(alertType: alertType)) {
        debugPrint(
          '[FCM] skip duplicate glucose alert type=$alertType '
          '(already notified locally on this device)',
        );
        return;
      }
    }
    final isWellness =
        type.startsWith('wellness') || type.contains('meal') || type.contains('water');
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        isWellness ? wellnessChannelId : urgentChannelId,
        isWellness ? 'Wellness reminders' : 'CGM Urgent Alerts',
        importance: isWellness ? Importance.high : Importance.max,
        priority: isWellness ? Priority.high : Priority.max,
        playSound: true,
        enableVibration: true,
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );
    await _localNotifications.show(
      id: notification.hashCode,
      title: notification.title,
      body: notification.body,
      notificationDetails: details,
      payload: message.data['payload']?.toString(),
    );
  }

  Future<tz.Location> _deviceLocalLocation() async {
    tz.initializeTimeZones();
    try {
      final device = await FlutterTimezone.getLocalTimezone();
      final id = device.identifier.trim();
      if (id.isNotEmpty) {
        final location = tz.getLocation(id);
        tz.setLocalLocation(location);
        debugPrint('[Notifications] Device zone=$id');
        return location;
      }
    } catch (e) {
      debugPrint('[Notifications] Device timezone fallback: $e');
    }
    return tz.local;
  }

  Future<AndroidScheduleMode> _wellnessScheduleMode() async {
    if (kIsWeb || !Platform.isAndroid) {
      return AndroidScheduleMode.exactAllowWhileIdle;
    }
    final android = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final canExact = await android?.canScheduleExactNotifications();
    if (canExact == false) {
      await android?.requestExactAlarmsPermission();
    }
    final allowed = await android?.canScheduleExactNotifications();
    return allowed == false
        ? AndroidScheduleMode.inexactAllowWhileIdle
        : AndroidScheduleMode.exactAllowWhileIdle;
  }

  /// Schedules meal/water reminders on-device (works without Firebase Admin).
  Future<void> scheduleWellness({
    required Map<String, dynamic> settings,
    required List<dynamic> schedules,
  }) async {
    try {
      await _scheduleWellnessImpl(settings: settings, schedules: schedules);
    } catch (e, stack) {
      reportAppError('NotificationService.scheduleWellness', e, stack);
    }
  }

  Future<void> _scheduleWellnessImpl({
    required Map<String, dynamic> settings,
    required List<dynamic> schedules,
  }) async {
    if (!_initialized) await initialize();

    final android = _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        wellnessChannelId,
        'Wellness reminders',
        description: 'Optional meal and hydration reminders',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
      ),
    );

    for (var id = wellnessIdStart; id < wellnessIdStart + 200; id++) {
      await _localNotifications.cancel(id: id);
    }

    final isMealEnabled = settings['mealEnabled'] != false &&
        settings['mealEnabled'] != 0 &&
        settings['mealEnabled'] != 'false';
    final isWaterEnabled = settings['waterEnabled'] != false &&
        settings['waterEnabled'] != 0 &&
        settings['waterEnabled'] != 'false';
    if (!isMealEnabled && !isWaterEnabled) {
      debugPrint('[Notifications] Wellness disabled — nothing scheduled');
      return;
    }

    final quietEnabled = settings['quietHoursEnabled'] != false &&
        settings['quietHoursEnabled'] != 0 &&
        settings['quietHoursEnabled'] != 'false';
    final quietStart =
        int.tryParse('${settings['quietStart'] ?? '22:00'}'.split(':').first) ??
            22;
    final quietEnd =
        int.tryParse('${settings['quietEnd'] ?? '07:00'}'.split(':').first) ??
            7;
    bool quiet(int hour) {
      if (!quietEnabled) return false;
      return quietStart > quietEnd
          ? hour >= quietStart || hour < quietEnd
          : hour >= quietStart && hour < quietEnd;
    }

    final location = await _deviceLocalLocation();
    final scheduleMode = await _wellnessScheduleMode();
    var id = wellnessIdStart;
    final now = tz.TZDateTime.now(location);
    final reminderRows = <Map<String, dynamic>>[];
    var mealCount = 0;
    var waterCount = 0;

    for (var day = 0; day < 7 && id < wellnessIdStart + 200; day++) {
      if (isMealEnabled) {
        for (final raw in schedules) {
          final schedule = raw is Map ? raw : <String, dynamic>{};
          if (schedule['enabled'] == false ||
              schedule['enabled'] == 0 ||
              schedule['enabled'] == 'false') {
            continue;
          }
          final parts = '${schedule['reminderTime'] ?? ''}'.split(':');
          if (parts.length != 2) continue;
          final when = tz.TZDateTime(
            location,
            now.year,
            now.month,
            now.day + day,
            int.tryParse(parts[0]) ?? 0,
            int.tryParse(parts[1]) ?? 0,
          );
          if (!when.isAfter(now) || quiet(when.hour)) continue;

          final mealTitle =
              'Time for ${schedule['customName'] ?? schedule['mealType'] ?? 'your meal'}';
          const mealBody =
              'Have you eaten? Log what you ate and carbs (g).';
          final mealPayload =
              'wellness:meal:${'${schedule['mealType'] ?? 'snack'}'.toLowerCase()}';
          final mealId = id++;
          await _localNotifications.zonedSchedule(
            id: mealId,
            title: mealTitle,
            body: mealBody,
            scheduledDate: when,
            notificationDetails: _mealNotificationDetails(),
            androidScheduleMode: scheduleMode,
            payload: mealPayload,
          );
          mealCount++;
          reminderRows.add({
            'id': 'meal:$mealId:${when.millisecondsSinceEpoch}',
            'title': mealTitle,
            'message': mealBody,
            'severity': 'Warning',
            'alertType': 'meal',
            'source': 'wellness',
            'payload': mealPayload,
            'timestamp': when.toLocal().toIso8601String(),
            'isRead': false,
            'isCritical': false,
          });
        }
      }

      if (isWaterEnabled) {
        final interval =
            (int.tryParse('${settings['waterIntervalMinutes'] ?? 120}') ?? 120)
                .clamp(5, 720);
        for (
          var minute = 9 * 60;
          minute <= 21 * 60 && id < wellnessIdStart + 200;
          minute += interval
        ) {
          final when = tz.TZDateTime(
            location,
            now.year,
            now.month,
            now.day + day,
            minute ~/ 60,
            minute % 60,
          );
          if (!when.isAfter(now) || quiet(when.hour)) continue;
          final waterId = id++;
          await _localNotifications.zonedSchedule(
            id: waterId,
            title: 'Hydration reminder',
            body: 'Time to drink water. How much water did you drink?',
            scheduledDate: when,
            notificationDetails: _waterNotificationDetails(),
            androidScheduleMode: scheduleMode,
            payload: 'wellness:water',
          );
          waterCount++;
          reminderRows.add({
            'id': 'water:$waterId:${when.millisecondsSinceEpoch}',
            'title': 'Hydration reminder',
            'message': 'Time to drink water. How much water did you drink?',
            'severity': 'Warning',
            'alertType': 'water',
            'source': 'wellness',
            'payload': 'wellness:water',
            'timestamp': when.toLocal().toIso8601String(),
            'isRead': false,
            'isCritical': false,
          });
        }
      }
    }

    if (reminderRows.isNotEmpty) {
      await WellnessReminderLog.upsertMany(reminderRows);
    }
    debugPrint(
      '[Notifications] Wellness scheduled: $mealCount meal, $waterCount water '
      '(zone=${location.name}, mode=$scheduleMode)',
    );
  }

  Future<void> showLocalAlert({
    required String title,
    required String body,
    String? payload,
    int? notificationId,
  }) async {
    if (!_initialized) await initialize();
    await _localNotifications.show(
      id: notificationId ?? title.hashCode,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          urgentChannelId,
          'CGM Urgent Alerts',
          importance: Importance.max,
          priority: Priority.max,
          playSound: true,
          enableVibration: true,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: payload,
    );
  }

  Future<void> scheduleSensorReadyNotification(DateTime readyAtUtcOrLocal) async {
    if (!_initialized) await initialize();
    await _localNotifications.cancel(id: sensorReadyNotificationId);
    final location = await _deviceLocalLocation();
    final when = tz.TZDateTime.from(readyAtUtcOrLocal.toLocal(), location);
    final now = tz.TZDateTime.now(location);
    if (!when.isAfter(now)) return;
    final mode = await _wellnessScheduleMode();
    await _localNotifications.zonedSchedule(
      id: sensorReadyNotificationId,
      title: 'Sensor ready',
      body: 'Your CGM sensor warmup is complete.',
      scheduledDate: when,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          urgentChannelId,
          'CGM Urgent Alerts',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: mode,
      payload: 'sensor:ready',
    );
  }

  Future<void> showSensorReadyNotification() async {
    await showLocalAlert(
      title: 'Sensor ready',
      body: 'Your CGM sensor warmup is complete.',
      payload: 'sensor:ready',
      notificationId: sensorReadyNotificationId,
    );
  }

  Future<void> cancelSensorReadyNotification() async {
    await _localNotifications.cancel(id: sensorReadyNotificationId);
  }

  /// Local-only alert when phone Bluetooth is turned off during CGM monitoring.
  Future<void> showBluetoothInterruptedNotification() async {
    if (!_initialized) await initialize();
    if (!kIsWeb && Platform.isAndroid) {
      final androidPlugin = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          bluetoothChannelId,
          'Bluetooth connection',
          description:
              'Alerts when Bluetooth is off and live glucose monitoring is interrupted',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );
    }
    debugPrint('[Notifications] posting Bluetooth interrupted alert');
    await _localNotifications.show(
      id: bluetoothInterruptedNotificationId,
      title: 'Bluetooth is off',
      body:
          'Turn Bluetooth on to resume live glucose monitoring. '
          'This alert stays until Bluetooth is enabled.',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          bluetoothChannelId,
          'Bluetooth connection',
          channelDescription:
              'Alerts when Bluetooth is off and live glucose monitoring is interrupted',
          importance: Importance.max,
          priority: Priority.max,
          playSound: true,
          enableVibration: true,
          ongoing: true,
          autoCancel: false,
          visibility: NotificationVisibility.public,
          category: AndroidNotificationCategory.alarm,
          ticker: 'Bluetooth off — enable to resume monitoring',
          actions: const <AndroidNotificationAction>[
            AndroidNotificationAction(
              bluetoothEnableAction,
              'Enable Bluetooth',
              showsUserInterface: true,
              cancelNotification: false,
            ),
          ],
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          categoryIdentifier: bluetoothCategoryId,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      ),
      payload: bluetoothDisabledPayload,
    );
  }

  Future<void> cancelBluetoothInterruptedNotification() async {
    await _localNotifications.cancel(id: bluetoothInterruptedNotificationId);
  }

  Future<void> debugPendingNotifications() async {
    final pending = await _localNotifications.pendingNotificationRequests();
    debugPrint('[Notifications] Pending=${pending.length}');
    for (final n in pending.take(20)) {
      debugPrint('  #${n.id} ${n.title} ${n.body}');
    }
  }
}
