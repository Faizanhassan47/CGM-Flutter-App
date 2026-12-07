import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'circle_local_media_store.dart';

/// User low/high/urgent thresholds from login, stored under Circle Media/Data
/// so offline BLE alerts use the same targets without Profile API.
class GlucoseThresholdsStore {
  GlucoseThresholdsStore._();

  static final GlucoseThresholdsStore instance = GlucoseThresholdsStore._();

  static const fileName = 'glucose_thresholds.json';

  Future<void> save({
    required String accountId,
    required Map<String, dynamic> thresholds,
  }) async {
    final account = accountId.trim().toLowerCase();
    if (account.isEmpty) return;
    try {
      final file = await CircleLocalMediaStore.instance.file(fileName);
      final payload = <String, dynamic>{
        'accountId': account,
        'thresholds': thresholds,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[GlucoseThresholds] save failed: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> load({required String accountId}) async {
    final account = accountId.trim().toLowerCase();
    if (account.isEmpty) return null;
    try {
      final file = await CircleLocalMediaStore.instance.file(fileName);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty || raw.trim() == '{}') return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final stored = '${map['accountId'] ?? ''}'.trim().toLowerCase();
      if (stored != account) return null;
      final t = map['thresholds'];
      if (t is! Map) return null;
      return Map<String, dynamic>.from(t);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[GlucoseThresholds] load failed: $e');
      }
      return null;
    }
  }

  Future<void> clear({String? accountId}) async {
    try {
      final file = await CircleLocalMediaStore.instance.file(fileName);
      if (!await file.exists()) return;
      final account = (accountId ?? '').trim().toLowerCase();
      if (account.isNotEmpty) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty && raw.trim() != '{}') {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final stored =
                '${decoded['accountId'] ?? ''}'.trim().toLowerCase();
            if (stored.isNotEmpty && stored != account) return;
          }
        }
      }
      await file.writeAsString('{}', flush: true);
    } catch (_) {}
  }
}
