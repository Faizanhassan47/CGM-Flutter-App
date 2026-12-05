part of 'app_controller.dart';

mixin WellnessControllerMixin on AppControllerBase, AuthSessionControllerMixin {
  Future<void> _restoreWellnessReminders() async {
    final response = await api.getWellnessReminders();
    var settings =
        (response['settings'] as Map?)?.cast<String, dynamic>() ?? {};
    final schedules = (response['schedules'] as List?) ?? const [];

    // Reminder times are local phone time — sync timezone without GPS.
    await runIsolated('Wellness.timezone', () async {
      final deviceTimezone = await FlutterTimezone.getLocalTimezone();
      final timezoneId = deviceTimezone.identifier;
      if (timezoneId.isNotEmpty && settings['timeZoneId'] != timezoneId) {
        final updated = await api.updateWellnessReminders({
          'timeZoneId': timezoneId,
        });
        settings =
            (updated['settings'] as Map?)?.cast<String, dynamic>() ?? settings;
        debugPrint('[Notifications] Timezone synchronized: $timezoneId');
      }
    });

    await NotificationService.instance.scheduleWellness(
      settings: settings,
      schedules: schedules,
    );
    debugPrint(
      '[Notifications] Wellness reminders restored (${schedules.length} meal schedules).',
    );
  }
  Future<void> _flushWellnessOfflineQueue() async {
    try {
      final pending = await WellnessOfflineStore.pending();
      if (pending.isEmpty) return;
      final remaining = <Map<String, dynamic>>[];
      for (final event in pending) {
        try {
          if (event['kind'] == 'water') {
            await api.createWater(
              Map<String, dynamic>.from(event['data'] as Map),
            );
          } else if (event['kind'] == 'meal') {
            await api.createMeal(
              Map<String, dynamic>.from(event['data'] as Map),
            );
          }
        } catch (_) {
          remaining.add(event);
        }
      }
      if (remaining.length != pending.length) {
        await WellnessOfflineStore.replace(remaining);
      }
    } catch (e) {
      debugPrint('[Wellness] Offline flush failed: $e');
    }
  }
  Future<void> loadOvernightReport() async {
    try {
      final data = await api.getOvernightReport();
      overnightReport = data;
      notifyListeners();
    } catch (_) {}
  }
  Future<void> saveSleepSettings({
    required String bed,
    required String wake,
    required double lowThreshold,
    required double highThreshold,
    required bool alertsEnabled,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: fullName,
        phoneNumber: phoneNumber,
        preferredGlucoseUnit: preferredGlucoseUnit,
        bedTime: bed,
        wakeTime: wake,
        nightLowThreshold: lowThreshold,
        nightHighThreshold: highThreshold,
        nightAlertsEnabled: alertsEnabled,
      );
      bedTime = res['bedTime'] ?? bed;
      wakeTime = res['wakeTime'] ?? wake;
      if (res['nightLowThreshold'] != null) {
        nightLowThreshold = (res['nightLowThreshold'] as num).toDouble();
      }
      if (res['nightHighThreshold'] != null) {
        nightHighThreshold = (res['nightHighThreshold'] as num).toDouble();
      }
      if (res['nightAlertsEnabled'] != null) {
        nightAlertsEnabled = res['nightAlertsEnabled'] == true;
      }
      notifyListeners();
      unawaited(loadOvernightReport());
    });
  }
  Future<void> saveGlucoseTargetRange({
    required double low,
    required double high,
    double? urgentLow,
    double? urgentHigh,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: fullName,
        preferredGlucoseUnit: preferredGlucoseUnit,
        targetLow: low,
        targetHigh: high,
        urgentLowThreshold: urgentLow ?? urgentLowThreshold,
        urgentHighThreshold: urgentHigh ?? urgentHighThreshold,
      );
      if (res['targetLow'] != null) {
        targetLow = (res['targetLow'] as num).toDouble();
      } else {
        targetLow = low;
      }
      if (res['targetHigh'] != null) {
        targetHigh = (res['targetHigh'] as num).toDouble();
      } else {
        targetHigh = high;
      }
      if (res['urgentLowThreshold'] != null) {
        urgentLowThreshold = (res['urgentLowThreshold'] as num).toDouble();
      } else if (urgentLow != null) {
        urgentLowThreshold = urgentLow;
      }
      if (res['urgentHighThreshold'] != null) {
        urgentHighThreshold = (res['urgentHighThreshold'] as num).toDouble();
      } else if (urgentHigh != null) {
        urgentHighThreshold = urgentHigh;
      }
      notifyListeners();
    });
  }
}
