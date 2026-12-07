part of '../../services/api_service.dart';

/// Clinical Reports API methods for [ApiService].
mixin ReportsApiMixin on ApiServiceBase {
  // ===========================================================================
  // 7. CLINICAL REPORTS APIS
  // ===========================================================================

  /// Fetch detailed clinical report (Time in Range, Variability, GMI).
  Future<Map<String, dynamic>> getDetailedReport({
    String? startDate,
    String? endDate,
  }) async {
    final query = <String, dynamic>{
      if (startDate != null) 'startDate': startDate,
      if (endDate != null) 'endDate': endDate,
    };
    final res = await get(
      ApiRoutes.reportsDetailed,
      query: query.isEmpty ? null : query,
    );
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Fetch Ambulatory Glucose Profile (AGP) report data.
  Future<Map<String, dynamic>> getAgpReport({
    String? startDate,
    String? endDate,
  }) async {
    final query = <String, dynamic>{
      if (startDate != null) 'startDate': startDate,
      if (endDate != null) 'endDate': endDate,
    };
    final res = await get(
      ApiRoutes.reportsAgp,
      query: query.isEmpty ? null : query,
    );
    return ApiService._map(res);
  }

  /// Fetch Overnight Sleep Glucose Analysis (TIR, Dawn Phenomenon, Nocturnal Hypos).
  Future<Map<String, dynamic>> getOvernightReport({
    int? targetUserId,
    String? date,
  }) async {
    final query = <String, dynamic>{
      if (targetUserId != null) 'targetUserId': targetUserId,
      if (date != null) 'date': date,
    };
    final res = await get(
      ApiRoutes.reportsOvernight,
      query: query.isEmpty ? null : query,
    );
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }
}
