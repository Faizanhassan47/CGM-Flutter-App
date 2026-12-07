import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// WhatsApp-style on-device folder for Circle local JSON “database” files.
///
/// Android:
/// `…/Android/media/com.circle/Circle/Media/Data/`
///
/// iOS / fallback:
/// `<app documents>/Circle/Media/Data/`
///
/// Used for pending glucose queue + last Home reading so data survives offline
/// and can bulk-upload when the network returns (more room than prefs).
class CircleLocalMediaStore {
  CircleLocalMediaStore._();

  static final CircleLocalMediaStore instance = CircleLocalMediaStore._();

  /// Public media package folder (not the Play Store applicationId).
  static const androidMediaPackage = 'com.circle';

  static const brandFolder = 'Circle';
  static const mediaFolder = 'Media';
  static const dataFolder = 'Data';

  Directory? _cached;

  /// Root data directory (created if missing).
  Future<Directory> dataDir() async {
    final cached = _cached;
    if (cached != null) return cached;

    Directory root;
    if (Platform.isAndroid) {
      root = await _androidMediaDataDir();
    } else {
      final docs = await getApplicationDocumentsDirectory();
      root = Directory(
        '${docs.path}/$brandFolder/$mediaFolder/$dataFolder',
      );
    }

    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    _cached = root;
    if (kDebugMode) {
      debugPrint('[CircleMedia] data dir → ${root.path}');
    }
    return root;
  }

  Future<File> file(String name) async {
    final dir = await dataDir();
    return File('${dir.path}/$name');
  }

  /// Prefer WhatsApp-like `Android/media/com.circle/Circle/Media/Data`.
  Future<Directory> _androidMediaDataDir() async {
    // getExternalStorageDirectory → …/Android/data/<pkg>/files
    final ext = await getExternalStorageDirectory();
    if (ext != null) {
      final mediaRoot = ext.path
          .replaceFirst('/Android/data/', '/Android/media/')
          .replaceFirst(RegExp(r'/files/?$'), '');
      // Force brand folder name (not com.aima.circle applicationId).
      final mediaBase = mediaRoot.contains('/Android/media/')
          ? mediaRoot.replaceFirst(
              RegExp(r'/Android/media/[^/]+'),
              '/Android/media/$androidMediaPackage',
            )
          : mediaRoot;
      final target = Directory(
        '$mediaBase/$brandFolder/$mediaFolder/$dataFolder',
      );
      await _migrateLegacyAimaFolder(mediaRoot, target);
      return target;
    }
    final docs = await getApplicationDocumentsDirectory();
    return Directory(
      '${docs.path}/$brandFolder/$mediaFolder/$dataFolder',
    );
  }

  /// One-shot copy from old `Android/media/com.aima.circle/...` if present.
  Future<void> _migrateLegacyAimaFolder(
    String legacyMediaRoot,
    Directory target,
  ) async {
    try {
      final legacy = Directory(
        '$legacyMediaRoot/$brandFolder/$mediaFolder/$dataFolder',
      );
      if (!await legacy.exists()) return;
      if (legacy.path == target.path) return;
      if (!await target.exists()) {
        await target.create(recursive: true);
      }
      await for (final entity in legacy.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : '';
        if (name.isEmpty) continue;
        final dest = File('${target.path}/$name');
        if (await dest.exists()) continue;
        await entity.copy(dest.path);
      }
      if (kDebugMode) {
        debugPrint(
          '[CircleMedia] migrated legacy aima media → ${target.path}',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[CircleMedia] legacy migrate skipped: $e');
      }
    }
  }
}
