import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Local cache for the signed-in user ("me") profile.
///
/// Populated once at login / account create, then reused across the app.
/// Network refresh is intentional only on Profile / Family / setup screens.
class MeStore {
  MeStore._();

  static const _key = 'me_profile_v1';

  static Future<Map<String, dynamic>?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(Map<String, dynamic> data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(data));
    } catch (_) {}
  }

  static Future<void> merge(Map<String, dynamic> patch) async {
    final current = await load() ?? <String, dynamic>{};
    current.addAll(patch);
    await save(current);
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  static bool isActive(Map<String, dynamic>? data) {
    if (data == null) return true;
    if (data.containsKey('isActive')) return data['isActive'] == true;
    return true;
  }
}
