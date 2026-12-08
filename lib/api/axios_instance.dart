import 'dart:convert';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../core/constants/app_config.dart';
import '../core/utils/app_error_report.dart';
import '../services/logging_http_client.dart';
import 'endpoints.dart';

/// Thrown when [AxiosInstance.warmupNetworkLock] blocks a non-auth request.
class AxiosWarmupLockException implements Exception {
  const AxiosWarmupLockException([
    this.message =
        'Network paused during sensor warm-up. You can log out or wait.',
  ]);
  final String message;
  @override
  String toString() => message;
}

/// Shared HTTP client for Circle CGM APIs (Dart equivalent of `axios.create()`).
///
/// Base URL is **never hardcoded**. After [AppConfig.load], it follows `.env`:
/// - `APP_ENV=local` → `CGM_API_BASE_URL_LOCAL` (+ `CGM_DEV_HOST` on Android)
/// - `APP_ENV=live`  → `CGM_API_BASE_URL_LIVE`
/// Optional `CGM_API_BASE_URL` override wins if set.
///
/// On **401**, refreshes via [Endpoints.refreshToken] (relative path only).
/// Does **not** log out. Backend updates `Users.AccessToken` and sets a
/// `refreshToken` cookie; this client also stores refresh JWT securely and
/// sends it as a `Cookie` header on mobile.
///
/// **Warm-up lock:** set [warmupNetworkLock] while SensorWarmupScreen is up.
/// Every request through [client] / [get]/[post]/[put]/[delete]/[send] is
/// gated here — do not duplicate the check in page API mixins.
class AxiosInstance {
  AxiosInstance._();

  static final http.Client _client =
      _WarmupLockClient(LoggingHttpClient(http.Client()));
  static const FlutterSecureStorage _storage = kSecureStorage;

  static const _accessKey = 'aima_access_token';
  static const _refreshKey = 'aima_refresh_token';
  static const _refreshCookieName = 'refreshToken';

  static String? _accessToken;
  static String? _refreshToken;
  static Future<bool>? _refreshInFlight;

  /// Optional hook when access JWT is rotated (Socket.IO, etc.).
  static void Function(String accessToken)? onAccessTokenUpdated;

  /// When true (Sensor Warm-up screen): only listed Auth routes may run.
  static bool warmupNetworkLock = false;

  /// Normalize `api/Auth/login`, `/api/Auth/login?x=1` → `api/auth/login`.
  static String _normalizePath(String path) {
    var p = path.trim().toLowerCase();
    final scheme = p.indexOf('://');
    if (scheme >= 0) {
      try {
        p = Uri.parse(path.trim()).path.toLowerCase();
      } catch (_) {}
    }
    if (p.startsWith('/')) p = p.substring(1);
    final q = p.indexOf('?');
    if (q >= 0) p = p.substring(0, q);
    return p;
  }

  /// Warm-up allowlist — Auth + live glucose so Home/History/DB stay current.
  static bool isWarmupAllowedPath(String path) {
    final p = _normalizePath(path);
    final allowed = <String>[
      Endpoints.register.path,
      Endpoints.social.path,
      Endpoints.login.path,
      Endpoints.refreshToken.path,
      Endpoints.logout.path,
      Endpoints.logoutAll.path,
      Endpoints.glucoseMeasurement.path,
      Endpoints.glucoseSyncBulk.path,
      Endpoints.glucoseHistory.path,
      Endpoints.glucoseSummary.path,
      Endpoints.glucoseLatest.path,
      Endpoints.sensorsActive.path,
      Endpoints.notificationEndpoints.path,
      // Server UTC remaining — required so phone clock cannot skip warm-up.
      Endpoints.sensorSession.path,
      Endpoints.sensorReady.path,
    ].map(_normalizePath);
    for (final a in allowed) {
      if (p == a || p.startsWith('$a/')) return true;
    }
    return false;
  }

  static void assertWarmupAllowed(String path) {
    if (!warmupNetworkLock) return;
    if (isWarmupAllowedPath(path)) return;
    debugPrint('[Axios] blocked during sensor warm-up: $path');
    throw const AxiosWarmupLockException();
  }

  static void assertWarmupAllowedUri(Uri uri) {
    assertWarmupAllowed(uri.path);
  }

  /// Underlying client (logging + warm-up lock). Prefer [get]/[post]/etc.
  static http.Client get client => _client;

  static String? get accessToken => _accessToken;
  static String? get refreshToken => _refreshToken;

  /// `local` / `live` from `.env` `APP_ENV`.
  static String get environment => AppConfig.environment;

  /// Dynamic base URL from `.env` via [AppConfig] (local or live).
  static String get baseUrl {
    final raw = AppConfig.apiBaseUrl.trim();
    if (raw.isEmpty) {
      throw StateError(
        'AxiosInstance: API base URL is empty. '
        'Set APP_ENV=local|live and CGM_API_BASE_URL_LOCAL / _LIVE in .env, '
        'then call AppConfig.load() before API calls.',
      );
    }
    return raw.endsWith('/') ? raw : '$raw/';
  }

  static Map<String, String> get defaultHeaders => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (_accessToken != null && _accessToken!.isNotEmpty)
          'Authorization': 'Bearer $_accessToken',
        if (_refreshToken != null && _refreshToken!.isNotEmpty)
          'Cookie': '$_refreshCookieName=$_refreshToken',
      };

  /// Auth headers for [Image.network] / multipart without JSON content-type.
  static Map<String, String> get authHeaders => {
        if (_accessToken != null && _accessToken!.isNotEmpty)
          'Authorization': 'Bearer $_accessToken',
      };

  static void setToken(String? accessToken) {
    _accessToken = accessToken;
    if (kDebugMode && accessToken != null && accessToken.isNotEmpty) {
      debugPrint('[Axios] access token set (${accessToken.length} chars)');
    }
  }

  static void setRefreshToken(String? refreshToken) {
    _refreshToken = refreshToken;
  }

  static void clearToken() {
    _accessToken = null;
    _refreshToken = null;
  }

  static Future<void> persistTokens({
    required String access,
    required String refresh,
  }) async {
    _accessToken = access;
    _refreshToken = refresh;
    try {
      await Future.wait([
        _storage.write(key: _accessKey, value: access),
        _storage.write(key: _refreshKey, value: refresh),
      ]);
    } catch (e, stack) {
      reportAppError('Axios.persistTokens', e, stack);
    }
    if (access.isNotEmpty) {
      try {
        onAccessTokenUpdated?.call(access);
      } catch (e, stack) {
        reportAppError('Axios.onAccessTokenUpdated', e, stack);
      }
    }
  }

  static Future<void> clearPersistedTokens() async {
    _accessToken = null;
    _refreshToken = null;
    try {
      await Future.wait([
        _storage.delete(key: _accessKey),
        _storage.delete(key: _refreshKey),
      ]);
    } catch (e, stack) {
      reportAppError('Axios.clearPersistedTokens', e, stack);
    }
  }

  static Future<bool> restoreTokens() async {
    try {
      _accessToken = await _storage.read(key: _accessKey);
      _refreshToken = await _storage.read(key: _refreshKey);
      return _accessToken != null && _accessToken!.isNotEmpty;
    } catch (e, stack) {
      reportAppError('Axios.restoreTokens', e, stack);
      return false;
    }
  }

  /// Joins a relative API path with the dynamic `.env` base URL.
  /// Pass only paths like `api/Auth/login` — never a full host URL.
  static Uri resolve(String path, [Map<String, dynamic>? query]) {
    var clean = path.trim();
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      throw ArgumentError(
        'AxiosInstance.resolve expects a relative path, not a full URL: $path. '
        'Host comes from .env (APP_ENV → CGM_API_BASE_URL_LOCAL / _LIVE).',
      );
    }
    if (clean.startsWith('/')) clean = clean.substring(1);
    final uri = Uri.parse(baseUrl).resolve(clean);
    if (query == null || query.isEmpty) return uri;
    return uri.replace(
      queryParameters: query.map((k, v) => MapEntry(k, '$v')),
    );
  }

  /// Refresh access JWT. Returns true if a new access token was stored.
  /// Does **not** clear the session on failure — caller decides logout.
  static Future<bool> refreshAccessToken() async {
    if (_refreshInFlight != null) return _refreshInFlight!;
    _refreshInFlight = _doRefresh();
    try {
      return await _refreshInFlight!;
    } finally {
      _refreshInFlight = null;
    }
  }

  static Future<bool> _doRefresh() async {
    final refresh = _refreshToken;
    if (refresh == null || refresh.isEmpty) {
      debugPrint('[Axios] refresh skipped — no refresh token');
      return false;
    }
    try {
      final response = await _client.post(
        resolve(Endpoints.refreshToken.path),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Cookie': '$_refreshCookieName=$refresh',
        },
        body: jsonEncode({'refreshToken': refresh}),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint(
          '[Axios] refresh failed HTTP ${response.statusCode} — session kept',
        );
        return false;
      }
      final data = jsonDecode(response.body);
      if (data is! Map) return false;
      final access = '${data['accessToken'] ?? ''}';
      final nextRefresh = '${data['refreshToken'] ?? refresh}';
      if (access.isEmpty) return false;
      await persistTokens(access: access, refresh: nextRefresh);
      debugPrint('[Axios] access token refreshed (Users.AccessToken updated)');
      return true;
    } catch (e, stack) {
      reportAppError('Axios.refresh', e, stack);
      return false;
    }
  }

  static Map<String, String> _headers({
    bool auth = true,
    Map<String, String>? headers,
  }) {
    if (!auth) {
      return {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        ...?headers,
      };
    }
    return {...defaultHeaders, ...?headers};
  }

  static Future<http.Response> _withAutoRefresh(
    Future<http.Response> Function() send, {
    bool retry = true,
  }) async {
    try {
      final response = await send();
      if (response.statusCode != 401 || !retry) return response;
      final ok = await refreshAccessToken();
      if (!ok) return response;
      return await send();
    } catch (e, stack) {
      reportAppError('Axios.request', e, stack);
      rethrow;
    }
  }

  static Future<http.Response> get(
    String path, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
    bool autoRefresh = true,
    bool auth = true,
  }) {
    assertWarmupAllowed(path);
    return _withAutoRefresh(
      () => _client.get(
        resolve(path, query),
        headers: _headers(auth: auth, headers: headers),
      ),
      retry: autoRefresh && auth,
    );
  }

  static Future<http.Response> post(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
    bool autoRefresh = true,
    bool auth = true,
  }) {
    assertWarmupAllowed(path);
    return _withAutoRefresh(
      () => _client.post(
        resolve(path, query),
        headers: _headers(auth: auth, headers: headers),
        body: body == null ? null : jsonEncode(body),
      ),
      retry: autoRefresh && auth,
    );
  }

  static Future<http.Response> put(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
    bool autoRefresh = true,
    bool auth = true,
  }) {
    assertWarmupAllowed(path);
    return _withAutoRefresh(
      () => _client.put(
        resolve(path, query),
        headers: _headers(auth: auth, headers: headers),
        body: body == null ? null : jsonEncode(body),
      ),
      retry: autoRefresh && auth,
    );
  }

  static Future<http.Response> delete(
    String path, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
    bool autoRefresh = true,
    bool auth = true,
  }) {
    assertWarmupAllowed(path);
    return _withAutoRefresh(
      () => _client.delete(
        resolve(path, query),
        headers: _headers(auth: auth, headers: headers),
      ),
      retry: autoRefresh && auth,
    );
  }

  static Future<http.StreamedResponse> send(http.BaseRequest request) {
    assertWarmupAllowedUri(request.url);
    request.headers.addAll({
      ...authHeaders,
      if (_refreshToken != null && _refreshToken!.isNotEmpty)
        'Cookie': '$_refreshCookieName=$_refreshToken',
      if (!request.headers.containsKey('Content-Type') &&
          request is! http.MultipartRequest)
        'Content-Type': 'application/json',
    });
    return _client.send(request);
  }
}

/// Intercepts every [http.Client.send] used by ApiService / Axios helpers.
class _WarmupLockClient extends http.BaseClient {
  _WarmupLockClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    AxiosInstance.assertWarmupAllowedUri(request.url);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
