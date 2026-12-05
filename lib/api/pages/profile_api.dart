part of '../../services/api_service.dart';

/// User Profile API methods for [ApiService].
mixin ProfileApiMixin on ApiServiceBase {
  // ===========================================================================
  // 2. USER PROFILE APIS
  // ===========================================================================

  /// Fetch user profile details.
  Future<Map<String, dynamic>> getProfile() async {
    final res = await get(ApiRoutes.profile);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Ask the backend-only CGM diet assistant.
  Future<String> askDietAssistant(String message) async {
    final res = await post(ApiRoutes.dietAssistantChat, {'message': message});
    return (res is Map ? res['answer'] : null)?.toString() ??
        'No answer was returned.';
  }

  /// Update user profile.
  Future<Map<String, dynamic>> updateProfile({
    required String fullName,
    String? phoneNumber,
    String? dateOfBirth,
    String? gender,
    String? preferredGlucoseUnit,
    String? language,
    double? targetLow,
    double? targetHigh,
    double? urgentLowThreshold,
    double? urgentHighThreshold,
    String? bedTime,
    String? wakeTime,
    double? nightLowThreshold,
    double? nightHighThreshold,
    bool? nightAlertsEnabled,
    bool? pushNotificationsEnabled,
    bool? criticalGlucoseAlertsEnabled,
  }) async {
    final res = await put(ApiRoutes.profile, {
      'fullName': fullName,
      if (phoneNumber != null) 'phoneNumber': phoneNumber,
      if (dateOfBirth != null) 'dateOfBirth': dateOfBirth,
      if (gender != null) 'gender': gender,
      if (preferredGlucoseUnit != null)
        'preferredGlucoseUnit': preferredGlucoseUnit,
      if (language != null) 'language': language,
      if (targetLow != null) 'targetLow': targetLow,
      if (targetHigh != null) 'targetHigh': targetHigh,
      if (urgentLowThreshold != null) 'urgentLowThreshold': urgentLowThreshold,
      if (urgentHighThreshold != null)
        'urgentHighThreshold': urgentHighThreshold,
      if (bedTime != null) 'bedTime': bedTime,
      if (wakeTime != null) 'wakeTime': wakeTime,
      if (nightLowThreshold != null) 'nightLowThreshold': nightLowThreshold,
      if (nightHighThreshold != null) 'nightHighThreshold': nightHighThreshold,
      if (nightAlertsEnabled != null) 'nightAlertsEnabled': nightAlertsEnabled,
      if (pushNotificationsEnabled != null)
        'pushNotificationsEnabled': pushNotificationsEnabled,
      if (criticalGlucoseAlertsEnabled != null)
        'criticalGlucoseAlertsEnabled': criticalGlucoseAlertsEnabled,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Uploads user avatar photo directly to iDrive e2 S3 via backend endpoint.
  Future<Map<String, dynamic>> uploadProfilePicture(
    List<int> bytes,
    String filename, {
    String contentType = 'image/jpeg',
  }) async {
    final request = http.MultipartRequest('POST', _uri(ApiRoutes.profilePicture));
    if (_accessToken != null) {
      request.headers['Authorization'] = 'Bearer $_accessToken';
    }
    final lower = filename.toLowerCase();
    final mime = contentType.isNotEmpty
        ? contentType
        : lower.endsWith('.png')
            ? 'image/png'
            : lower.endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg';
    final safeName = lower.endsWith('.png') ||
            lower.endsWith('.jpg') ||
            lower.endsWith('.jpeg') ||
            lower.endsWith('.webp')
        ? filename
        : 'avatar.jpg';
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: safeName,
        contentType: MediaType.parse(mime),
      ),
    );
    final streamed = await _client.send(request);
    final response = await http.Response.fromStream(streamed);
    final res = _handle(response);
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }
}
