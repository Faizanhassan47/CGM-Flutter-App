import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/constants/app_config.dart';
import '../api_service.dart';
import '../system/wellness_offline_store.dart';
import 'wellness_reminder_log.dart';

/// Notification action IDs for hydration logging without opening the app.
const String waterAction250 = 'water_log_250';
const String waterAction500 = 'water_log_500';
const String waterActionCustom = 'water_log_custom';

const int wellnessQuickWaterMl = 250;
const int wellnessLargeWaterMl = 500;
const int wellnessMaxWaterMl = 2000;
const int wellnessSnoozeMinutes = 30;
const double wellnessMaxMealCarbsG = 1000;

/// Optional UI refresh when a water log succeeds while the app is alive.
void Function(int amountMl)? onWaterLoggedFromNotification;

int? parseWaterAmount(String? raw) {
  final text = (raw ?? '').trim().replaceAll(RegExp(r'[^0-9]'), '');
  if (text.isEmpty) return null;
  final value = int.tryParse(text);
  if (value == null || value < 1 || value > wellnessMaxWaterMl) return null;
  return value;
}

/// Parses "chicken rice 40" → food + optional trailing carbs grams.
({String food, double? carbs})? parseMealLogInput(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty || text.length > 4000) return null;
  final match = RegExp(
    r'^(.*?)(?:\s+(\d{1,4}(?:\.\d{1,2})?))\s*$',
  ).firstMatch(text);
  if (match != null) {
    final food = (match.group(1) ?? '').trim();
    final carbs = double.tryParse(match.group(2) ?? '');
    if (food.isNotEmpty &&
        carbs != null &&
        carbs >= 0 &&
        carbs <= wellnessMaxMealCarbsG) {
      return (food: food, carbs: carbs);
    }
  }
  return (food: text, carbs: null);
}

String mealTypeFromPayload(String? payload) {
  final parts = (payload ?? '').split(':');
  final type = parts.length >= 3 ? parts[2].toLowerCase() : '';
  if (type == 'breakfast' ||
      type == 'lunch' ||
      type == 'dinner' ||
      type == 'snack') {
    return type;
  }
  return 'snack';
}

bool _isWaterPayload(String? payload) {
  final p = (payload ?? '').toLowerCase();
  return p.contains('water') || p.contains('hydration') || p.startsWith('wellness:water');
}

int? _amountFromAction(NotificationResponse response) {
  final action = response.actionId ?? '';
  if (action == waterAction250) return wellnessQuickWaterMl;
  if (action == waterAction500) return wellnessLargeWaterMl;
  if (action == waterActionCustom) {
    return parseWaterAmount(response.input);
  }
  return null;
}

/// Handles water notification taps/actions from foreground or background isolate.
Future<void> handleWellnessNotificationAction(
  NotificationResponse response,
) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
  } catch (_) {}

  final payload = response.payload;
  final amount = _amountFromAction(response);
  if (amount == null) {
    debugPrint(
      '[WellnessAction] ignored id=${response.id} action=${response.actionId} '
      'input=${response.input} payload=$payload',
    );
    return;
  }
  if (!_isWaterPayload(payload) &&
      response.actionId != waterAction250 &&
      response.actionId != waterAction500 &&
      response.actionId != waterActionCustom) {
    return;
  }

  debugPrint('[WellnessAction] logging $amount mL from notification');
  final event = <String, dynamic>{
    'amountMl': amount,
    'occurredAtUtc': DateTime.now().toUtc().toIso8601String(),
    'clientEventId':
        'water-notif-${DateTime.now().microsecondsSinceEpoch}-$amount',
  };

  var synced = false;
  try {
    if (AppConfig.apiBaseUrl.trim().isEmpty) {
      await AppConfig.load();
    }
    final api = ApiService();
    final ok = await api.restoreTokensOnly();
    if (ok) {
      await api.createWater(event);
      synced = true;
    }
  } catch (e) {
    debugPrint('[WellnessAction] API log failed, queueing offline: $e');
  }

  if (!synced) {
    await WellnessOfflineStore.add({'kind': 'water', 'data': event});
  }

  await WellnessReminderLog.add(
    id: 'water:logged:${event['clientEventId']}',
    title: 'Water logged',
    message: synced
        ? '$amount mL saved'
        : '$amount mL saved offline — will sync when online',
    at: DateTime.now(),
    alertType: 'water',
  );

  await _showWaterLoggedConfirmation(amount, synced: synced);
  onWaterLoggedFromNotification?.call(amount);
}

Future<void> _showWaterLoggedConfirmation(
  int amount, {
  required bool synced,
}) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await plugin.initialize(
      settings: const InitializationSettings(
        android: android,
        iOS: DarwinInitializationSettings(),
      ),
    );
    await plugin.show(
      id: 190050,
      title: 'Hydration logged',
      body: synced
          ? '$amount mL recorded'
          : '$amount mL saved offline',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'wellness_reminders_channel_v2',
          'Wellness reminders',
          channelDescription: 'Optional meal and hydration reminders',
          importance: Importance.low,
          priority: Priority.low,
          visibility: NotificationVisibility.public,
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
        ),
      ),
    );
  } catch (e) {
    debugPrint('[WellnessAction] confirmation notify failed: $e');
  }
}
