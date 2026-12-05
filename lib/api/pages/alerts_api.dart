part of '../../services/api_service.dart';

/// Alerts & Threshold Rules API methods for [ApiService].
mixin AlertsApiMixin on ApiServiceBase {
  // ===========================================================================
  // 6. ALERTS & THRESHOLD RULES APIS
  // ===========================================================================

  /// Fetch alerts with optional filters + pagination.
  Future<Map<String, dynamic>> getAlertsPage({
    String? severity,
    String? alertType,
    bool? unreadOnly,
    int page = 1,
    int pageSize = 25,
  }) async {
    final query = <String, dynamic>{
      'page': page,
      'pageSize': pageSize,
      if (severity != null) 'severity': severity,
      if (alertType != null) 'alertType': alertType,
      if (unreadOnly != null) 'unreadOnly': unreadOnly.toString(),
    };
    final res = await get(ApiRoutes.alerts, query: query);
    if (res is List) {
      return {
        'items': res,
        'page': page,
        'pageSize': pageSize,
        'totalCount': res.length,
        'totalPages': 1,
        'hasMore': false,
      };
    }
    return ApiService._map(res);
  }

  /// Compatibility helper — returns items only.
  Future<List<dynamic>> getAlerts({
    String? severity,
    String? alertType,
    bool? unreadOnly,
    int page = 1,
    int pageSize = 25,
  }) async {
    final pageData = await getAlertsPage(
      severity: severity,
      alertType: alertType,
      unreadOnly: unreadOnly,
      page: page,
      pageSize: pageSize,
    );
    final items = pageData['items'];
    return items is List ? items : const [];
  }

  /// Mark specific alert as read.
  Future<void> markAlertRead(int alertId) async {
    await put(ApiRoutes.alertRead(alertId), const {});
  }

  Future<void> clearAlertHistory() async {
    await _send('DELETE', ApiRoutes.alertsHistory);
  }

  /// Fetch user-configured alert threshold rules.
  Future<List<dynamic>> getAlertRules() async {
    final res = await get(ApiRoutes.alertRules);
    return res is List ? res : [];
  }

  /// Save or update alert threshold rules.
  Future<void> saveAlertRule({
    required String ruleType,
    required double thresholdValue,
    required bool isEnabled,
    String? severity,
  }) async {
    await post(ApiRoutes.alertRules, {
      'ruleType': ruleType,
      'thresholdValue': thresholdValue,
      'isEnabled': isEnabled,
      if (severity != null) 'severity': severity,
    });
  }
}
