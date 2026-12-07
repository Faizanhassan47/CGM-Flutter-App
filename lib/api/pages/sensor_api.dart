part of '../../services/api_service.dart';

/// CGM Devices & Sensors API methods for [ApiService].
mixin SensorApiMixin on ApiServiceBase {
  // ===========================================================================
  // 3. CGM DEVICES APIS
  // ===========================================================================

  /// Registers a physical CGM device and returns its record.
  Future<Map<String, dynamic>> registerDevice({
    required String deviceName,
    required String deviceType,
    required String deviceModel,
    required String serialNumber,
    required String bleDeviceName,
    int? batteryVoltageMv,
    String? firmwareVersion,
  }) async {
    final res = await post(ApiRoutes.devicesRegister, {
      'deviceName': deviceName,
      'deviceType': deviceType,
      'deviceModel': deviceModel,
      'serialNumber': serialNumber,
      'bleDeviceName': bleDeviceName,
      if (batteryVoltageMv != null) 'batteryVoltageMv': batteryVoltageMv,
      if (firmwareVersion != null) 'firmwareVersion': firmwareVersion,
    });
    return ApiService._map(res);
  }

  /// Fetches registered devices for the current user.
  Future<List<dynamic>> getDevices() async {
    final res = await get(ApiRoutes.devices);
    return res is List ? res : [];
  }

  /// Fetches a specific device by ID.
  Future<Map<String, dynamic>> getDevice(int id) async {
    final res = await get(ApiRoutes.deviceById(id));
    return ApiService._map(res);
  }

  /// Updates status of a device (e.g. Active, Inactive, Disconnected).
  Future<void> updateDeviceStatus(int id, String status) async {
    await put(ApiRoutes.deviceStatus(id), {'status': status});
  }

  /// Activates a device & starts sensor session, saving IDs to secure storage.
  ///
  /// If [bluetoothName]/serial already exists in CGMDevices (`isKnownDevice`),
  /// warm-up is skipped (no Home cooldown). New BLE ids get the full countdown
  /// and a `sensor_sessions` warm-up row.
  Future<BackendBinding> activateDevice({
    required String deviceSerial,
    required String sensorSerial,
    required String form,
    required String bluetoothName,
    int? batteryMv,
    String? accountId,
  }) async {
    final device = await registerDevice(
      deviceName: 'Circle CGM',
      deviceType: form == 'half' ? 'Reusable' : 'Disposable',
      deviceModel: form == 'half' ? 'G-B' : 'G-AA',
      serialNumber: deviceSerial,
      bleDeviceName: bluetoothName,
      batteryVoltageMv: batteryMv,
    );

    final deviceId = ApiService._int(device['id']);
    if (deviceId == null) {
      throw const ApiException('Server did not return a device ID.');
    }

    // New wear always starts warming_up in DB (matches Home countdown).
    // Reconnect-after-ready uses activateSensorSession(skipWarmup: true) elsewhere.
    final warmupMins = AppConfig.sensorWarmupMinutes;

    final sensor = await startSensor(
      deviceId: deviceId,
      sensorIdentifier: sensorSerial,
      warmupMinutes: warmupMins,
      skipWarmup: false,
    );

    final sensorId = ApiService._int(sensor['id']);
    if (sensorId == null) {
      throw const ApiException('Server did not return a sensor ID.');
    }

    // Prefer nested sensor_sessions payload; otherwise create/reuse explicitly.
    var session = sensor['session'];
    if (session is! Map) {
      try {
        session = await activateSensorSession(
          sensorId: sensorSerial,
          skipWarmup: false,
        );
      } catch (_) {
        session = null;
      }
    }
    if (session is Map) {
      sensor['session'] = Map<String, dynamic>.from(session);
    }

    await cacheBinding(
      deviceId: deviceId,
      sensorId: sensorId,
      accountId: accountId,
    );
    return BackendBinding(
      deviceId: deviceId,
      sensorId: sensorId,
      session: session is Map ? Map<String, dynamic>.from(session) : null,
    );
  }

  static const _bindingAccountKey = 'backend_binding_account';

  /// Reads stored backend device and sensor binding.
  ///
  /// When [accountId] is set, returns null unless the binding was cached for
  /// that same account — prevents Account B inheriting Account A's sensor.
  Future<BackendBinding?> storedBinding({String? accountId}) async {
    final account = (accountId ?? '').trim().toLowerCase();
    final storedAccount =
        (await ApiService._storage.read(key: _bindingAccountKey) ?? '')
            .trim()
            .toLowerCase();
    // Only reject when both sides are known and disagree.
    // Legacy bindings (no account key) stay usable for the signed-in user and
    // get claimed below — otherwise offline reopen lost last reading.
    if (account.isNotEmpty &&
        storedAccount.isNotEmpty &&
        storedAccount != account) {
      return null;
    }
    final deviceId = int.tryParse(
      await ApiService._storage.read(key: 'backend_device_id') ?? '',
    );
    final sensorId = int.tryParse(
      await ApiService._storage.read(key: 'backend_sensor_id') ?? '',
    );
    if (deviceId == null || sensorId == null) return null;
    if (account.isNotEmpty && storedAccount.isEmpty) {
      await ApiService._storage.write(key: _bindingAccountKey, value: account);
    }
    return BackendBinding(deviceId: deviceId, sensorId: sensorId);
  }

  Future<void> cacheBinding({
    required int deviceId,
    required int sensorId,
    String? accountId,
  }) async {
    await ApiService._storage.write(key: 'backend_device_id', value: '$deviceId');
    await ApiService._storage.write(key: 'backend_sensor_id', value: '$sensorId');
    final account = (accountId ?? '').trim().toLowerCase();
    if (account.isNotEmpty) {
      await ApiService._storage.write(key: _bindingAccountKey, value: account);
    }
  }

  /// Deactivates and deletes the active device and sensor session.
  Future<void> deactivateDevice() async {
    final binding = await storedBinding();
    if (binding == null) return;
    try {
      await stopSensor();
    } catch (_) {}
    try {
      await delete(ApiRoutes.deviceById(binding.deviceId));
    } catch (_) {}
    await clearBackendBinding();
  }

  Future<void> clearBackendBinding() async {
    await ApiService._storage.delete(key: 'backend_device_id');
    await ApiService._storage.delete(key: 'backend_sensor_id');
    await ApiService._storage.delete(key: _bindingAccountKey);
  }

  // ===========================================================================
  // 4. CGM SENSORS APIS
  // ===========================================================================

  /// Start a new sensor session.
  Future<Map<String, dynamic>> startSensor({
    required int deviceId,
    required String sensorIdentifier,
    int? warmupMinutes,
    bool skipWarmup = false,
    int lifespanDays = 14,
  }) async {
    final mins = skipWarmup
        ? 0
        : (warmupMinutes ?? AppConfig.sensorWarmupMinutes);
    final res = await post(ApiRoutes.sensorsStart, {
      'deviceId': deviceId,
      'sensorIdentifier': sensorIdentifier,
      'warmupMinutes': mins,
      'skipWarmup': skipWarmup || mins == 0,
      'lifespanDays': lifespanDays,
    });
    return ApiService._map(res);
  }

  /// Get active sensor for current user.
  ///
  /// Returns `null` on 404 (no active sensor). Rethrows other [ApiException]s
  /// so callers do not treat a network blip as "no sensor".
  Future<Map<String, dynamic>?> getActiveSensor() async {
    // Disabled on Flutter: do not hit GET api/Sensors/active.
    // Keep last known local activeSensor / binding / dashboard payload.
    return null;
    // try {
    //   final res = await get(ApiRoutes.sensorsActive);
    //   return res is Map<String, dynamic> ? res : null;
    // } on ApiException catch (e) {
    //   if (e.statusCode == 404) return null;
    //   rethrow;
    // }
  }

  /// Stop sensor session.
  Future<void> stopSensor({int? sensorId}) async {
    await post(ApiRoutes.sensorsStop, {
      if (sensorId != null) 'sensorId': sensorId,
    });
  }

  /// Calibrate sensor with reference blood glucose measurement.
  Future<void> calibrateSensor({
    required int sensorId,
    required double referenceGlucose,
    required String unit,
  }) async {
    await post(ApiRoutes.sensorsCalibrate, {
      'sensorId': sensorId,
      'referenceGlucose': referenceGlucose,
      'unit': unit,
    });
  }

  // ===========================================================================
  // 4b. SENSOR SESSIONS (warm-up clock in sensor_sessions)
  // ===========================================================================

  /// Start or reuse a warm-up session for [sensorId] (hardware serial).
  Future<Map<String, dynamic>> activateSensorSession({
    required String sensorId,
    bool replace = true,
    bool skipWarmup = false,
  }) async {
    final res = await post(ApiRoutes.sensorActivate, {
      'sensorId': sensorId,
      'replace': replace,
      'skipWarmup': skipWarmup,
    });
    return ApiService._map(res);
  }

  /// Current warming_up / active session for the signed-in user.
  ///
  /// Returns `null` when the server confirms there is no session (404).
  /// Rethrows [ApiException] on network / other errors so callers can keep
  /// a local cache only as an offline fallback — never treat 404 as "use cache".
  Future<Map<String, dynamic>?> getSensorSession() async {
    // Disabled on Flutter: do not hit GET api/sensor/session.
    // Session comes from local SensorSessionStore / embedded dashboard payload.
    return null;
    // try {
    //   final res = await get(ApiRoutes.sensorSession);
    //   return res is Map<String, dynamic> ? res : null;
    // } on ApiException catch (e) {
    //   if (e.statusCode == 404) return null;
    //   rethrow;
    // }
  }

  /// Mark warm-up complete after [warmupEndsAt] **and** BLE readiness.
  Future<Map<String, dynamic>> markSensorSessionReady({
    required int id,
    bool bleReady = true,
  }) async {
    final res = await post(ApiRoutes.sensorReady, {
      'id': id,
      'bleReady': bleReady,
    });
    return ApiService._map(res);
  }

  /// Permanent early removal after multi-step client confirmation.
  Future<Map<String, dynamic>> permanentlyUnpairSensor({
    required String confirmPhrase,
    String code = '',
    required bool acknowledgeCannotRepair,
    required bool acknowledgeLifeLost,
    required bool acknowledgeMonitoringStops,
    required bool acknowledgeReplacementRequired,
    String? reason,
  }) async {
    final res = await post(ApiRoutes.sensorUnpair, {
      'confirmPhrase': confirmPhrase,
      if (code.isNotEmpty) 'code': code,
      'acknowledgeCannotRepair': acknowledgeCannotRepair,
      'acknowledgeLifeLost': acknowledgeLifeLost,
      'acknowledgeMonitoringStops': acknowledgeMonitoringStops,
      'acknowledgeReplacementRequired': acknowledgeReplacementRequired,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
    return ApiService._map(res);
  }
}
