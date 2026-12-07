part of 'app_controller.dart';

mixin FamilyAlertsControllerMixin on AppControllerBase, AuthSessionControllerMixin {
  Future<void> _connectRealtimeHub() async {
    final token = api.accessToken;
    if (token == null || token.isEmpty) return;
    final hub = RealtimeHubService.instance;
    hub.onNotification = (_) {
      unawaitedIsolated('Alerts.wsRefresh', () => loadAlerts(pageSize: 25));
      notifyListeners();
    };
    hub.onGlucoseUpdate = (_) {
      unawaitedIsolated('Family.wsRefresh', loadFamily);
    };
    await hub.connect(accessToken: token);
    final familyId = family?['Id'] ?? family?['id'];
    final id = int.tryParse('$familyId') ?? 0;
    if (id > 0) await hub.joinFamily(id);
  }
  void _startFamilyAlertPolling() {
    _familyAlertPollTimer?.cancel();
    _familyAlertPollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!authenticated) return;
      if (AxiosInstance.warmupNetworkLock) return;
      unawaitedIsolated('Alerts.familyPoll', () => loadAlerts(pageSize: 25));
    });
  }
  void _stopFamilyAlertPolling() {
    _familyAlertPollTimer?.cancel();
    _familyAlertPollTimer = null;
  }
  Future<void> loadFamily() async {
    try {
      family = await api.getFamily();
      if (family != null) {
        final code = (family!['referralCode'] ?? family!['ReferralCode'])
            ?.toString()
            .trim();
        if (code != null && code.isNotEmpty) {
          referralCode = code;
        }
      }
      familyMembers = await api.getFamilyMembers();
      final familyId = family?['Id'] ?? family?['id'];
      final id = int.tryParse('$familyId') ?? 0;
      if (id > 0) {
        unawaitedIsolated(
          'RealtimeHub.joinFamily',
          () => RealtimeHubService.instance.joinFamily(id),
        );
      }
      notifyListeners();
    } catch (e, stack) {
      reportAppError('Family.load', e, stack);
    }
  }
  Future<void> createFamily() async {
    await _run(() async {
      await api.createFamily();
      await loadFamily();
    });
  }
  Future<void> joinFamily(String inviteCode) async {
    await _run(() async {
      await api.joinFamily(inviteCode.trim());
      await loadFamily();
    });
  }
  Future<void> leaveFamily() async {
    await _run(() async {
      await api.leaveFamily();
      family = null;
      familyMembers = [];
      notifyListeners();
    });
  }
  Future<void> updateFamilyThresholds({
    double? lowThreshold,
    double? highThreshold,
  }) async {
    await _run(() async {
      await api.updateFamilyThresholds(
        lowThreshold: lowThreshold,
        highThreshold: highThreshold,
      );
      await loadFamily();
    });
  }
  Future<void> setFamilyMemberAlerts(
    int memberUserId,
    bool receiveAlerts,
  ) async {
    await _run(() async {
      await api.setFamilyMemberAlerts(
        memberUserId,
        receiveAlerts: receiveAlerts,
      );
      await loadFamily();
    });
  }
  Future<void> removeFamilyMember(int memberUserId) async {
    await _run(() async {
      await api.removeFamilyMember(memberUserId);
      await loadFamily();
    });
  }
  Future<Map<String, dynamic>> getFamilyMemberReport(int memberUserId) async {
    return await api.getFamilyMemberReport(memberUserId);
  }
  Future<void> deleteFamily() async {
    await _run(() async {
      await api.deleteFamily();
      family = null;
      familyMembers = [];
      notifyListeners();
    });
  }
  Future<void> loadReports({String? startDate, String? endDate}) async {
    try {
      detailedReport = await api.getDetailedReport(
        startDate: startDate,
        endDate: endDate,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[AppController] Failed to load reports: $e');
    }
  }
  Future<void> loadAlerts({
    String? severity,
    String? alertType,
    int page = 1,
    int pageSize = 25,
    bool append = false,
  }) async {
    // Warm-up lock blocks /api/Alerts — skip instead of throwing noise.
    if (AxiosInstance.warmupNetworkLock) return;
    if (append) {
      if (alertsLoadingMore || !alertsHasMore) return;
      alertsLoadingMore = true;
      notifyListeners();
    }

    // Always load meal/water reminders for the Warning tab, even if API fails.
    final wellnessReminders = await WellnessReminderLog.list(
      clearedAt: _alertsClearedAt,
    );

    try {
      final pageData = await api.getAlertsPage(
        severity: severity,
        alertType: alertType,
        page: page,
        pageSize: pageSize,
      );
      final rawItems = pageData['items'];
      final fetchedAlerts = rawItems is List ? List<dynamic>.from(rawItems) : <dynamic>[];

      if (!append && alerts.isNotEmpty && fetchedAlerts.isNotEmpty) {
        final existingIds = alerts
            .map((a) => (a['Id'] ?? a['id'])?.toString())
            .whereType<String>()
            .toSet();

        for (final item in fetchedAlerts) {
          if (item is! Map) continue;
          final idStr = (item['Id'] ?? item['id'])?.toString();
          final isRead = item['isRead'] == 1 || item['isRead'] == true;
          if (idStr != null &&
              !existingIds.contains(idStr) &&
              !_notifiedAlertIds.contains(idStr) &&
              !isRead) {
            _notifiedAlertIds.add(idStr);
            final title =
                item['title'] ?? item['Title'] ?? 'Glucose Notification';
            final body =
                item['message'] ??
                item['Message'] ??
                'New glucose alert received';
            unawaited(
              NotificationService.instance.showLocalAlert(
                title: title.toString(),
                body: body.toString(),
                payload: 'alert:$idStr',
              ),
            );
          }
        }
      } else if (!append && fetchedAlerts.isNotEmpty) {
        for (final item in fetchedAlerts) {
          if (item is! Map) continue;
          final idStr = (item['Id'] ?? item['id'])?.toString();
          if (idStr != null) {
            _notifiedAlertIds.add(idStr);
          }
        }
      }

      final filtered = fetchedAlerts.where((item) {
        if (item is! Map) return false;
        final clearedAt = _alertsClearedAt;
        if (clearedAt == null) return true;
        final raw = item['timestamp'] ?? item['AlertTime'] ?? item['alertTime'];
        final when = DateTime.tryParse('$raw');
        if (when == null) return false;
        return when.toUtc().isAfter(clearedAt);
      }).toList();

      if (append) {
        final existingIds = alerts
            .map((a) => (a['Id'] ?? a['id'])?.toString())
            .whereType<String>()
            .toSet();
        for (final item in filtered) {
          final idStr = (item['Id'] ?? item['id'])?.toString();
          if (idStr == null || existingIds.add(idStr)) {
            alerts.add(item);
          }
        }
      } else {
        final merged = <dynamic>[
          ..._localGlucoseAlerts,
          ...wellnessReminders,
          ...filtered,
        ];
        final seen = <String>{};
        alerts = [
          for (final item in merged)
            if (item is Map &&
                seen.add('${item['id'] ?? item['Id'] ?? Object().hashCode}'))
              item,
        ];
      }
      alertsPage = page;
      alertsHasMore = pageData['hasMore'] == true;
      notifyListeners();
    } catch (e, stack) {
      reportAppError('Alerts.load', e, stack);
      if (!append) {
        // Still surface meal/water reminders under Warning.
        final merged = <dynamic>[
          ..._localGlucoseAlerts,
          ...wellnessReminders,
        ];
        final seen = <String>{};
        alerts = [
          for (final item in merged)
            if (item is Map &&
                seen.add('${item['id'] ?? item['Id'] ?? Object().hashCode}'))
              item,
        ];
        notifyListeners();
      }
    } finally {
      if (append) {
        alertsLoadingMore = false;
        notifyListeners();
      }
    }
  }
  Future<void> sendTestLocalNotification() async {
    await NotificationService.instance.showLocalAlert(
      title: 'CGM Test Alert',
      body: 'Your notification alerts are working properly!',
      payload: 'test:notification',
    );
  }
  Future<void> clearAlertHistory() async {
    try {
      await api.clearAlertHistory();
    } catch (e) {
      debugPrint('[AppController] Clear alert history API failed: $e');
    }
    final clearedAt = DateTime.now().toUtc();
    _alertsClearedAt = clearedAt;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('alerts_cleared_at', clearedAt.toIso8601String());
    alerts = [];
    _localGlucoseAlerts.clear();
    alertsHasMore = false;
    alertsPage = 1;
    await WellnessReminderLog.clear();
    notifyListeners();
  }
  Future<void> markAlertAsRead(int alertId) async {
    try {
      await api.markAlertRead(alertId);
      await loadAlerts();
    } catch (e) {
      debugPrint('[AppController] Failed to mark alert $alertId read: $e');
    }
  }
}
