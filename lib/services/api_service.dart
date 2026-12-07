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

part '../api/pages/auth_api.dart';
part '../api/pages/profile_api.dart';
part '../api/pages/sensor_api.dart';
part '../api/pages/glucose_api.dart';
part '../api/pages/alerts_api.dart';
part '../api/pages/reports_api.dart';
part '../api/pages/family_api.dart';
part '../api/pages/wellness_api.dart';
part '../api/pages/notifications_api.dart';
part '../api/pages/system_api.dart';

/// Exception thrown for any API communication or validation errors.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.data});
  final String message;
  final int? statusCode;
  final Map<String, dynamic>? data;

  /// Maps socket / DNS failures to a user-facing message (BASE_URL may be fine).
  static String networkMessageFor(Object error) {
    final raw = '$error'.toLowerCase();
    if (raw.contains('failed host lookup') ||
        raw.contains('no address associated with hostname') ||
        raw.contains('name resolution') ||
        raw.contains('errno = 7')) {
      return 'No internet on this phone (DNS failed). '
          'Turn on Wi‑Fi or mobile data, then try again.';
    }
    if (raw.contains('network is unreachable') ||
        raw.contains('socketexception') ||
        raw.contains('connection refused') ||
        raw.contains('connection reset') ||
        raw.contains('timed out') ||
        raw.contains('timeout')) {
      return 'Network error. Check Wi‑Fi / mobile data and try again.';
    }
    return 'Network error. Check your connection and try again.';
  }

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

/// Abstract contract used by domain-method mixins.
///
/// Mixins declare `on ApiServiceBase` instead of `on ApiService` to avoid the
/// circular-interface-inheritance error that arises when a mixin's `on`
/// constraint names a class that already `with`-applies that same mixin.
/// [ApiService] extends this class and satisfies every abstract member.
abstract class ApiServiceBase {
  http.Client get _client;
  String? get _accessToken;

  // ignore: unused_element_parameter
  Uri _uri(String path, [Map<String, dynamic>? query]);

  // ignore: unused_element_parameter
  Future<dynamic> get(String path, {Map<String, dynamic>? query});
  Future<dynamic> post(String path, Object body);
  Future<dynamic> put(String path, Object body);
  Future<dynamic> delete(String path);

  Future<dynamic> _send(
    String method,
    String path, {
    // ignore: unused_element_parameter
    Object? body,
    // ignore: unused_element_parameter
    Map<String, dynamic>? query,
    // ignore: unused_element_parameter
    bool retry = true,
    // ignore: unused_element_parameter
    int queueAttempt = 1,
  });

  Future<dynamic> _publicPost(String path, Object body);
  // ignore: unused_element_parameter
  Future<dynamic> _publicGet(String path, [Map<String, dynamic>? query]);

  Future<void> _saveTokens(String access, String refresh);
  Future<void> _clearTokens();

  dynamic _handle(http.Response response);
  dynamic _decode(http.Response response);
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
///
/// Domain methods are split into part-file mixins under lib/api/pages/:
///   AuthApiMixin        → auth_api.dart
///   ProfileApiMixin     → profile_api.dart
///   SensorApiMixin      → sensor_api.dart
///   GlucoseApiMixin     → glucose_api.dart
///   AlertsApiMixin      → alerts_api.dart
///   ReportsApiMixin     → reports_api.dart
///   FamilyApiMixin      → family_api.dart
///   WellnessApiMixin    → wellness_api.dart
///   NotificationsApiMixin → notifications_api.dart
///   SystemApiMixin      → system_api.dart
class ApiService
    extends ApiServiceBase
    with
        AuthApiMixin,
        ProfileApiMixin,
        SensorApiMixin,
        GlucoseApiMixin,
        AlertsApiMixin,
        ReportsApiMixin,
        FamilyApiMixin,
        WellnessApiMixin,
        NotificationsApiMixin,
        SystemApiMixin {
  ApiService({http.Client? client})
    : _client = client ?? AxiosInstance.client {
    debugPrint('[API] Backend base URL: ${AxiosInstance.baseUrl}');
    AxiosInstance.onAccessTokenUpdated = (token) {
      _accessToken = token;
      onAccessTokenUpdated?.call(token);
    };
  }

  @override
  final http.Client _client;
  static const FlutterSecureStorage _storage = kSecureStorage;

  @override
  String? _accessToken;
  String? _refreshToken;

  /// Current JWT for Socket.IO /hubs/glucose auth.
  String? get accessToken => _accessToken;

  /// Fired whenever a new access JWT is saved (login / refresh).
  void Function(String accessToken)? onAccessTokenUpdated;

  /// Warm-up network lock lives on [AxiosInstance.warmupNetworkLock] so every
  /// request through the shared client is gated in one place.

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

  @override
  Uri _uri(String path, [Map<String, dynamic>? query]) =>
      AxiosInstance.resolve(path, query);

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  @override
  Future<dynamic> post(String path, Object body) =>
      _send('POST', path, body: body);

  @override
  Future<dynamic> put(String path, Object body) =>
      _send('PUT', path, body: body);

  @override
  Future<dynamic> delete(String path) => _send('DELETE', path);

  @override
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
        // Retry QUEUE_BUSY only. Global 429 (express-rate-limit) must NOT be
        // retried quickly — each retry burns the shared IP quota further.
        const maxQueueAttempts = 3;
        if (e.isQueueBusy && queueAttempt < maxQueueAttempts) {
          final waitMs = e.retryAfterMs ?? (400 * queueAttempt);
          debugPrint(
            '[API] QUEUE_BUSY on $path lane=${e.queueLane ?? '?'} '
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
        if (e.isRateLimited) {
          debugPrint(
            '[API] RATE_LIMITED on $path — not retrying (global IP budget)',
          );
        }
        rethrow;
      }
    } on ApiException {
      rethrow;
    } on AxiosWarmupLockException catch (e) {
      throw ApiException(e.message, statusCode: 423);
    } catch (e, stack) {
      reportAppError('ApiService.$method $path', e, stack);
      throw ApiException(
        ApiException.networkMessageFor(e),
        data: {'cause': '$e'},
      );
    }
  }

  /// Public auth posts retry briefly on 503 — Hostinger wake + ApiQueue busy.
  /// Never retry global/auth 429 — that burns the shared IP budget further.
  @override
  Future<dynamic> _publicPost(String path, Object body) async {
    const maxAttempts = 6;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      final response = await _client.post(
        _uri(path),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      // Only cold-start / overload 503 is worth retrying. 429 must fail fast.
      if (response.statusCode != 503 || attempt == maxAttempts) {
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
        '[API] 503 on $path lane=${err.queueLane ?? '?'} '
        '(attempt $attempt/$maxAttempts) — retry in ${waitMs}ms',
      );
      await Future<void>.delayed(Duration(milliseconds: waitMs));
    }
    throw const ApiException(
      'Server is waking up. Try again in a moment.',
      statusCode: 503,
    );
  }

  @override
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

  @override
  Future<void> _saveTokens(String access, String refresh) async {
    await AxiosInstance.persistTokens(access: access, refresh: refresh);
    _accessToken = access;
    _refreshToken = refresh;
  }

  @override
  Future<void> _clearTokens() async {
    await AxiosInstance.clearPersistedTokens();
    _accessToken = null;
    _refreshToken = null;
  }

  // ===========================================================================
  // Internal Response Parsers
  // ===========================================================================

  @override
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

  @override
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
