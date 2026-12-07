import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'circle_local_media_store.dart';

/// Last Home glucose card sample, stored as JSON under Circle Media/Data
/// (account-scoped) — not SharedPreferences.
class HomeLastReadingStore {
  HomeLastReadingStore._();

  static final HomeLastReadingStore instance = HomeLastReadingStore._();

  static const fileName = 'home_last_reading.json';
  static const _legacyReadingKey = 'home_last_reading_json';
  static const _legacyAccountKey = 'home_last_reading_account';

  Future<void> save(GlucoseSample sample, {required String accountId}) async {
    final account = accountId.trim().toLowerCase();
    if (account.isEmpty || sample.value == null) return;
    final payload = <String, dynamic>{
      'accountId': account,
      'sample': sample.toMap(),
      'savedAt': DateTime.now().toUtc().toIso8601String(),
    };
    final body = jsonEncode(payload);
    try {
      final file = await CircleLocalMediaStore.instance.file(fileName);
      await file.writeAsString(body, flush: true);
    } catch (e) {
      // Denied path (e.g. Android/media/com.circle) — re-probe fallbacks once.
      CircleLocalMediaStore.instance.invalidate();
      try {
        final file = await CircleLocalMediaStore.instance.file(fileName);
        await file.writeAsString(body, flush: true);
      } catch (e2) {
        if (kDebugMode) {
          debugPrint('[HomeLastReading] save failed: $e2');
        }
      }
    }
  }

  Future<GlucoseSample?> load({required String accountId}) async {
    final account = accountId.trim().toLowerCase();
    if (account.isEmpty) return null;
    try {
      await _migrateLegacyIfNeeded();
      final file = await CircleLocalMediaStore.instance.file(fileName);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final storedAccount =
          '${map['accountId'] ?? ''}'.trim().toLowerCase();
      if (storedAccount != account) return null;
      final sampleRaw = map['sample'];
      if (sampleRaw is! Map) return null;
      return GlucoseSample.fromMap(
        Map<Object?, Object?>.from(sampleRaw),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HomeLastReading] load failed: $e');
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
        if (raw.trim().isNotEmpty) {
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

  Future<void> _migrateLegacyIfNeeded() async {
    try {
      final file = await CircleLocalMediaStore.instance.file(fileName);
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty && raw.trim() != '{}') return;
      }
      final prefs = await SharedPreferences.getInstance();
      final legacyRaw = prefs.getString(_legacyReadingKey);
      final legacyAccount =
          (prefs.getString(_legacyAccountKey) ?? '').trim().toLowerCase();
      if (legacyRaw == null || legacyRaw.isEmpty || legacyAccount.isEmpty) {
        return;
      }
      final decoded = jsonDecode(legacyRaw);
      if (decoded is! Map) return;
      final payload = <String, dynamic>{
        'accountId': legacyAccount,
        'sample': Map<String, dynamic>.from(decoded),
        'savedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
      await prefs.remove(_legacyReadingKey);
      await prefs.remove(_legacyAccountKey);
      if (kDebugMode) {
        debugPrint('[HomeLastReading] migrated prefs → Circle/Media/Data');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[HomeLastReading] migrate failed: $e');
      }
    }
  }
}
