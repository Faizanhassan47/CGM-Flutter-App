import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Phone/app fingerprint for auth `deviceInfo` / `deviceId`.
/// Stored in existing Users.LastLoginDeviceInfo — no new backend tables.
class MobileDevicePayload {
  const MobileDevicePayload({
    required this.deviceId,
    required this.deviceInfo,
  });

  final String deviceId;
  final String deviceInfo;
}

class MobileDeviceInfo {
  MobileDeviceInfo._();

  static const _prefsKey = 'mobile_install_device_id';
  static MobileDevicePayload? _cache;

  /// Stable per-install id + human-readable info string for the API.
  static Future<MobileDevicePayload> collect() async {
    if (_cache != null) return _cache!;

    final deviceId = await _stableDeviceId();
    final package = await PackageInfo.fromPlatform();
    final plugin = DeviceInfoPlugin();

    String platform = Platform.operatingSystem;
    String model = 'unknown';
    String manufacturer = '';
    String osVersion = Platform.operatingSystemVersion;

    try {
      if (Platform.isAndroid) {
        final a = await plugin.androidInfo;
        platform = 'Android';
        model = a.model;
        manufacturer = a.manufacturer;
        osVersion = 'Android ${a.version.release}';
      } else if (Platform.isIOS) {
        final i = await plugin.iosInfo;
        platform = 'iOS';
        model = i.utsname.machine;
        manufacturer = 'Apple';
        osVersion = 'iOS ${i.systemVersion}';
      }
    } catch (_) {
      // Fall back to Platform values above.
    }

    final parts = <String>[
      'Circle Flutter CGM',
      platform,
      if (manufacturer.isNotEmpty) manufacturer,
      model,
      osVersion,
      'App ${package.version}',
    ];

    final payload = MobileDevicePayload(
      deviceId: deviceId,
      deviceInfo: parts.where((p) => p.trim().isNotEmpty).join(' · '),
    );
    _cache = payload;
    return payload;
  }

  static Future<String> _stableDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefsKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final id = const Uuid().v4();
    await prefs.setString(_prefsKey, id);
    return id;
  }
}
