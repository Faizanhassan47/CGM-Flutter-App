import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppConfig {
  const AppConfig._();

  static String apiBaseUrl = '';
  static String wsUrl = '';
  static String googleServerClientId = '';

  /// `local` or `live` — from `.env` `APP_ENV` (or `--dart-define=APP_ENV=live`).
  static String environment = 'local';

  static bool get isLive =>
      environment == 'live' || environment == 'production' || environment == 'prod';

  static bool get isLocal => !isLive;

  /// New-sensor heating / calibration window (default 120 min).
  /// Override in `.env` with `CGM_SENSOR_WARMUP_MINUTES=2` for local timing tests only.
  static int sensorWarmupMinutes = 120;

  /// BLE bind gate (0xE1 mV). Must stay at/under runtime low-battery (~2300);
  /// 2800 was rejecting healthy transmitters that read ~2500–2600 mV.
  static const int minBatteryMv = 2300;

  static const String defaultLanguage = String.fromEnvironment(
    'APP_DEFAULT_LANGUAGE',
    defaultValue: 'English',
  );

  /// Compile-time override: `flutter run --dart-define=APP_ENV=live`
  static const String _dartDefineEnv = String.fromEnvironment(
    'APP_ENV',
    defaultValue: '',
  );

  static Future<void> load() async {
    final raw = await rootBundle.loadString('.env');
    final values = <String, String>{};
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final split = trimmed.indexOf('=');
      if (split <= 0) continue;
      values[trimmed.substring(0, split).trim()] =
          trimmed.substring(split + 1).trim();
    }

    environment = _normalizeEnv(
      _dartDefineEnv.isNotEmpty
          ? _dartDefineEnv
          : (values['APP_ENV'] ?? values['CGM_ENV'] ?? 'local'),
    );

    // Explicit CGM_API_BASE_URL wins; else pick LIVE vs LOCAL from APP_ENV.
    var api = (values['CGM_API_BASE_URL'] ?? '').trim();
    var ws = (values['CGM_WS_URL'] ?? '').trim();
    if (api.isEmpty) {
      api = isLive
          ? (values['CGM_API_BASE_URL_LIVE'] ?? '').trim()
          : (values['CGM_API_BASE_URL_LOCAL'] ?? '').trim();
    }
    if (ws.isEmpty) {
      ws = isLive
          ? (values['CGM_WS_URL_LIVE'] ?? '').trim()
          : (values['CGM_WS_URL_LOCAL'] ?? '').trim();
    }

    final googleClient =
        values['GOOGLE_SERVER_CLIENT_ID'] ?? values['GOOGLE_CLIENT_ID'] ?? '';
    if (api.isEmpty) {
      throw StateError(
        isLive
            ? 'CGM_API_BASE_URL_LIVE (or CGM_API_BASE_URL) is missing from .env'
            : 'CGM_API_BASE_URL_LOCAL (or CGM_API_BASE_URL) is missing from .env',
      );
    }
    if (googleClient.isEmpty) {
      throw StateError(
        'GOOGLE_SERVER_CLIENT_ID (or GOOGLE_CLIENT_ID) is missing from .env',
      );
    }

    // Physical Android: "localhost" is the phone, not your PC.
    // Prefer CGM_DEV_HOST (LAN IP). Emulator uses 10.0.2.2. Skip on live.
    if (isLocal) {
      api = _resolveDevHost(api, values);
      ws = _resolveDevHost(ws.isEmpty ? api : ws, values);
    }

    String withSlash(String value) => value.endsWith('/') ? value : '$value/';
    apiBaseUrl = withSlash(api);
    wsUrl = withSlash(ws.isEmpty ? api : ws);
    googleServerClientId = googleClient;
    final warmupRaw = values['CGM_SENSOR_WARMUP_MINUTES'];
    if (warmupRaw != null && warmupRaw.isNotEmpty) {
      final parsed = int.tryParse(warmupRaw);
      if (parsed != null && parsed >= 0) sensorWarmupMinutes = parsed;
    }

    debugPrint(
      '[CONFIG] APP_ENV=$environment → API base URL: $apiBaseUrl',
    );

    // FGS / headless upload isolate reads this when the UI is gone.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('cgm_api_base_url', apiBaseUrl);
    } catch (_) {}
  }

  static String _normalizeEnv(String raw) {
    final v = raw.trim().toLowerCase();
    if (v == 'prod' || v == 'production' || v == 'live') return 'live';
    if (v == 'dev' || v == 'development' || v == 'local') return 'local';
    return v.isEmpty ? 'local' : v;
  }

  /// Rewrites localhost/127.0.0.1 for Android so Google auth (and all APIs)
  /// can reach the Node server on the development machine.
  static String _resolveDevHost(String url, Map<String, String> values) {
    if (url.isEmpty) return url;
    final lower = url.toLowerCase();
    final isLoopback =
        lower.contains('://localhost') || lower.contains('://127.0.0.1');
    if (!isLoopback) return url;

    // Production / release builds should not point at loopback.
    if (kReleaseMode) return url;

    try {
      if (!Platform.isAndroid) return url;
    } catch (_) {
      return url;
    }

    final lanHost = (values['CGM_DEV_HOST'] ?? values['CGM_LAN_HOST'] ?? '')
        .trim();
    if (lanHost.isNotEmpty) {
      return url
          .replaceAll('localhost', lanHost)
          .replaceAll('127.0.0.1', lanHost);
    }

    // Android emulator loopback to host machine.
    return url
        .replaceAll('localhost', '10.0.2.2')
        .replaceAll('127.0.0.1', '10.0.2.2');
  }
}
