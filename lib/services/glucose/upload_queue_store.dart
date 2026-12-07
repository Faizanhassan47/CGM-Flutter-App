import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../system/circle_local_media_store.dart';

/// Local **file** queue for glucose readings waiting to sync to the server.
///
/// Stored under WhatsApp-style Circle media data folder (not SharedPreferences):
/// `Android/media/com.circle/Circle/Media/Data/glucose_upload_queue.json`
///
/// New readings wait [bulkInterval], then **all** pending rows are pushed in
/// [flushBatchSize] batches. Failed rows are retried; only confirmed uploads
/// are removed from the file.
class GlucoseUploadQueueStore {
  GlucoseUploadQueueStore._();

  static final GlucoseUploadQueueStore instance = GlucoseUploadQueueStore._();

  static const fileName = 'glucose_upload_queue.json';
  static const legacyDocsFileName = 'glucose_upload_queue_v1.json';
  static const legacySecureKey = 'glucose_upload_queue_v1';

  /// Soft warn only — file storage can hold far more than prefs; never delete
  /// unuploaded rows just to free space.
  static const maxRows = 20000;

  /// Bulk POST chunk size (server-safe).
  static const flushBatchSize = 25;

  /// New data waits this long, then everything pending is pushed at once.
  static const bulkInterval = Duration(minutes: 5);

  /// After a failed flush, retry leftovers quickly.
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
    final file = await CircleLocalMediaStore.instance.file(fileName);
    if (!await file.exists()) {
      await file.writeAsString('[]', flush: true);
    }
    _cachedFile = file;
    return file;
  }

  Future<void> _migrateLegacyIfNeeded() {
    return _migrateOnce ??= () async {
      try {
        final dest = await _file();
        final destRaw = await dest.readAsString();
        final destEmpty =
            destRaw.trim().isEmpty || destRaw.trim() == '[]';

        // 1) Old app-documents queue file.
        if (destEmpty) {
          final docs = await getApplicationDocumentsDirectory();
          final legacyDocs = File('${docs.path}/$legacyDocsFileName');
          if (await legacyDocs.exists()) {
            final raw = await legacyDocs.readAsString();
            if (raw.trim().isNotEmpty && raw.trim() != '[]') {
              await dest.writeAsString(raw, flush: true);
              if (kDebugMode) {
                debugPrint(
                  '[GLUCOSE-QUEUE] migrated docs → Circle/Media/Data',
                );
              }
            }
          }
        }

        // 2) Very old secure/prefs queue.
        final prefs = await SharedPreferences.getInstance();
        final legacyPrefs = prefs.getString(legacySecureKey);
        final legacySecure = await _secure.read(key: legacySecureKey);
        final raw = (legacySecure != null && legacySecure.isNotEmpty)
            ? legacySecure
            : legacyPrefs;
        if (raw != null && raw.isNotEmpty && raw != '[]') {
          final current = await dest.readAsString();
          final empty =
              current.trim().isEmpty || current.trim() == '[]';
          if (empty) {
            await dest.writeAsString(raw, flush: true);
          }
        }
        await prefs.remove(legacySecureKey);
        await _secure.delete(key: legacySecureKey);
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
