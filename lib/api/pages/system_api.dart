part of '../../services/api_service.dart';

/// System Dictionaries, Articles & Hardware Log API methods for [ApiService].
mixin SystemApiMixin on ApiServiceBase {
  // ===========================================================================
  // 9. DICTIONARIES, ARTICLES & SYSTEM APIS
  // ===========================================================================

  /// Check latest application version.
  Future<Map<String, dynamic>> getLatestAppVersion() async {
    final res = await _publicGet(ApiRoutes.appVersionLatest);
    return ApiService._map(res);
  }

  /// Fetch educational health articles.
  Future<List<dynamic>> getArticles() async {
    final res = await _publicGet(ApiRoutes.articles);
    return res is List ? res : [];
  }

  /// Fetch food dictionary items.
  Future<List<dynamic>> getFoodDictionary() async {
    final res = await _publicGet(ApiRoutes.dictionariesFoods);
    return res is List ? res : [];
  }

  /// Fetch insulin types dictionary.
  Future<List<dynamic>> getInsulinDictionary() async {
    final res = await _publicGet(ApiRoutes.dictionariesInsulins);
    return res is List ? res : [];
  }

  /// Fetch mood types dictionary.
  Future<List<dynamic>> getMoodDictionary() async {
    final res = await _publicGet(ApiRoutes.dictionariesMoods);
    return res is List ? res : [];
  }

  /// Log phone hardware specifications into PhoneHardwareLogs table.
  Future<void> logPhoneHardware({
    String? deviceModel,
    String? osVersion,
    String? bluetoothMacAddress,
    String? platform,
    String? appVersion,
  }) async {
    try {
      await post(ApiRoutes.deviceHardwareLog, {
        if (deviceModel != null) 'deviceModel': deviceModel,
        if (osVersion != null) 'osVersion': osVersion,
        if (bluetoothMacAddress != null)
          'bluetoothMacAddress': bluetoothMacAddress,
        if (platform != null) 'platform': platform,
        if (appVersion != null) 'appVersion': appVersion,
      });
    } catch (_) {
      // Non-critical background telemetry
    }
  }
}
