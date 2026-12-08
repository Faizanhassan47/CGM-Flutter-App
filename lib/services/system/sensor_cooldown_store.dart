import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/utils/warmup_trusted_clock.dart';
import 'circle_local_media_store.dart';

/// Persists login `sensorCooldown` / `sensorSession` under Circle Media/Data
/// so offline reopen can route to the 2h cooldown screen without the network.
///
/// Cooldown end is decided by [WarmupTrustedClock] (monotonic), not phone
/// wall clock — advancing the clock cannot clear this file early.
class SensorCooldownStore {
  SensorCooldownStore._();

  static final SensorCooldownStore instance = SensorCooldownStore._();

  static const fileName = 'sensor_cooldown.json';

  Future<void> save({
    required String accountId,
    Map<String, dynamic>? sensorCooldown,
    Map<String, dynamic>? sensorSession,
  }) async {
    final account = accountId.trim().toLowerCase();
    if (account.isEmpty) return;
    try {
      final normalizedCooldown = _normalizeCooldown(sensorCooldown, sensorSession);
      final file = await CircleLocalMediaStore.instance.file(fileName);
      final payload = <String, dynamic>{
        'accountId': account,
        'sensorCooldown': normalizedCooldown,
        'sensorSession': sensorSession,
        'savedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SensorCooldown] save failed: $e');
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

      // Only clear when the *trusted* (monotonic) timer is done — never when
      // the user merely advanced the phone wall clock.
      if (!isInCooldown(map)) {
        await clear(accountId: account);
        await WarmupTrustedClock.clear();
        return null;
      }
      return map;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SensorCooldown] load failed: $e');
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

  /// Parse absolute warm-up end from cooldown or session maps.
  static DateTime? warmupEndsAtOf(Map<String, dynamic>? cooldownOrSession) {
    if (cooldownOrSession == null) return null;
    final raw = cooldownOrSession['warmupEndsAt'] ??
        cooldownOrSession['warmup_ends_at'];
    return DateTime.tryParse('$raw')?.toUtc();
  }

  /// True while trusted warm-up remaining > 0 (ignores phone clock changes).
  static bool isInCooldown(Map<String, dynamic>? payload) {
    if (payload == null) return false;

    final cooldown =
        payload['sensorCooldown'] is Map
            ? Map<String, dynamic>.from(payload['sensorCooldown'] as Map)
            : null;
    final session =
        payload['sensorSession'] is Map
            ? Map<String, dynamic>.from(payload['sensorSession'] as Map)
            : null;

    final ends = warmupEndsAtOf(cooldown) ?? warmupEndsAtOf(session);
    if (WarmupTrustedClock.hasAnchor || ends != null) {
      return WarmupTrustedClock.isStillWarming(endsAtUtcFallback: ends);
    }

    // Legacy file without absolute end — remainingSeconds + savedAt once.
    final rem = cooldown?['remainingSeconds'] ?? session?['remainingSeconds'];
    if (rem is num && rem > 0) {
      final saved = DateTime.tryParse('${payload['savedAt'] ?? ''}')?.toUtc();
      if (saved != null) {
        return WarmupTrustedClock.isStillWarming(
          endsAtUtcFallback: saved.add(Duration(seconds: rem.round())),
        );
      }
    }
    return false;
  }

  static Map<String, dynamic>? sessionFromPayload(Map<String, dynamic>? payload) {
    if (payload == null || !isInCooldown(payload)) return null;
    final session = payload['sensorSession'];
    if (session is Map) {
      final map = Map<String, dynamic>.from(session);
      // Force warming_up while clock says cooldown is active.
      map['status'] = 'warming_up';
      return map;
    }
    final cooldown = payload['sensorCooldown'];
    if (cooldown is! Map) return null;
    return {
      'status': 'warming_up',
      'sensorId': cooldown['sensorId'],
      'activatedAt': cooldown['activatedAt'],
      'warmupEndsAt': cooldown['warmupEndsAt'],
      'remainingSeconds': _remainingFromEnds(warmupEndsAtOf(
        Map<String, dynamic>.from(cooldown),
      )),
    };
  }

  static int _remainingFromEnds(DateTime? ends) {
    return WarmupTrustedClock.remaining(endsAtUtcFallback: ends).inSeconds;
  }

  /// Before writing the file, set `inCooldown` from trusted remaining.
  static Map<String, dynamic>? _normalizeCooldown(
    Map<String, dynamic>? sensorCooldown,
    Map<String, dynamic>? sensorSession,
  ) {
    final ends = warmupEndsAtOf(sensorCooldown) ?? warmupEndsAtOf(sensorSession);
    final stillWarming =
        WarmupTrustedClock.isStillWarming(endsAtUtcFallback: ends);
    if (sensorCooldown == null && sensorSession == null) {
      return {
        'inCooldown': false,
        'status': null,
        'activatedAt': null,
        'warmupEndsAt': null,
        'remainingSeconds': 0,
      };
    }
    final base = <String, dynamic>{
      ...(sensorCooldown ?? const <String, dynamic>{}),
    };
    if (base['sensorId'] == null && sensorSession != null) {
      base['sensorId'] = sensorSession['sensorId'];
    }
    if (base['activatedAt'] == null && sensorSession != null) {
      base['activatedAt'] =
          sensorSession['activatedAt'] ?? sensorSession['startedAt'];
    }
    if (base['warmupEndsAt'] == null && ends != null) {
      base['warmupEndsAt'] = ends.toIso8601String();
    }
    base['inCooldown'] = stillWarming;
    base['remainingSeconds'] = _remainingFromEnds(ends);
    if (!stillWarming && '${base['status'] ?? ''}'.toLowerCase() == 'warming_up') {
      base['status'] = 'active';
    } else if (stillWarming) {
      base['status'] = base['status'] ?? 'warming_up';
    }
    return base;
  }
}
