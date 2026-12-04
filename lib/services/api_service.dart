import 'dart:convert';
import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../api/axios_instance.dart';
import '../core/constants/app_config.dart';
import '../core/constants/api_routes.dart';
import '../core/utils/app_error_report.dart';

/// Exception thrown for any API communication or validation errors.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.data});
  final String message;
  final int? statusCode;
  final Map<String, dynamic>? data;

  /// Nest ApiQueue `QUEUE_BUSY` (503) — lane wait queue was full.
  bool get isQueueBusy {
    if (_queueCode == 'QUEUE_BUSY') return true;
    if (statusCode != 503) return false;
    final lower = message.toLowerCase();
    return lower.contains('busy') ||
        lower.contains('try again') ||
        lower.contains('starting');
  }

  /// Nest Throttler `RATE_LIMITED` (429).
  bool get isRateLimited {
    if (_queueCode == 'RATE_LIMITED') return true;
    if (statusCode != 429) return false;
    final lower = message.toLowerCase();
    return lower.contains('too many') || lower.contains('rate');
  }

  /// Transient server pressure — safe to auto-retry with backoff.
  bool get isRetryablePressure => isQueueBusy || isRateLimited;

  /// Nest ApiQueue `QUEUE_TIMEOUT` (408) — lane HTTP timeout elapsed.
  bool get isQueueTimeout =>
      _queueCode == 'QUEUE_TIMEOUT' || statusCode == 408;

  String? get queueLane {
    final direct = data?['lane']?.toString();
    if (direct != null && direct.isNotEmpty) return direct;
    final nested = data?['message'];
    if (nested is Map) {
      final lane = nested['lane']?.toString();
      if (lane != null && lane.isNotEmpty) return lane;
    }
    return null;
  }

  /// Suggested backoff from the queue error body (ms).
  int? get retryAfterMs {
    final raw = data?['retryAfterMs'] ??
        (data?['message'] is Map ? (data!['message'] as Map)['retryAfterMs'] : null);
    if (raw is num) return raw.toInt();
    return int.tryParse('$raw');
  }

  String? get _queueCode {
    final direct = data?['code']?.toString();
    if (direct != null && direct.isNotEmpty) return direct;
    final nested = data?['message'];
    if (nested is Map) {
      final code = nested['code']?.toString();
      if (code != null && code.isNotEmpty) return code;
    }
    return null;
  }

  bool get requiresEmailVerification {
    if (data == null) return false;
    if (data!['requiresEmailVerification'] == true) return true;
    final nested = data!['message'];
    return nested is Map && nested['requiresEmailVerification'] == true;
  }

  String? get verificationEmail {
    final direct = data?['email']?.toString();
    if (direct != null && direct.isNotEmpty) return direct;
    final nested = data?['message'];
    if (nested is Map) {
      final email = nested['email']?.toString();
      if (email != null && email.isNotEmpty) return email;
    }
    return null;
  }

  @override
  String toString() => message;
}

/// Represents the active device and sensor ID binding stored locally.
class BackendBinding {
  const BackendBinding({
    required this.deviceId,
    required this.sensorId,
    this.session,
  });
  final int deviceId;
  final int sensorId;
  final Map<String, dynamic>? session;
}

/// Centralized API Service for the Circle CGM Flutter application.
/// Provides complete coverage for all backend endpoints:
/// - Authentication & Account Management
/// - User Profile
/// - CGM Devices & Bluetooth Hardware
/// - CGM Sensors & Calibration
/// - Glucose Sync, History & Statistics
/// - Alerts & Threshold Rules
/// - Clinical Reports (Detailed & AGP)
/// - Family & Caregiver Circle
/// - System Dictionaries, Articles & Notifications
class ApiService {
  ApiService({http.Client? client})
    : _client = client ?? AxiosInstance.client {
    debugPrint('[API] Backend base URL: ${AxiosInstance.baseUrl}');
    AxiosInstance.onAccessTokenUpdated = (token) {
      _accessToken = token;
      onAccessTokenUpdated?.call(token);
    };
  }

  final http.Client _client;
  static const FlutterSecureStorage _storage = kSecureStorage;

  String? _accessToken;
  String? _refreshToken;

  /// Current JWT for Socket.IO /hubs/glucose auth.
  String? get accessToken => _accessToken;

  /// Fired whenever a new access JWT is saved (login / refresh).
  void Function(String accessToken)? onAccessTokenUpdated;

  /// Headers for [Image.network] avatar loads against GET /api/Profile/picture.
  Map<String, String> get authImageHeaders => AxiosInstance.authHeaders;

  /// Authenticated avatar URL hosted by this API (works on LAN phones).
  String profilePictureDisplayUrl({Object? version}) {
    final uri = _uri(ApiRoutes.profilePicture, {
      'v': '${version ?? DateTime.now().millisecondsSinceEpoch}',
    });
    return uri.toString();
  }

  // ---------------------------------------------------------------------------
  // Core HTTP & URL Helpers
  // ---------------------------------------------------------------------------

  Uri _uri(String path, [Map<String, dynamic>? query]) =>
      AxiosInstance.resolve(path, query);

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> post(String path, Object body) =>
      _send('POST', path, body: body);

  Future<dynamic> put(String path, Object body) =>
      _send('PUT', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool retry = true,
    int queueAttempt = 1,
  }) async {
    try {
      final request = http.Request(method, _uri(path, query));
      request.headers.addAll({
        'Content-Type': 'application/json',
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
        if (_refreshToken != null && _refreshToken!.isNotEmpty)
          'Cookie': 'refreshToken=$_refreshToken',
      });
      if (body != null) request.body = jsonEncode(body);

      final streamed = await _client.send(request);
      final response = await http.Response.fromStream(streamed);

      // Access expired → refresh + update Users.AccessToken; do not log out.
      if (response.statusCode == 401 && retry && await _refresh()) {
        return _send(
          method,
          path,
          body: body,
          query: query,
          retry: false,
          queueAttempt: queueAttempt,
        );
      }

      try {
        return _handle(response);
      } on ApiException catch (e) {
        // Retry QUEUE_BUSY / RATE_LIMITED using server-suggested backoff.
        const maxQueueAttempts = 3;
        if (e.isRetryablePressure && queueAttempt < maxQueueAttempts) {
          final waitMs = e.retryAfterMs ?? (400 * queueAttempt);
          debugPrint(
            '[API] ${e.isRateLimited ? 'RATE_LIMITED' : 'QUEUE_BUSY'} on $path '
            'lane=${e.queueLane ?? '?'} '
            '(attempt $queueAttempt/$maxQueueAttempts) — retry in ${waitMs}ms',
          );
          await Future<void>.delayed(Duration(milliseconds: waitMs));
          return _send(
            method,
            path,
            body: body,
            query: query,
            retry: retry,
            queueAttempt: queueAttempt + 1,
          );
        }
        rethrow;
      }
    } on ApiException {
      rethrow;
    } catch (e, stack) {
      reportAppError('ApiService.$method $path', e, stack);
      throw ApiException(
        'Network error. Check your connection and try again.',
        data: {'cause': '$e'},
      );
    }
  }

  /// Public auth posts retry briefly on 503 — Hostinger wake + ApiQueue busy.
  Future<dynamic> _publicPost(String path, Object body) async {
    const maxAttempts = 6;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final response = await _client.post(
        _uri(path),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      final retryable = response.statusCode == 503 || response.statusCode == 429;
      if (!retryable || attempt == maxAttempts) {
        return _handle(response);
      }
      // Cold-start 503 is plain text ("Starting") — do not let JSON decode
      // abort the retry loop.
      final decoded = _tryDecode(response);
      final err = ApiException(
        _message(decoded, 'Server is waking up. Try again in a moment.'),
        statusCode: response.statusCode,
        data: decoded is Map ? _map(decoded) : null,
      );
      final waitMs = err.retryAfterMs ?? (900 * attempt);
      debugPrint(
        '[API] ${response.statusCode} on $path lane=${err.queueLane ?? '?'} '
        '(attempt $attempt/$maxAttempts) — retry in ${waitMs}ms',
      );
      await Future<void>.delayed(Duration(milliseconds: waitMs));
    }
    throw const ApiException(
      'Server is waking up. Try again in a moment.',
      statusCode: 503,
    );
  }

  Future<dynamic> _publicGet(String path, [Map<String, dynamic>? query]) async {
    final response = await _client.get(
      _uri(path, query),
      headers: const {'Content-Type': 'application/json'},
    );
    return _handle(response);
  }

  // ---------------------------------------------------------------------------
  // Session & Token Storage
  // ---------------------------------------------------------------------------

  Future<bool> restoreSession() async {
    try {
      await AxiosInstance.restoreTokens();
      _accessToken = AxiosInstance.accessToken;
      _refreshToken = AxiosInstance.refreshToken;
      if (_accessToken == null || _accessToken!.isEmpty) return false;
      // Do not hit GET /api/Profile here — me is cached locally after login
      // and refreshed only on Profile / Family / Setup screens.
      // Soft-check token via refresh when Axios already knows it's expired.
      if (AxiosInstance.accessToken == null ||
          AxiosInstance.accessToken!.isEmpty) {
        if (await _refresh()) return true;
        await _clearTokens();
        return false;
      }
      return true;
    } catch (e) {
      debugPrint('[API] Failed to restore session from secure storage: $e');
      // Keep tokens on transient errors — do not force logout.
      return _accessToken != null && _accessToken!.isNotEmpty;
    }
  }

  /// Fast path for notification actions — tokens only, no profile network call.
  Future<bool> restoreTokensOnly() async {
    try {
      final ok = await AxiosInstance.restoreTokens();
      _accessToken = AxiosInstance.accessToken;
      _refreshToken = AxiosInstance.refreshToken;
      return ok;
    } catch (e) {
      debugPrint('[API] Failed to restore tokens: $e');
      return false;
    }
  }

  Future<bool> _refresh() async {
    final ok = await AxiosInstance.refreshAccessToken();
    if (!ok) return false;
    _accessToken = AxiosInstance.accessToken;
    _refreshToken = AxiosInstance.refreshToken;
    return true;
  }

  Future<void> _saveTokens(String access, String refresh) async {
    await AxiosInstance.persistTokens(access: access, refresh: refresh);
    _accessToken = access;
    _refreshToken = refresh;
  }

  Future<void> _clearTokens() async {
    await AxiosInstance.clearPersistedTokens();
    _accessToken = null;
    _refreshToken = null;
  }

  // ===========================================================================
  // 1. AUTHENTICATION & ACCOUNT APIS
  // ===========================================================================

  /// Standard email & password login.
  Future<Map<String, dynamic>> login(String email, String password) async {
    final response = await _client
        .post(
          _uri(ApiRoutes.authLogin),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'email': email,
            'password': password,
            'rememberMe': true,
            'deviceInfo': 'Circle Flutter CGM',
          }),
        )
        .timeout(const Duration(seconds: 20));
    final data = _decode(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _message(data, 'Login failed.'),
        statusCode: response.statusCode,
        data: data is Map ? _map(data) : null,
      );
    }
    await _saveTokens('${data['accessToken']}', '${data['refreshToken']}');
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Social OAuth login (Google, Apple, etc.).
  Future<Map<String, dynamic>> socialLogin({
    required String provider,
    required String idToken,
    String? fullName,
    String? photoUrl,
  }) async {
    final data = await _publicPost(ApiRoutes.authSocial, {
      'provider': provider,
      'idToken': idToken,
      if (fullName != null && fullName.isNotEmpty) 'fullName': fullName,
      if (photoUrl != null && photoUrl.trim().isNotEmpty) 'photoUrl': photoUrl.trim(),
      'deviceInfo': 'Circle Flutter CGM',
    });
    await _saveTokens('${data['accessToken']}', '${data['refreshToken']}');
    return data is Map<String, dynamic> ? data : <String, dynamic>{};
  }

  /// Start email/password signup (sends OTP). The Users row is created only
  /// after [verifyEmail] succeeds — no auth tokens until then.
  Future<Map<String, dynamic>> register(
    String fullName,
    String email,
    String password, {
    String? phoneNumber,
    String? dateOfBirth,
    String? gender,
    String preferredGlucoseUnit = 'mg/dL',
  }) async {
    final data = await _publicPost(ApiRoutes.authRegister, {
      'fullName': fullName,
      'email': email,
      'password': password,
      if (phoneNumber?.trim().isNotEmpty == true)
        'phoneNumber': phoneNumber!.trim(),
      if (dateOfBirth?.trim().isNotEmpty == true)
        'dateOfBirth': dateOfBirth!.trim(),
      if (gender?.trim().isNotEmpty == true) 'gender': gender!.trim(),
      'preferredGlucoseUnit': preferredGlucoseUnit,
      // Lets backend assign Users.Role = User for mobile signups.
      'deviceInfo': 'Circle Flutter CGM',
    });
    final map = _map(data);
    final access = map['accessToken']?.toString();
    final refresh = map['refreshToken']?.toString();
    if (access != null &&
        access.isNotEmpty &&
        refresh != null &&
        refresh.isNotEmpty) {
      await _saveTokens(access, refresh);
    }
    return map;
  }

  /// Confirm signup email with the 6-digit code (issues auth tokens).
  Future<Map<String, dynamic>> verifyEmail({
    required String email,
    required String code,
  }) async {
    final data = await _publicPost(ApiRoutes.authVerifyEmail, {
      'email': email,
      'code': code,
      // Lets backend assign Users.Role = User for mobile signups.
      'deviceInfo': 'Circle Flutter CGM',
    });
    final map = _map(data);
    await _saveTokens('${map['accessToken']}', '${map['refreshToken']}');
    return map;
  }

  /// Resend signup email verification code.
  Future<void> resendEmailVerification(String email) => _publicPost(
        ApiRoutes.authResendVerification,
        {'email': email},
      ).then((_) {});

  /// Send password reset verification code to email.
  Future<Map<String, dynamic>> forgotPassword(String email) async {
    final res = await _publicPost(ApiRoutes.authForgotPassword, {
      'email': email,
    });
    return res is Map<String, dynamic> ? res : <String, dynamic>{};
  }

  /// Verify 6-digit password reset code.
  Future<Map<String, dynamic>> verifyResetCode({
    required String email,
    required String code,
  }) async {
    final res = await _publicPost(ApiRoutes.authVerifyResetCode, {
      'email': email,
      'code': code,
    });
    return _map(res);
  }

  /// Reset password using verification token or code.
  Future<void> resetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    await _publicPost(ApiRoutes.authResetPassword, {
      'email': email,
      // Backend accepts OTP code or verified reset token under any of these keys.
      'code': token,
      'token': token,
      'tokenOrCode': token,
      'newPassword': newPassword,
    });
  }

  /// Change password for currently authenticated user.
  Future<Map<String, dynamic>> changePassword({
    String? currentPassword,
    required String newPassword,
  }) async {
    final res = await post(ApiRoutes.authChangePassword, {
      if (currentPassword != null && currentPassword.isNotEmpty)
        'currentPassword': currentPassword,
      'newPassword': newPassword,
    });
    final map = res is Map<String, dynamic> ? res : <String, dynamic>{};
    final access = map['accessToken']?.toString();
    final refresh = map['refreshToken']?.toString();
    if (access != null &&
        access.isNotEmpty &&
        refresh != null &&
        refresh.isNotEmpty) {
      await _saveTokens(access, refresh);
    }
    return map;
  }

  /// Logout current session and revoke tokens.
  Future<void> logout() async {
    try {
      await post(ApiRoutes.authLogout, const {});
    } catch (_) {}
    await _clearTokens();
  }

  /// Permanently delete the user\'s account.
  Future<void> deleteAccount() async {
    await delete(ApiRoutes.authAccount);
    await _clearTokens();
  }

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

  // ===========================================================================
  // 3. CGM DEVICES APIS
  // ===========================================================================

  /// Registers a physical CGM device and returns its record.
  Future<Map<String, dynamic>> registerDevice({
    required String deviceName,
    required String deviceType,
    required String deviceModel,
    required String serialNumber,
    required String bleDeviceName,
    int? batteryVoltageMv,
    String? firmwareVersion,
  }) async {
    final res = await post(ApiRoutes.devicesRegister, {
      'deviceName': deviceName,
      'deviceType': deviceType,
      'deviceModel': deviceModel,
      'serialNumber': serialNumber,
      'bleDeviceName': bleDeviceName,
      if (batteryVoltageMv != null) 'batteryVoltageMv': batteryVoltageMv,
      if (firmwareVersion != null) 'firmwareVersion': firmwareVersion,
    });
    return _map(res);
  }

  /// Fetches registered devices for the current user.
  Future<List<dynamic>> getDevices() async {
    final res = await get(ApiRoutes.devices);
    return res is List ? res : [];
  }

  /// Fetches a specific device by ID.
  Future<Map<String, dynamic>> getDevice(int id) async {
    final res = await get(ApiRoutes.deviceById(id));
    return _map(res);
  }

  /// Updates status of a device (e.g. Active, Inactive, Disconnected).
  Future<void> updateDeviceStatus(int id, String status) async {
    await put(ApiRoutes.deviceStatus(id), {'status': status});
  }

  /// Activates a device & starts sensor session, saving IDs to secure storage.
  ///
  /// If [bluetoothName]/serial already exists in CGMDevices (`isKnownDevice`),
  /// warm-up is skipped (no Home cooldown). New BLE ids get the full countdown
  /// and a `sensor_sessions` warm-up row.
  Future<BackendBinding> activateDevice({
    required String deviceSerial,
    required String sensorSerial,
    required String form,
    required String bluetoothName,
    int? batteryMv,
  }) async {
    final device = await registerDevice(
      deviceName: 'Circle CGM',
      deviceType: form == 'half' ? 'Reusable' : 'Disposable',
      deviceModel: form == 'half' ? 'G-B' : 'G-AA',
      serialNumber: deviceSerial,
      bleDeviceName: bluetoothName,
      batteryVoltageMv: batteryMv,
    );

    final deviceId = _int(device['id']);
    if (deviceId == null) {
      throw const ApiException('Server did not return a device ID.');
    }

    final knownBle = device['isKnownDevice'] == true ||
        '${device['isKnownDevice']}'.toLowerCase() == 'true';
    final warmupMins = knownBle ? 0 : AppConfig.sensorWarmupMinutes;

    final sensor = await startSensor(
      deviceId: deviceId,
      sensorIdentifier: sensorSerial,
      warmupMinutes: warmupMins,
      skipWarmup: knownBle,
    );

    final sensorId = _int(sensor['id']);
    if (sensorId == null) {
      throw const ApiException('Server did not return a sensor ID.');
    }

    // Prefer nested sensor_sessions payload; otherwise create/reuse explicitly.
    var session = sensor['session'];
    if (session is! Map) {
      try {
        session = await activateSensorSession(
          sensorId: sensorSerial,
          skipWarmup: knownBle,
        );
      } catch (_) {
        session = null;
      }
    }
    if (session is Map) {
      sensor['session'] = Map<String, dynamic>.from(session);
    }

    await _storage.write(key: 'backend_device_id', value: '$deviceId');
    await _storage.write(key: 'backend_sensor_id', value: '$sensorId');
    return BackendBinding(
      deviceId: deviceId,
      sensorId: sensorId,
      session: session is Map ? Map<String, dynamic>.from(session) : null,
    );
  }

  /// Reads stored backend device and sensor binding.
  Future<BackendBinding?> storedBinding() async {
    final deviceId = int.tryParse(
      await _storage.read(key: 'backend_device_id') ?? '',
    );
    final sensorId = int.tryParse(
      await _storage.read(key: 'backend_sensor_id') ?? '',
    );
    return deviceId == null || sensorId == null
        ? null
        : BackendBinding(deviceId: deviceId, sensorId: sensorId);
  }

  Future<void> cacheBinding({
    required int deviceId,
    required int sensorId,
  }) async {
    await _storage.write(key: 'backend_device_id', value: '$deviceId');
    await _storage.write(key: 'backend_sensor_id', value: '$sensorId');
  }

  /// Deactivates and deletes the active device and sensor session.
  Future<void> deactivateDevice() async {
    final binding = await storedBinding();
    if (binding == null) return;
    try {
      await stopSensor();
    } catch (_) {}
    try {
      await delete(ApiRoutes.deviceById(binding.deviceId));
    } catch (_) {}
    await _storage.delete(key: 'backend_device_id');
    await _storage.delete(key: 'backend_sensor_id');
  }

  Future<void> clearBackendBinding() async {
    await _storage.delete(key: 'backend_device_id');
    await _storage.delete(key: 'backend_sensor_id');
  }

  // ===========================================================================
  // 4. CGM SENSORS APIS
  // ===========================================================================

  /// Start a new sensor session.
  Future<Map<String, dynamic>> startSensor({
    required int deviceId,
    required String sensorIdentifier,
    int? warmupMinutes,
    bool skipWarmup = false,
    int lifespanDays = 14,
  }) async {
    final mins = skipWarmup
        ? 0
        : (warmupMinutes ?? AppConfig.sensorWarmupMinutes);
    final res = await post(ApiRoutes.sensorsStart, {
      'deviceId': deviceId,
      'sensorIdentifier': sensorIdentifier,
      'warmupMinutes': mins,
      'skipWarmup': skipWarmup || mins == 0,
      'lifespanDays': lifespanDays,
    });
    return _map(res);
  }

  /// Get active sensor for current user.
  Future<Map<String, dynamic>?> getActiveSensor() async {
    try {
      final res = await get(ApiRoutes.sensorsActive);
      return res is Map<String, dynamic> ? res : null;
    } catch (_) {
      return null;
    }
  }

  /// Stop sensor session.
  Future<void> stopSensor({int? sensorId}) async {
    await post(ApiRoutes.sensorsStop, {
      if (sensorId != null) 'sensorId': sensorId,
    });
  }

  /// Calibrate sensor with reference blood glucose measurement.
  Future<void> calibrateSensor({
    required int sensorId,
    required double referenceGlucose,
    required String unit,
  }) async {
    await post(ApiRoutes.sensorsCalibrate, {
      'sensorId': sensorId,
      'referenceGlucose': referenceGlucose,
      'unit': unit,
    });
  }

  // ===========================================================================
  // 4b. SENSOR SESSIONS (warm-up clock in sensor_sessions)
  // ===========================================================================

  /// Start or reuse a warm-up session for [sensorId] (hardware serial).
  Future<Map<String, dynamic>> activateSensorSession({
    required String sensorId,
    bool replace = true,
    bool skipWarmup = false,
  }) async {
    final res = await post(ApiRoutes.sensorActivate, {
      'sensorId': sensorId,
      'replace': replace,
      'skipWarmup': skipWarmup,
    });
    return _map(res);
  }

  /// Current warming_up / active session for the signed-in user.
  Future<Map<String, dynamic>?> getSensorSession() async {
    try {
      final res = await get(ApiRoutes.sensorSession);
      return res is Map<String, dynamic> ? res : null;
    } catch (_) {
      return null;
    }
  }

  /// Mark warm-up complete after [warmupEndsAt] **and** BLE readiness.
  Future<Map<String, dynamic>> markSensorSessionReady({
    required int id,
    bool bleReady = true,
  }) async {
    final res = await post(ApiRoutes.sensorReady, {
      'id': id,
      'bleReady': bleReady,
    });
    return _map(res);
  }

  /// Permanent early removal after multi-step client confirmation.
  Future<Map<String, dynamic>> permanentlyUnpairSensor({
    required String confirmPhrase,
    required bool acknowledgeCannotRepair,
    required bool acknowledgeLifeLost,
    required bool acknowledgeMonitoringStops,
    required bool acknowledgeReplacementRequired,
    String? reason,
  }) async {
    final res = await post(ApiRoutes.sensorUnpair, {
      'confirmPhrase': confirmPhrase,
      'acknowledgeCannotRepair': acknowledgeCannotRepair,
      'acknowledgeLifeLost': acknowledgeLifeLost,
      'acknowledgeMonitoringStops': acknowledgeMonitoringStops,
      'acknowledgeReplacementRequired': acknowledgeReplacementRequired,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
    return _map(res);
  }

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
  Future<Map<String, dynamic>> getGlucoseHistory({
    int page = 1,
    int pageSize = 100,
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
    final query = <String, dynamic>{
      'page': page,
      'pageSize': limit ?? pageSize,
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
        'pageSize': limit ?? pageSize,
        'totalCount': res.length,
        'totalPages': 1,
        'hasMore': false,
      };
    }
    return _map(res);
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
    return _map(res);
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
    return _map(res);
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
    return _map(res);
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

  // ===========================================================================
  // 8. FAMILY & CAREGIVER CIRCLE APIS
  // ===========================================================================

  /// Fetch current family circle details.
  Future<Map<String, dynamic>?> getFamily() async {
    try {
      final res = await get(ApiRoutes.family);
      return res is Map<String, dynamic> ? res : null;
    } catch (_) {
      return null;
    }
  }

  /// Fetch members in current family circle.
  Future<List<dynamic>> getFamilyMembers() async {
    try {
      final res = await get(ApiRoutes.familyMembers);
      return res is List ? res : [];
    } catch (_) {
      return [];
    }
  }

  /// Create a new family circle.
  Future<Map<String, dynamic>> createFamily() async {
    final res = await post(ApiRoutes.familyCreate, const {});
    return _map(res);
  }

  /// Join existing family circle with referral code.
  Future<void> joinFamily(String inviteCode) async {
    await post(ApiRoutes.familyJoin, {'referralCode': inviteCode});
  }

  /// Leave family circle.
  Future<void> leaveFamily() async {
    await post(ApiRoutes.familyLeave, const {});
  }

  /// Delete/dissolve entire family circle (for owner/admin).
  Future<void> deleteFamily() async {
    await delete(ApiRoutes.family);
  }

  /// Remove member from family circle.
  Future<void> removeFamilyMember(int memberId) async {
    await delete(ApiRoutes.familyMember(memberId));
  }

  /// Update family member role.
  Future<void> updateFamilyMemberRole(int memberId, String role) async {
    await put(ApiRoutes.familyMemberRole(memberId), {'role': role});
  }

  /// Update family circle alert thresholds (Low and High glucose).
  Future<void> updateFamilyThresholds({
    double? lowThreshold,
    double? highThreshold,
  }) async {
    await put(ApiRoutes.familyThresholds, {
      if (lowThreshold != null) 'lowThreshold': lowThreshold,
      if (highThreshold != null) 'highThreshold': highThreshold,
    });
  }

  /// Update alert preference for a specific family member (admin can add/remove notifications).
  Future<void> setFamilyMemberAlerts(
    int memberUserId, {
    required bool receiveAlerts,
  }) async {
    await put(ApiRoutes.familyMemberAlerts(memberUserId), {
      'receiveAlerts': receiveAlerts,
    });
  }

  /// Get specific family member's weekly report summary.
  Future<Map<String, dynamic>> getFamilyMemberReport(int memberUserId) async {
    final res = await get(ApiRoutes.familyMemberReportSummary(memberUserId));
    return _map(res);
  }

  // ===========================================================================
  // 9. DICTIONARIES, ARTICLES & SYSTEM APIS
  // ===========================================================================

  /// Check latest application version.
  Future<Map<String, dynamic>> getLatestAppVersion() async {
    final res = await _publicGet(ApiRoutes.appVersionLatest);
    return _map(res);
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

  /// Register push notification device token (FCM / APNs).
  Future<void> registerPushNotificationToken({
    required String token,
    required String platform,
    bool enabled = true,
  }) async {
    try {
      await post(ApiRoutes.notificationEndpoints, {
        'channel': 'Push',
        'address': token,
        'enabled': enabled,
      });
    } catch (e) {
      debugPrint('[API] registerPushNotificationToken warning: $e');
    }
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

  // Health & Lifestyle API. Event IDs are generated by the caller so retries are idempotent.
  Future<Map<String, dynamic>> getWellnessReminders() async =>
      _map(await get(ApiRoutes.wellnessReminders));

  Future<Map<String, dynamic>> updateWellnessReminders(
    Map<String, dynamic> settings,
  ) async => _map(await put(ApiRoutes.wellnessReminders, settings));
  Future<Map<String, dynamic>> createMealReminderSchedule(
    Map<String, dynamic> schedule,
  ) async => _map(await post(ApiRoutes.wellnessReminderSchedules, schedule));
  Future<Map<String, dynamic>> updateMealReminderSchedule(
    int id,
    Map<String, dynamic> schedule,
  ) async => _map(
    await _send('PATCH', ApiRoutes.wellnessReminderSchedule(id), body: schedule),
  );
  Future<void> deleteMealReminderSchedule(int id) async =>
      delete(ApiRoutes.wellnessReminderSchedule(id));

  Future<Map<String, dynamic>> getWellnessToday({
    String? startUtc,
    String? endUtc,
  }) async => _map(
    await get(
      ApiRoutes.wellnessToday,
      query: {
        if (startUtc != null) 'startUtc': startUtc,
        if (endUtc != null) 'endUtc': endUtc,
      },
    ),
  );

  Future<Map<String, dynamic>> createMeal(Map<String, dynamic> meal) async =>
      _map(await post(ApiRoutes.wellnessMeals, meal));
  Future<Map<String, dynamic>> getMeals({
    String? from,
    String? to,
    int page = 1,
  }) async => _map(
    await get(
      ApiRoutes.wellnessMeals,
      query: {
        if (from != null) 'from': from,
        if (to != null) 'to': to,
        'page': page,
      },
    ),
  );
  Future<Map<String, dynamic>> updateMeal(
    int id,
    Map<String, dynamic> meal,
  ) async => _map(await _send('PATCH', ApiRoutes.wellnessMeal(id), body: meal));
  Future<void> deleteMeal(int id) async => delete(ApiRoutes.wellnessMeal(id));
  Future<Map<String, dynamic>> getMealGlucose(int id) async =>
      _map(await get(ApiRoutes.wellnessMealGlucose(id)));
  Future<Map<String, dynamic>> createWater(Map<String, dynamic> water) async =>
      _map(await post(ApiRoutes.wellnessWater, water));
  Future<List<dynamic>> getWater({String? from, String? to}) async {
    final data = await get(
      ApiRoutes.wellnessWater,
      query: {if (from != null) 'from': from, if (to != null) 'to': to},
    );
    return _asList(data);
  }

  Future<void> deleteWater(int id) async => delete(ApiRoutes.wellnessWaterById(id));
  Future<List<dynamic>> getActivities({String? from, String? to}) async {
    final data = await get(
      ApiRoutes.wellnessActivities,
      query: {if (from != null) 'from': from, if (to != null) 'to': to},
    );
    return _asList(data);
  }
  Future<Map<String, dynamic>> createActivity(
    Map<String, dynamic> activity,
  ) async => _map(await post(ApiRoutes.wellnessActivities, activity));
  Future<void> deleteActivity(int id) async =>
      delete(ApiRoutes.wellnessActivity(id));

  // ===========================================================================
  // Internal Response Parsers
  // ===========================================================================

  dynamic _handle(http.Response response) {
    final data = _decode(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _message(data, 'Request failed.'),
        statusCode: response.statusCode,
        data: data is Map ? _map(data) : null,
      );
    }
    return data;
  }

  dynamic _decode(http.Response response) {
    if (response.body.trim().isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(response.body);
    } catch (_) {
      // Nest bootstrap returns plain text "Starting" / "Startup failed: ..."
      // before the JSON API is ready — surface that instead of a decode error.
      final plain = response.body.trim();
      if (response.statusCode == 503 && plain.isNotEmpty) {
        final waking = plain.toLowerCase().contains('starting');
        throw ApiException(
          waking
              ? 'Server is waking up. Try again in a moment.'
              : plain,
          statusCode: response.statusCode,
        );
      }
      throw ApiException(
        'Server returned invalid JSON.',
        statusCode: response.statusCode,
      );
    }
  }

  /// Best-effort decode for retry decisions (never throws).
  dynamic _tryDecode(http.Response response) {
    if (response.body.trim().isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(response.body);
    } catch (_) {
      return <String, dynamic>{'message': response.body.trim()};
    }
  }

  static String _message(dynamic data, String fallback) {
    if (data is! Map) return fallback;
    final message = data['message'] ?? data['error'] ?? data['title'];
    if (message is List) {
      return message.map((e) => '$e').where((e) => e.isNotEmpty).join(' | ');
    }
    if (message is Map) {
      final nested = message['message'] ?? message['error'];
      if (nested != null && '$nested'.trim().isNotEmpty) return '$nested';
    }
    if (message != null && '$message'.trim().isNotEmpty) return '$message';
    return fallback;
  }

  static Map<String, dynamic> _map(dynamic value) => value is Map
      ? value.map((k, v) => MapEntry('$k', v))
      : <String, dynamic>{};

  static List<dynamic> _asList(dynamic value) {
    if (value is List) return value;
    if (value is Map) {
      final items = value['items'] ?? value['data'] ?? value['results'];
      if (items is List) return items;
    }
    return const [];
  }

  static int? _int(dynamic value) =>
      value is num ? value.toInt() : int.tryParse('$value');
}

/// Backward compatibility alias so existing references to [NodeApi] work seamlessly.
typedef NodeApi = ApiService;
