import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/app_error_report.dart';

/// Local persistence for the active [sensor_sessions] warm-up clock.
///
/// Countdown is computed from [warmupEndsAt] — never by polling the API.
/// While the warm-up screen is showing, the app locks the network to Auth
/// login / signup / logout only; offer **Log out** on that screen so the user
/// can leave without waiting for the timer (see SensorWarmupScreen).
class SensorSessionStore {
  SensorSessionStore._();

  static const _sessionKey = 'sensor_session_json';
  static const _accountKey = 'sensor_session_account';

  /// True when a stored session still has warm-up time left (local clock).
  static bool hasActiveCountdown(Map<String, dynamic>? session) =>
      isWarmingUp(session);

  /// Saves the session returned by activate / getSession.
  static Future<void> save(
    Map<String, dynamic> session, {
    String? accountId,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sessionKey, jsonEncode(session));
      final account = (accountId ?? '').trim().toLowerCase();
      if (account.isNotEmpty) {
        await prefs.setString(_accountKey, account);
      }
    } catch (e, stack) {
      reportAppError('SensorSessionStore.save', e, stack);
    }
  }

  static Future<Map<String, dynamic>?> load({String? accountId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final account = (accountId ?? '').trim().toLowerCase();
      final storedAccount =
          (prefs.getString(_accountKey) ?? '').trim().toLowerCase();
      // Require account match — do not hand a legacy unscoped session to
      // another login (that caused the warm-up timer on no-sensor accounts).
      if (account.isNotEmpty && storedAccount != account) {
        return null;
      }
      final raw = prefs.getString(_sessionKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (e, stack) {
      reportAppError('SensorSessionStore.load', e, stack);
    }
    return null;
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_sessionKey);
      await prefs.remove(_accountKey);
    } catch (e, stack) {
      reportAppError('SensorSessionStore.clear', e, stack);
    }
  }

  static DateTime? activatedAt(Map<String, dynamic>? session) {
    if (session == null) return null;
    final raw = session['activatedAt'] ?? session['activated_at'];
    return DateTime.tryParse('$raw')?.toUtc();
  }

  static DateTime? warmupEndsAt(Map<String, dynamic>? session) {
    if (session == null) return null;
    final raw = session['warmupEndsAt'] ?? session['warmup_ends_at'];
    final parsed = DateTime.tryParse('$raw')?.toUtc();
    if (parsed != null) return parsed;

    // Fallback from API remainingSeconds (absolute wall clock preferred).
    final rem = session['remainingSeconds'] ?? session['remaining_seconds'];
    if (rem is num && rem > 0) {
      return DateTime.now().toUtc().add(Duration(seconds: rem.round()));
    }
    return null;
  }

  /// Remaining warm-up duration from wall clock (UTC).
  static Duration remaining(Map<String, dynamic>? session) {
    final ends = warmupEndsAt(session);
    if (ends == null) return Duration.zero;
    final left = ends.difference(DateTime.now().toUtc());
    return left.isNegative ? Duration.zero : left;
  }

  static bool isWarmingUp(Map<String, dynamic>? session) {
    if (session == null) return false;
    final status = '${session['status'] ?? ''}'.toLowerCase();
    if (status == 'active' || status == 'ended') return false;
    return remaining(session) > Duration.zero;
  }

  /// Normalize BLE MAC / serial for matching CGMDevices rows.
  static String normalizeBleKey(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw.replaceAll(RegExp(r'[^a-fA-F0-9]'), '').toUpperCase();
  }

  /// True when [session] sensor_id matches a stored device BLE/serial.
  static bool matchesDeviceBle(
    Map<String, dynamic>? session,
    Map<String, dynamic>? device,
  ) {
    if (session == null || device == null) return false;
    final sessionKey = normalizeBleKey(
      '${session['sensorId'] ?? session['sensor_id'] ?? ''}',
    );
    if (sessionKey.isEmpty) return false;
    final serial = normalizeBleKey('${device['serialNumber'] ?? ''}');
    final ble = normalizeBleKey('${device['bleDeviceName'] ?? ''}');
    return sessionKey == serial || sessionKey == ble;
  }
}
