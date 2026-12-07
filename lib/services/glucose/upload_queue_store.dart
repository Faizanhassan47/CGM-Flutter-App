import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local file queue for glucose readings waiting to sync to the server.
///
/// New readings wait [bulkInterval], then **all** pending rows are pushed in
/// [flushBatchSize] batches with no delay between batches. Failed rows are
/// retried soon; only confirmed uploads are removed from the file.
/// Home / History refresh flushes immediately.
class GlucoseUploadQueueStore {
  GlucoseUploadQueueStore._();

  static final GlucoseUploadQueueStore instance = GlucoseUploadQueueStore._();

  static const fileName = 'glucose_upload_queue_v1.json';
  static const legacySecureKey = 'glucose_upload_queue_v1';

  /// Soft warn threshold only — never delete unuploaded rows to free space.
  static const maxRows = 300;

  /// Bulk POST chunk size (server-safe; avoid large sync-bulk payloads).
  static const flushBatchSize = 25;

  /// New data waits this long, then everything pending is pushed at once.
  static const bulkInterval = Duration(minutes: 5);

  /// After a failed flush, retry leftovers quickly (not another 5 min).
  static const failRetryInterval = Duration(seconds: 30);

  /// Extra passes over remaining failed rows inside one flush.
  static const failRetryPasses = 3;

  static String rowKey(Map<String, dynamic> row) {
    final sensor = row['sensorId'];
    final seq = row['sequenceNumber'];
    final time = row['measurementTime'] ?? '';
    return '$sensor:$seq:$time';
  }

  static const _secure = FlutterSecureStorage();

  File? _cachedFile;
  Future<void>? _migrateOnce;

  Future<File> _file() async {
    final cached = _cachedFile;
    if (cached != null) return cached;
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$fileName');
    if (!await file.exists()) {
      await file.writeAsString('[]', flush: true);
    }
    _cachedFile = file;
    return file;
  }

  Future<void> _migrateLegacyIfNeeded() {
    return _migrateOnce ??= () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final legacyPrefs = prefs.getString(legacySecureKey);
        final legacySecure = await _secure.read(key: legacySecureKey);
        final raw = (legacySecure != null && legacySecure.isNotEmpty)
            ? legacySecure
            : legacyPrefs;
        if (raw == null || raw.isEmpty || raw == '[]') {
          await prefs.remove(legacySecureKey);
          await _secure.delete(key: legacySecureKey);
          return;
        }
        final file = await _file();
        final existingRaw = await file.readAsString();
        final existingEmpty =
            existingRaw.trim().isEmpty || existingRaw.trim() == '[]';
        if (existingEmpty) {
          await file.writeAsString(raw, flush: true);
        }
        await prefs.remove(legacySecureKey);
        await _secure.delete(key: legacySecureKey);
        if (kDebugMode) {
          debugPrint('[GLUCOSE-QUEUE] migrated legacy secure/prefs → file');
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[GLUCOSE-QUEUE] legacy migrate failed: $e');
        }
      }
    }();
  }

  Future<List<Map<String, dynamic>>> read() async {
    await _migrateLegacyIfNeeded();
    try {
      final file = await _file();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[GLUCOSE-QUEUE] read failed: $e');
      }
      return [];
    }
  }

  Future<void> write(List<Map<String, dynamic>> rows) async {
    await _migrateLegacyIfNeeded();
    // Never drop unuploaded rows — only successful DB sync removes them.
    if (rows.length > maxRows && kDebugMode) {
      debugPrint(
        '[GLUCOSE-QUEUE] ${rows.length} pending (soft cap $maxRows) — '
        'keeping all until upload succeeds',
      );
    }
    final file = await _file();
    await file.writeAsString(jsonEncode(rows), flush: true);
  }

  /// Remove only rows that were confirmed uploaded (by stable key).
  Future<List<Map<String, dynamic>>> removeUploaded(
    Iterable<String> uploadedKeys,
  ) async {
    final keys = uploadedKeys.toSet();
    if (keys.isEmpty) return read();
    final remaining = (await read())
        .where((row) => !keys.contains(rowKey(row)))
        .toList();
    await write(remaining);
    return remaining;
  }

  Future<void> clear() async {
    await _migrateLegacyIfNeeded();
    final file = await _file();
    await file.writeAsString('[]', flush: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(legacySecureKey);
    await _secure.delete(key: legacySecureKey);
  }

  Future<int> length() async => (await read()).length;
}
