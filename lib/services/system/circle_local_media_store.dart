import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// WhatsApp-style on-device folder for Circle local JSON “database” files.
///
/// Preferred Android path:
/// `…/Android/media/com.circle/Circle/Media/Data/`
///
/// If the OS denies that folder (app id is still `com.aima.circle`), falls back
/// to the app-owned media / data / documents tree so uploads still work.
class CircleLocalMediaStore {
  CircleLocalMediaStore._();

  static final CircleLocalMediaStore instance = CircleLocalMediaStore._();

  static const preferredMediaPackage = 'com.circle';
  static const brandFolder = 'Circle';
  static const mediaFolder = 'Media';
  static const dataFolder = 'Data';

  Directory? _cached;

  /// Drop cached dir after a write denial so the next call re-probes fallbacks.
  void invalidate() => _cached = null;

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

  Future<Directory> _androidMediaDataDir() async {
    final ext = await getExternalStorageDirectory();
    final candidates = <Directory>[];

    if (ext != null) {
      final appMediaRoot = ext.path
          .replaceFirst('/Android/data/', '/Android/media/')
          .replaceFirst(RegExp(r'/files/?$'), '');
      final preferredBase = appMediaRoot.contains('/Android/media/')
          ? appMediaRoot.replaceFirst(
              RegExp(r'/Android/media/[^/]+'),
              '/Android/media/$preferredMediaPackage',
            )
          : appMediaRoot;

      // App-owned paths first — com.circle is often denied while applicationId
      // is still com.aima.circle (PathAccessException on write).
      candidates.add(
        Directory('$appMediaRoot/$brandFolder/$mediaFolder/$dataFolder'),
      );
      candidates.add(
        Directory(
          '${ext.path}/$brandFolder/$mediaFolder/$dataFolder',
        ),
      );
      if (preferredBase != appMediaRoot) {
        candidates.add(
          Directory('$preferredBase/$brandFolder/$mediaFolder/$dataFolder'),
        );
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    candidates.add(
      Directory('${docs.path}/$brandFolder/$mediaFolder/$dataFolder'),
    );

    for (final dir in candidates) {
      try {
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final probe = File('${dir.path}/.circle_write_probe');
        await probe.writeAsString('ok', flush: true);
        await probe.delete();
        return dir;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[CircleMedia] not writable ${dir.path}: $e');
        }
      }
    }

    return candidates.last;
  }
}
