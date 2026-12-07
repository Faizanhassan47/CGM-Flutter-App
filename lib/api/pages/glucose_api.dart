part of '../../services/api_service.dart';

/// Glucose Measurements & Sync API methods for [ApiService].
mixin GlucoseApiMixin on ApiServiceBase {
  // ===========================================================================
  // 5. GLUCOSE MEASUREMENTS & SYNC APIS
  // ===========================================================================

  /// Bulk upload/sync glucose readings from SDK or offline cache.
  Future<void> uploadGlucose(
    int sensorId,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isNotEmpty) {
      await post(ApiRoutes.glucoseSyncBulk, {
        'sensorId': sensorId,
        'measurements': rows,
      });
    }
  }

  /// Save / upsert one reading (Home Live path). Uses MeasurementDto field names.
  Future<void> saveMeasurement({
    required int sensorId,
    required double glucoseValue,
    required String measurementTime,
    int? sequenceNumber,
    double? we1CurrentNa,
    double? deviceTemperatureC,
    int? batteryVoltageMv,
    String? receivedAt,
    String? source,
  }) async {
    await post(ApiRoutes.glucoseMeasurement, {
      'sensorId': sensorId,
      'glucoseValue': glucoseValue,
      'measurementTime': measurementTime,
      if (sequenceNumber != null) 'sequenceNumber': sequenceNumber,
      if (we1CurrentNa != null) 'we1CurrentNa': we1CurrentNa,
      if (deviceTemperatureC != null)
        'deviceTemperatureC': deviceTemperatureC,
      if (batteryVoltageMv != null) 'batteryVoltageMv': batteryVoltageMv,
      if (receivedAt != null) 'receivedAt': receivedAt,
      if (source != null) 'source': source,
    });
  }

  /// Fetch historical glucose readings with server-side pagination + filters.
  /// Default [pageSize] is 50 (History "Load more" page).
  Future<Map<String, dynamic>> getGlucoseHistory({
    int page = 1,
    int pageSize = 50,
    int? limit,
    int? hours,
    int? days,
    int? sensorId,
    String? startUtc,
    String? endUtc,
    String? startDate,
    String? endDate,
    double? minMg,
    double? maxMg,
  }) async {
    final size = limit ?? pageSize;
    final query = <String, dynamic>{
      'page': page,
      'pageSize': size,
      if (hours != null) 'hours': hours,
      if (days != null) 'days': days,
      if (sensorId != null) 'sensorId': sensorId,
      if (startUtc != null) 'startUtc': startUtc,
      if (endUtc != null) 'endUtc': endUtc,
      if (startDate != null) 'startDate': startDate,
      if (endDate != null) 'endDate': endDate,
      if (minMg != null) 'minMg': minMg,
      if (maxMg != null) 'maxMg': maxMg,
    };
    final res = await get(ApiRoutes.glucoseHistory, query: query);
    if (res is List) {
      return {
        'items': res,
        'page': page,
        'pageSize': size,
        'totalCount': res.length,
        'totalPages': 1,
        'hasMore': false,
        'nextPage': null,
      };
    }
    final map = ApiService._map(res);
    // Normalize paging flags so History UI can rely on them.
    final items = map['items'];
    final itemCount = items is List ? items.length : 0;
    final total = ApiService._int(map['totalCount']) ?? itemCount;
    final pageNum = ApiService._int(map['page']) ?? page;
    final pageSz = ApiService._int(map['pageSize']) ?? size;
    final explicitHasMore = map['hasMore'];
    final hasMore = explicitHasMore == true ||
        explicitHasMore == 1 ||
        explicitHasMore == 'true' ||
        map['nextPage'] != null ||
        (pageNum * pageSz < total && itemCount >= pageSz);
    return {
      ...map,
      'hasMore': hasMore,
      'totalCount': total,
      'page': pageNum,
      'pageSize': pageSz,
      'nextPage': hasMore ? (ApiService._int(map['nextPage']) ?? pageNum + 1) : null,
    };
  }

  /// Fetch glucose statistical summary (TIR, Average, eA1c).
  Future<Map<String, dynamic>> getGlucoseSummary({
    int? days,
    int? hours,
    int? sensorId,
    String? startUtc,
    String? endUtc,
    String? startDate,
    String? endDate,
  }) async {
    final query = <String, dynamic>{
      if (days != null) 'days': days,
      if (hours != null) 'hours': hours,
      if (sensorId != null) 'sensorId': sensorId,
      if (startUtc != null) 'startUtc': startUtc,
      if (endUtc != null) 'endUtc': endUtc,
      if (startDate != null) 'startDate': startDate,
      if (endDate != null) 'endDate': endDate,
    };
    final res = await get(
      ApiRoutes.glucoseSummary,
      query: query.isEmpty ? {'days': 1} : query,
    );
    return ApiService._map(res);
  }

  /// Fetch most recent glucose sample.
  Future<Map<String, dynamic>?> getLatestGlucose() async {
    try {
      final res = await get(ApiRoutes.glucoseLatest);
      return res is Map<String, dynamic> ? res : null;
    } catch (_) {
      return null;
    }
  }
}
