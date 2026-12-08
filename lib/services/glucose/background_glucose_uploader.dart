import 'dart:convert';
import 'dart:io';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/trusted_wall_clock.dart';
import '../../core/utils/warmup_trusted_clock.dart';
import 'upload_queue_store.dart';

/// Headless glucose upload for the Android foreground-service isolate.
///
/// Triggered when a new sensor reading is queued (main → FGS via
/// [FlutterForegroundTask.sendDataToTask]), not on a fixed timer.
/// Reads the on-disk queue + stored JWT and POSTs `sync-bulk` without
/// needing AppController (works after swipe-away when main is restricted).
class BackgroundGlucoseUploader {
  BackgroundGlucoseUploader._();

  static const apiBasePrefsKey = 'cgm_api_base_url';
  static const accessTokenKey = 'aima_access_token';

  static bool _flushing = false;

  /// Persist base URL so the FGS isolate can reach the live/local API.
  static Future<void> persistApiBaseUrl(String baseUrl) async {
    final trimmed = baseUrl.trim();
    if (trimmed.isEmpty) return;
    final withSlash = trimmed.endsWith('/') ? trimmed : '$trimmed/';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(apiBasePrefsKey, withSlash);
  }

  /// One flush pass — call when a new reading is queued (or on FGS start).
  static Future<void> flushOnce() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final queued = await GlucoseUploadQueueStore.instance.read();
      if (queued.isEmpty) return;

      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      // Do not push to MySQL while sensor_sessions is still warming_up.
      await WarmupTrustedClock.restore();
      if (_sessionStillWarming(prefs)) {
        if (kDebugMode) {
          debugPrint('[BG-UPLOAD] deferred — session still warming_up');
        }
        return;
      }

      final base = (prefs.getString(apiBasePrefsKey) ?? '').trim();
      if (base.isEmpty) {
        if (kDebugMode) {
          debugPrint('[BG-UPLOAD] skip: no api base URL persisted');
        }
        return;
      }

      final token = (await kSecureStorage.read(key: accessTokenKey) ?? '').trim();
      if (token.isEmpty) {
        if (kDebugMode) {
          debugPrint('[BG-UPLOAD] skip: no access token');
        }
        return;
      }

      // Normalize mg/dL + sensorId like the main-isolate flusher.
      // Clamp only stamps still ahead of trusted now (legacy phone-clock rows).
      var dirty = false;
      await TrustedWallClock.prime();
      final nowUtc = TrustedWallClock.nowUtc();
      final maxFuture = nowUtc.add(const Duration(minutes: 2));
      for (final row in queued) {
        final mg = (row['glucoseValue'] as num?)?.toDouble();
        if (mg != null && mg > 0 && mg < 30) {
          row['glucoseValue'] =
              double.parse((mg * 18.0182).toStringAsFixed(1));
          dirty = true;
        }
        final sensorId = row['sensorId'];
        if (sensorId is! int) {
          final parsed = int.tryParse('$sensorId');
          if (parsed != null) {
            row['sensorId'] = parsed;
            dirty = true;
          }
        }
        final mt = DateTime.tryParse('${row['measurementTime']}');
        if (mt != null && mt.toUtc().isAfter(maxFuture)) {
          row['measurementTime'] = DateTime.utc(
            nowUtc.year,
            nowUtc.month,
            nowUtc.day,
            nowUtc.hour,
            nowUtc.minute,
            nowUtc.second,
          ).toIso8601String();
          dirty = true;
        }
      }
      if (dirty) await GlucoseUploadQueueStore.instance.write(queued);

      final bySensor = <int, List<Map<String, dynamic>>>{};
      for (final row in queued) {
        final sid = row['sensorId'];
        final sensorId = sid is int ? sid : int.tryParse('$sid');
        if (sensorId == null) continue;
        bySensor.putIfAbsent(sensorId, () => []).add(row);
      }
      if (bySensor.isEmpty) return;

      final client = http.Client();
      final uploaded = <String>{};
      try {
        final endpoint = Uri.parse(base).resolve('api/Glucose/sync-bulk');
        final batchSize = GlucoseUploadQueueStore.flushBatchSize;

        for (final entry in bySensor.entries) {
          final rows = entry.value;
          for (var offset = 0; offset < rows.length; offset += batchSize) {
            final batch = rows.skip(offset).take(batchSize).toList();
            final ok = await _postBatch(
              client: client,
              endpoint: endpoint,
              token: token,
              sensorId: entry.key,
              batch: batch,
            );
            if (ok) {
              for (final row in batch) {
                uploaded.add(GlucoseUploadQueueStore.rowKey(row));
              }
            } else {
              // Fall back row-by-row so one bad reading does not block others.
              for (final row in batch) {
                final rowOk = await _postBatch(
                  client: client,
                  endpoint: endpoint,
                  token: token,
                  sensorId: entry.key,
                  batch: [row],
                );
                if (rowOk) {
                  uploaded.add(GlucoseUploadQueueStore.rowKey(row));
                }
              }
            }
          }
        }
      } finally {
        client.close();
      }

      if (uploaded.isNotEmpty) {
        await GlucoseUploadQueueStore.instance.removeUploaded(uploaded);
        if (kDebugMode) {
          debugPrint(
            '[BG-UPLOAD] pushed ${uploaded.length} row(s) to MySQL from FGS',
          );
        }
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[BG-UPLOAD] flush failed: $e');
        debugPrintStack(stackTrace: st);
      }
    } finally {
      _flushing = false;
    }
  }

  static bool _sessionStillWarming(SharedPreferences prefs) {
    try {
      final raw = prefs.getString('sensor_session_json');
      if (raw == null || raw.isEmpty) {
        return WarmupTrustedClock.isStillWarming();
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return WarmupTrustedClock.isStillWarming();
      final status = '${decoded['status'] ?? ''}'.toLowerCase();
      if (status == 'active' || status == 'ended') return false;
      if (status != 'warming_up') return false;
      final endsRaw = decoded['warmupEndsAt'] ?? decoded['warmup_ends_at'];
      final ends = DateTime.tryParse('$endsRaw')?.toUtc();
      return WarmupTrustedClock.isStillWarming(endsAtUtcFallback: ends);
    } catch (_) {
      return WarmupTrustedClock.isStillWarming();
    }
  }

  static Future<bool> _postBatch({
    required http.Client client,
    required Uri endpoint,
    required String token,
    required int sensorId,
    required List<Map<String, dynamic>> batch,
  }) async {
    try {
      final res = await client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'sensorId': sensorId,
              'measurements': batch,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode >= 200 && res.statusCode < 300) return true;
      if (kDebugMode) {
        debugPrint(
          '[BG-UPLOAD] HTTP ${res.statusCode} sensor=$sensorId '
          'size=${batch.length}',
        );
      }
      return false;
    } on SocketException catch (e) {
      if (kDebugMode) debugPrint('[BG-UPLOAD] offline: $e');
      return false;
    } catch (e) {
      if (kDebugMode) debugPrint('[BG-UPLOAD] post error: $e');
      return false;
    }
  }
}
