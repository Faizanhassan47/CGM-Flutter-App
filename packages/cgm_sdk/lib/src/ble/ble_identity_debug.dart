import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'package:cgm_sdk/src/domain/device_scan_result.dart';
import 'package:cgm_sdk/src/log/dev_log.dart';

/// Prints the QR ↔ advertised ↔ GATT identity block used to diagnose why
/// Android Settings may not list a sensor the app thinks is connected.
class CgmBleIdentityDebug {
  CgmBleIdentityDebug._();

  static void dump({
    required String stage,
    String? qrDeviceName,
    String? qrDeviceId,
    String? bleAdvertisedName,
    String? blePlatformName,
    String? bleRemoteId,
    int? bleRssi,
    bool? bleConnectable,
    String? bleConnectionState,
    String? bleBondState,
    String? gattDeviceName,
    Iterable<String>? advertisedServiceUuids,
    String? matchReason,
    String? protocolMode,
  }) {
    final expectedName = qrDeviceName ??
        (qrDeviceId == null || qrDeviceId.isEmpty
            ? null
            : bleNameFromDeviceId(qrDeviceId));
    final expectedId = qrDeviceId?.replaceAll(':', '').toUpperCase();
    final expectedMac =
        expectedId == null ? null : macFromDeviceId(expectedId);

    final lines = <String>[
      '========== CGM BLE DEBUG ==========',
      'Stage: $stage',
      if (matchReason != null) 'Match reason: $matchReason',
      if (protocolMode != null) 'Protocol mode: $protocolMode',
      '',
      'QR Device Name: ${expectedName ?? "(none)"}',
      'QR Device ID:   ${expectedId ?? "(none)"}',
      if (expectedMac != null) 'QR MAC guess:   $expectedMac',
      '',
      'BLE Advertised Name: ${bleAdvertisedName ?? "(empty)"}',
      'BLE Platform Name:   ${blePlatformName ?? "(empty)"}',
      'BLE Remote ID:       ${bleRemoteId ?? "(unknown)"}',
      'BLE RSSI:            ${bleRssi?.toString() ?? "(n/a)"}',
      'BLE Connectable:     ${bleConnectable?.toString() ?? "(n/a)"}',
      'BLE Connection State:${bleConnectionState ?? "(n/a)"}',
      'BLE Bond State:      ${bleBondState ?? "(n/a)"}',
      'GATT Device Name:    ${gattDeviceName ?? "(not read)"}',
      'Advertised Service UUIDs:',
      if (advertisedServiceUuids == null || advertisedServiceUuids.isEmpty)
        '  (none)'
      else
        ...advertisedServiceUuids.map((u) => '  - $u'),
      '',
      'Name match (QR vs adv):  '
          '${_same(expectedName, bleAdvertisedName)}',
      'Name match (QR vs plat): '
          '${_same(expectedName, blePlatformName)}',
      'Name match (QR vs GATT): '
          '${_same(expectedName, gattDeviceName)}',
      'MAC match (Android):     '
          '${_macMatch(expectedMac, bleRemoteId)}',
      '===================================',
    ];

    final block = lines.join('\n');
    debugPrint(block);
    DevLog.instance.add('ble', block.replaceAll('\n', ' | '));
  }

  static Future<void> dumpFromScanResult({
    required String stage,
    required ScanResult result,
    String? qrDeviceId,
    String? qrDeviceName,
    String? matchReason,
  }) async {
    final d = result.device;
    final ad = result.advertisementData;
    String? bond;
    String? conn;
    try {
      conn = (await d.connectionState.first)
          .toString()
          .split('.')
          .last;
    } catch (_) {
      conn = 'unknown';
    }
    try {
      if (Platform.isAndroid) {
        final bonded = await FlutterBluePlus.bondedDevices;
        bond = bonded.any((x) => x.remoteId == d.remoteId)
            ? 'bonded'
            : 'not_bonded';
      } else {
        bond = 'ios_system_managed';
      }
    } catch (e) {
      bond = 'error:$e';
    }

    dump(
      stage: stage,
      qrDeviceId: qrDeviceId,
      qrDeviceName: qrDeviceName,
      bleAdvertisedName: ad.advName,
      blePlatformName: d.platformName,
      bleRemoteId: d.remoteId.str,
      bleRssi: result.rssi,
      bleConnectable: ad.connectable,
      bleConnectionState: conn,
      bleBondState: bond,
      advertisedServiceUuids: ad.serviceUuids.map((u) => u.str),
      matchReason: matchReason,
    );
  }

  static Future<void> dumpFromConnectedDevice({
    required String stage,
    required BluetoothDevice device,
    required List<BluetoothService> services,
    String? qrDeviceId,
    String? qrDeviceName,
    String? protocolMode,
    String? matchReason,
    int? rssi,
    Iterable<String>? advertisedServiceUuids,
  }) async {
    String? bond;
    String? conn;
    String? gattName;
    try {
      conn = (await device.connectionState.first)
          .toString()
          .split('.')
          .last;
    } catch (_) {
      conn = 'unknown';
    }
    try {
      if (Platform.isAndroid) {
        final bonded = await FlutterBluePlus.bondedDevices;
        bond = bonded.any((x) => x.remoteId == device.remoteId)
            ? 'bonded'
            : 'not_bonded';
      } else {
        bond = 'ios_system_managed';
      }
    } catch (e) {
      bond = 'error:$e';
    }
    try {
      gattName = await readGattDeviceName(services);
    } catch (e) {
      gattName = 'read_failed:$e';
    }

    dump(
      stage: stage,
      qrDeviceId: qrDeviceId,
      qrDeviceName: qrDeviceName,
      bleAdvertisedName: device.platformName,
      blePlatformName: device.platformName,
      bleRemoteId: device.remoteId.str,
      bleRssi: rssi,
      bleConnectable: true,
      bleConnectionState: conn,
      bleBondState: bond,
      gattDeviceName: gattName,
      advertisedServiceUuids: advertisedServiceUuids,
      matchReason: matchReason,
      protocolMode: protocolMode,
    );
  }

  /// Generic Access (0x1800) / Device Name (0x2A00).
  static Future<String?> readGattDeviceName(
    List<BluetoothService> services,
  ) async {
    for (final svc in services) {
      final su = svc.uuid.str.toLowerCase();
      final isGap = su == '1800' ||
          su.endsWith('00001800-0000-1000-8000-00805f9b34fb');
      if (!isGap && !_shortUuid(su).endsWith('1800')) continue;
      for (final c in svc.characteristics) {
        final cu = c.uuid.str.toLowerCase();
        final short = _shortUuid(cu);
        if (short != '2a00' && !cu.endsWith('2a00')) continue;
        if (!c.properties.read) continue;
        final bytes = await c.read();
        try {
          return utf8.decode(bytes, allowMalformed: true).trim();
        } catch (_) {
          return bytes
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join(' ');
        }
      }
    }
    return null;
  }

  static String _shortUuid(String u) {
    if (u.length == 4) return u;
    if (u.length >= 8) return u.substring(4, 8);
    return u;
  }

  static String _same(String? want, String? got) {
    if (want == null || want.trim().isEmpty) return 'n/a (no QR name)';
    if (got == null || got.trim().isEmpty) return 'no (empty)';
    return got.trim().toUpperCase() == want.trim().toUpperCase()
        ? 'YES'
        : 'NO ("$got" vs "$want")';
  }

  static String _macMatch(String? wantMac, String? remoteId) {
    if (wantMac == null) return 'n/a';
    if (remoteId == null || remoteId.isEmpty) return 'no remote id';
    final got = remoteId.replaceAll(':', '').toUpperCase();
    final want = wantMac.replaceAll(':', '').toUpperCase();
    if (got.length != 12) {
      // iOS UUID handle — cannot compare to MAC.
      return 'n/a (non-MAC remoteId, likely iOS)';
    }
    return got == want ? 'YES' : 'NO ($remoteId vs $wantMac)';
  }
}
