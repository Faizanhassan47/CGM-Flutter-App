part of 'app_controller.dart';

mixin SensorSessionControllerMixin on AppControllerBase, GlucoseSyncControllerMixin {
  Future<void> skipDeviceSetup() async {
    deviceSetupSkipped = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AppControllerBase._deviceSetupSkippedKey, true);
    _bumpSession();
    notifyListeners();
  }
  Future<void> _restoreDeviceSetupSkipped() async {
    final prefs = await SharedPreferences.getInstance();
    deviceSetupSkipped = prefs.getBool(AppControllerBase._deviceSetupSkippedKey) ?? false;
  }
  Future<void> _clearDeviceSetupSkipped() async {
    deviceSetupSkipped = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppControllerBase._deviceSetupSkippedKey);
  }
  Future<void> _clearLocalDeviceState() async {
    wear = null;
    activeDevice = null;
    activeSensor = null;
    _binding = null;
    await api.clearBackendBinding();
    try {
      await CgmSdk.unbind();
    } catch (_) {}
  }
  Future<void> _syncDeviceStateAfterAuth({required bool forceSetup}) async {
    // Drop stale local countdown before Home paints — DB is source of truth.
    activeSensorSession = null;
    _cachedWarmupEndsAt = null;
    _bumpTelemetry();

    if (forceSetup) {
      await _clearLocalDeviceState();
      await _clearDeviceSetupSkipped();
      try {
        await ensureHomeReadingsLoaded().timeout(const Duration(seconds: 12));
      } catch (_) {}
      return;
    }

    // Sensors/active + sensor/session disabled: home/dashboard is the source of
    // truth. Load it BEFORE BLE restore so leftover SDK wear cannot lock the
    // network or flash the warm-up timer for a no-sensor account.
    try {
      await ensureHomeReadingsLoaded().timeout(const Duration(seconds: 12));
    } catch (_) {}

    final sessionStatus =
        '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    final warmingNow = sessionStatus == 'warming_up' &&
        SensorSessionStore.remaining(activeSensorSession) > Duration.zero;
    final hasServerSensor = activeSensor != null ||
        (activeSensorSession != null && sessionStatus != 'ended');

    // Dashboard success with no sensor already cleared binding in
    // `_applyHomeDashboard`. Skip BLE so leftover SDK wear cannot return.
    // If dashboard failed offline, binding may still exist — keep restore.
    if (!hasServerSensor && _binding == null && activeDevice == null) {
      debugPrint(
        '[Auth] no server sensor / no local binding — skip BLE restore',
      );
      try {
        wear = null;
      } catch (_) {}
      await _restoreDeviceSetupSkipped();
      _bumpSession();
      _bumpTelemetry();
      return;
    }

    if (warmingNow) {
      await _restoreWarmupDeadline(scheduleNotification: false);
    }
    if (sdkReady) {
      try {
        wear = await CgmSdk.currentWear();
      } catch (_) {}
    }
    if (activeDevice != null || _binding != null || wear != null) {
      await _clearDeviceSetupSkipped();
    } else {
      await _restoreDeviceSetupSkipped();
    }
    // Reconnect BLE only when this account actually has a server sensor.
    if (sdkReady &&
        (wear != null ||
            hasPairedSensor ||
            activeDevice != null ||
            _binding != null)) {
      if (connection != CgmConnectionState.connected) {
        connection = CgmConnectionState.reconnecting;
        _bumpTelemetry();
      }
      try {
        await CgmSdk.syncBluetoothAdapterState();
        debugPrint('[Auth] session restore → ensureBleBackgroundCollection');
        await ensureBleBackgroundCollection();
      } catch (e, stack) {
        reportAppError('AppController.syncDeviceAfterAuth.ble', e, stack);
      }
      if (sdkReady && !BluetoothConnectionGuard.instance.isStarted) {
        unawaited(_startBluetoothConnectionGuard());
      }
    }
    _bumpSession();
    _bumpTelemetry();
  }
  Future<void> _clearWarmupPrefs(
    SharedPreferences prefs, {
    bool cancelNotification = true,
  }) async {
    _cachedWarmupEndsAt = null;
    _cachedWarmupSerial = null;
    _cachedWarmupAccount = null;
    await prefs.remove(AppControllerBase._warmupEndsKey);
    await prefs.remove(AppControllerBase._warmupSerialKey);
    await prefs.remove(AppControllerBase._warmupAccountKey);
    if (cancelNotification) {
      unawaited(NotificationService.instance.cancelSensorReadyNotification());
    }
  }
  Future<void> _persistWarmupDeadline(
    Map<String, dynamic>? sensor, {
    bool forceClear = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (sensor == null) {
      if (!forceClear) {
        // Do not wipe a still-running wall-clock timer (e.g. transient API miss
        // after logout/login). Only clear once the deadline has passed.
        final existing = DateTime.tryParse(
          prefs.getString(AppControllerBase._warmupEndsKey) ?? '',
        )?.toLocal();
        if (existing != null && DateTime.now().isBefore(existing)) {
          _cachedWarmupEndsAt = existing;
          _cachedWarmupSerial = prefs.getString(AppControllerBase._warmupSerialKey);
          _cachedWarmupAccount = prefs.getString(AppControllerBase._warmupAccountKey);
          return;
        }
      }
      final hadWarmup = prefs.getString(AppControllerBase._warmupEndsKey) != null;
      await _clearWarmupPrefs(prefs, cancelNotification: !hadWarmup || forceClear);
      if (hadWarmup && !forceClear) {
        await _notifySensorReadyIfNeeded(prefs);
      }
      return;
    }
    final serial = '${sensor['sensorIdentifier'] ?? ''}'.trim();
    final status = '${sensor['status'] ?? ''}'.toLowerCase();
    final inWarmup = sensor['inWarmup'] == true ||
        status == 'warmup' ||
        status == 'warming_up';
    DateTime? end =
        DateTime.tryParse('${sensor['warmupEndsAt'] ?? ''}')?.toLocal();
    if (end == null) {
      final started = DateTime.tryParse(
        '${sensor['activatedAt'] ?? sensor['ActivatedAt'] ?? ''}',
      )?.toLocal();
      if (started != null && inWarmup) {
        end = started.add(
          Duration(minutes: AppConfig.sensorWarmupMinutes.clamp(0, 24 * 60)),
        );
      }
    }
    if (end == null || !DateTime.now().isBefore(end)) {
      final hadWarmup = prefs.getString(AppControllerBase._warmupEndsKey) != null;
      await _clearWarmupPrefs(prefs, cancelNotification: !hadWarmup);
      if (hadWarmup) {
        await _notifySensorReadyIfNeeded(prefs);
      }
      return;
    }
    // Active / aged sensors must never keep a future local countdown.
    if (!inWarmup || pastWarmupBySensorAge || status == 'active') {
      final hadWarmup = prefs.getString(AppControllerBase._warmupEndsKey) != null;
      await _clearWarmupPrefs(prefs, cancelNotification: true);
      _cachedWarmupEndsAt = null;
      if (hadWarmup) {
        debugPrint('[Warmup] cleared — sensor not in warm-up (status=$status)');
      }
      return;
    }
    final endIso = end.toUtc().toIso8601String();
    final prevIso = prefs.getString(AppControllerBase._warmupEndsKey);
    _cachedWarmupEndsAt = end;
    _cachedWarmupSerial = serial.isEmpty ? null : serial;
    _cachedWarmupAccount =
        _warmupAccountId.isEmpty ? null : _warmupAccountId;
    await prefs.setString(AppControllerBase._warmupEndsKey, endIso);
    if (serial.isNotEmpty) {
      await prefs.setString(AppControllerBase._warmupSerialKey, serial);
    }
    if (_warmupAccountId.isNotEmpty) {
      await prefs.setString(AppControllerBase._warmupAccountKey, _warmupAccountId);
    }
    if (prevIso != endIso) {
      await prefs.remove(AppControllerBase._warmupReadyNotifiedKey);
    }
    unawaited(
      NotificationService.instance.scheduleSensorReadyNotification(end),
    );
  }
  Future<void> _notifySensorReadyIfNeeded(SharedPreferences prefs) async {
    if (prefs.getBool(AppControllerBase._warmupReadyNotifiedKey) == true) return;
    await prefs.setBool(AppControllerBase._warmupReadyNotifiedKey, true);
    await NotificationService.instance.showSensorReadyNotification();
  }
  Future<void> _clearStaleWarmupPrefsIfPastAge() async {
    if (!_pastWarmupBySensorAge) return;
    final prefs = await SharedPreferences.getInstance();
    final had = prefs.getString(AppControllerBase._warmupEndsKey) != null ||
        _cachedWarmupEndsAt != null;
    if (!had && _sessionAlreadyActive) return;
    await _clearWarmupPrefs(prefs, cancelNotification: true);
    _cachedWarmupEndsAt = null;
    _cachedWarmupSerial = null;
    _cachedWarmupAccount = null;
    if (had) {
      debugPrint(
        '[Warmup] cleared stale countdown — sensor already past '
        '${AppConfig.sensorWarmupMinutes}min window '
        '(lifeStart=$sensorLifeStartedAt)',
      );
      _bumpTelemetry();
    }
  }
  Future<void> _restoreWarmupDeadline({
    bool scheduleNotification = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppControllerBase._warmupEndsKey);
    final end = DateTime.tryParse(raw ?? '')?.toLocal();
    final account = prefs.getString(AppControllerBase._warmupAccountKey) ?? '';
    // After login, only restore this account's timer (or legacy unscoped rows).
    if (_warmupAccountId.isNotEmpty &&
        account.isNotEmpty &&
        account != _warmupAccountId) {
      return;
    }
    if (end == null) {
      _cachedWarmupEndsAt = null;
      _cachedWarmupSerial = null;
      return;
    }
    if (!DateTime.now().isBefore(end)) {
      await _clearWarmupPrefs(prefs, cancelNotification: false);
      if (scheduleNotification) {
        await _notifySensorReadyIfNeeded(prefs);
      }
      return;
    }
    // Prefer not restoring a future timer when device life already proves
    // warm-up finished (activeDevice may load a moment later and clear it).
    _cachedWarmupEndsAt = end;
    _cachedWarmupSerial = prefs.getString(AppControllerBase._warmupSerialKey);
    _cachedWarmupAccount = account.isEmpty ? null : account;
    if (scheduleNotification) {
      unawaited(
        NotificationService.instance.scheduleSensorReadyNotification(end),
      );
    }
  }
  /// Single-flight BLE restore — lifecycle / BtGuard / Home must share one path.
  Future<void>? _bleRestoreInFlight;

  Future<void> ensureBleBackgroundCollection() async {
    if (!sdkReady) return;
    final existing = _bleRestoreInFlight;
    if (existing != null) {
      await existing;
      return;
    }
    final gate = Completer<void>();
    _bleRestoreInFlight = gate.future;
    try {
      if (Platform.isAndroid) {
        // FGS needs notification permission on Android 13+.
        final notif = await Permission.notification.status;
        if (!notif.isGranted) {
          await Permission.notification.request();
        }
        // Doze / OEM killers: ask once to exempt Circle from battery optimization.
        await _maybeRequestBatteryOptimizationExemption();
      }
      wear = await CgmSdk.currentWear() ?? wear;
      // Soft reconnect UI while FGS/nudge restores the link — never flash
      // hard "Device is not connected" when a paired session still exists.
      if (hasPairedSensor &&
          connection != CgmConnectionState.connected &&
          connection != CgmConnectionState.scanning) {
        connection = CgmConnectionState.reconnecting;
        _bumpTelemetry();
      }
      if (!hasPairedSensor) {
        await restoreLastReadingForHome();
        _bumpTelemetry();
        return;
      }

      // One serialized restore path (bind is separate via CgmSdk.bind).
      // Controlled backoff — never blocks UI beyond this awaited single-flight.
      Object? lastError;
      const delaysMs = <int>[500, 1500, 3500];
      for (var attempt = 1; attempt <= delaysMs.length; attempt++) {
        try {
          await CgmSdk.syncBluetoothAdapterState();
          if (!bluetoothAdapterOn) {
            debugPrint('[BLE] restore aborted: adapter off');
            break;
          }
          debugPrint(
            '[BLE] restore attempt $attempt/${delaysMs.length} '
            '→ restoreSensorLink (exact registered identity)',
          );
          await CgmSdk.restoreSensorLink();
          // Seed UI from SDK (broadcast may have missed connected while
          // connecting=true briefly, or streams attached late).
          if (CgmSdk.isDeviceLinked) {
            _applySdkConnection(CgmSdk.currentConnectionState);
          }
          if (CgmSdk.isDeviceLinked || isSdkBleLinked) {
            debugPrint(
              '[BLE] restore ok attempt=$attempt '
              'sdkLinked=${CgmSdk.isDeviceLinked} uiLinked=$isSdkBleLinked '
              'uiConn=$connection',
            );
            lastError = null;
            break;
          }
          lastError = 'not linked after restoreSensorLink';
          debugPrint('[BLE] restore attempt $attempt: still not linked');
        } catch (e) {
          lastError = e;
          debugPrint('[BLE] restore attempt $attempt/${delaysMs.length} failed: $e');
        }
        if (attempt < delaysMs.length) {
          await Future<void>.delayed(
            Duration(milliseconds: delaysMs[attempt - 1]),
          );
        }
      }
      if (lastError != null) {
        debugPrint(
          '[BLE] ensureBleBackgroundCollection ended without link: $lastError '
          '(runner backoff continues in background)',
        );
      }

      wear = await CgmSdk.currentWear() ?? wear;
      // Keep last reading on Home until a fresh BLE frame arrives.
      await restoreLastReadingForHome();
      _bumpTelemetry();
    } catch (e, stack) {
      reportAppError('AppController.ensureBleBackgroundCollection', e, stack);
    } finally {
      if (!gate.isCompleted) gate.complete();
      if (identical(_bleRestoreInFlight, gate.future)) {
        _bleRestoreInFlight = null;
      }
    }
  }
  Future<void> _maybeRequestBatteryOptimizationExemption() async {
    if (!Platform.isAndroid || !hasPairedSensor) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(AppControllerBase._batteryOptAskedKey) == true) return;
      final status = await Permission.ignoreBatteryOptimizations.status;
      if (status.isGranted) {
        await prefs.setBool(AppControllerBase._batteryOptAskedKey, true);
        return;
      }
      await Permission.ignoreBatteryOptimizations.request();
      await prefs.setBool(AppControllerBase._batteryOptAskedKey, true);
    } catch (e) {
      debugPrint('[BatteryOpt] request skipped: $e');
    }
  }
  Future<void> _startBluetoothConnectionGuard() async {
    // Local notifications must be ready before the first BT-off event.
    try {
      await NotificationService.instance.initialize(apiService: api);
    } catch (_) {}

    final guard = BluetoothConnectionGuard.instance;
    guard.shouldMonitor = () {
      if (!authenticated || !sdkReady) return false;
      final sessionStatus =
          '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
      final sessionLive =
          sessionStatus == 'warming_up' || sessionStatus == 'active';
      // Active or warming-up sensor session / bound wear / live BLE link.
      return sessionLive ||
          hasPairedSensor ||
          activeSensor != null ||
          connection == CgmConnectionState.connected ||
          connection == CgmConnectionState.reconnecting;
    };
    guard.onAdapterChanged = (on) {
      bluetoothAdapterOn = on;
      if (!on &&
          (hasPairedSensor ||
              connection == CgmConnectionState.connected ||
              connection == CgmConnectionState.reconnecting)) {
        // Soft reconnecting UI — do not clear warmup / session.
        if (connection == CgmConnectionState.connected) {
          connection = CgmConnectionState.reconnecting;
        }
      }
      _bumpTelemetry();
      notifyListeners();
    };
    guard.onBluetoothRestored = _onBluetoothRestoredByGuard;
    await guard.start();
    bluetoothAdapterOn = guard.isBluetoothOn;
    debugPrint(
      '[BtGuard] wired shouldMonitor=${guard.shouldMonitor?.call()} '
      'btOn=${guard.isBluetoothOn} paired=$hasPairedSensor',
    );
  }
  Future<void> _onBluetoothRestoredByGuard() async {
    if (!sdkReady || !authenticated) return;
    try {
      // Single-flight restore — do not call CgmSdk.connect() again here.
      await ensureBleBackgroundCollection();
      await flushPendingUploads();
      unawaited(refreshHistory());
      _bumpTelemetry();
    } catch (e, stack) {
      reportAppError('AppController.bluetoothRestored', e, stack);
    }
  }
  Future<void> _promoteKnownBleSession(Map<String, dynamic>? session) async {
    final sensorId =
        '${session?['sensorId'] ?? session?['sensor_id'] ?? activeSensor?['sensorIdentifier'] ?? wear?.sensorSn ?? wear?.deviceId ?? ''}'
            .trim();
    if (sensorId.isEmpty) return;
    try {
      final updated = await api.activateSensorSession(
        sensorId: sensorId,
        skipWarmup: true,
      );
      activeSensorSession = updated;
      await SensorSessionStore.save(updated, accountId: _warmupAccountId);
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: true);
      _cachedWarmupEndsAt = null;
      notifyListeners();
    } catch (e) {
      debugPrint('[Warmup] known-BLE promote failed: $e');
    }
  }
  /// Refresh warm-up / active session from `sensor_sessions` (DB).
  /// Call on login and whenever Home needs a verified countdown.
  Future<void> refreshSensorSessionFromDb() => _syncSensorSession();

  Future<void> applyEmbeddedSensorSession(Map<String, dynamic> session) =>
      _syncSensorSession(
        fromStart: {'session': session},
        preferEmbedded: true,
      );

  /// Rewrite Circle Media `sensor_cooldown.json` from the current session
  /// (login **or** new sensor activate — must not keep a stale old timer).
  Future<void> _persistSensorCooldownFromSession(
    Map<String, dynamic>? session,
  ) async {
    if (session == null) {
      await SensorCooldownStore.instance.clear(accountId: _warmupAccountId);
      await WarmupTrustedClock.clear();
      return;
    }
    final status = '${session['status'] ?? ''}'.toLowerCase();
    // Re-anchor monotonic timer from server/session remaining (not wall clock).
    await WarmupTrustedClock.anchorFromSession(
      session,
      accountId: _warmupAccountId,
    );
    final rem = SensorSessionStore.remaining(session);
    final inCooldown = status == 'warming_up' && rem > Duration.zero;
    await SensorCooldownStore.instance.save(
      accountId: _warmupAccountId,
      sensorSession: session,
      sensorCooldown: {
        'inCooldown': inCooldown,
        'status': session['status'],
        'sensorId': session['sensorId'] ?? session['sensor_id'],
        'activatedAt':
            session['activatedAt'] ?? session['activated_at'] ?? session['startedAt'],
        'warmupEndsAt':
            session['warmupEndsAt'] ?? session['warmup_ends_at'],
        'remainingSeconds': rem.inSeconds,
      },
    );
    debugPrint(
      '[Cooldown] local file updated inCooldown=$inCooldown '
      'ends=${session['warmupEndsAt'] ?? session['warmup_ends_at']}',
    );
  }

  /// Apply `sensorSession` / `sensorCooldown` from login (or social) auth payload,
  /// persist under Circle Media/Data for offline cooldown routing.
  @override
  Future<void> applyAuthSensorCooldown(Map<String, dynamic> authRes) async {
    final cooldown = authRes['sensorCooldown'] is Map
        ? Map<String, dynamic>.from(authRes['sensorCooldown'] as Map)
        : null;
    final session = authRes['sensorSession'] is Map
        ? Map<String, dynamic>.from(authRes['sensorSession'] as Map)
        : null;

    await WarmupTrustedClock.anchorFromSession(
      session ?? cooldown,
      accountId: _warmupAccountId,
    );
    await SensorCooldownStore.instance.save(
      accountId: _warmupAccountId,
      sensorCooldown: cooldown,
      sensorSession: session,
    );

    // Trusted monotonic remaining — ignore phone wall clock.
    final inCooldown = SensorCooldownStore.isInCooldown({
      'sensorCooldown': cooldown,
      'sensorSession': session,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
    });

    if (session != null &&
        '${session['status'] ?? ''}'.toLowerCase() == 'warming_up' &&
        inCooldown) {
      // Already linked a sensor — skip device onboarding gate.
      await _clearDeviceSetupSkipped();
      await applyEmbeddedSensorSession(session);
      await _restoreWarmupDeadline(scheduleNotification: true);
      debugPrint(
        '[Auth] login sensorCooldown inCooldown=true ends=${session['warmupEndsAt']}',
      );
      return;
    }

    if (inCooldown) {
      final synth = SensorCooldownStore.sessionFromPayload({
        'sensorCooldown': cooldown,
        'sensorSession': session,
      });
      if (synth != null) {
        await _clearDeviceSetupSkipped();
        await applyEmbeddedSensorSession(synth);
        await _restoreWarmupDeadline(scheduleNotification: true);
        debugPrint('[Auth] login sensorCooldown synth session applied');
        return;
      }
    }

    // No active cooldown — clear stale local timer so Home can open.
    if (session != null &&
        '${session['status'] ?? ''}'.toLowerCase() == 'active') {
      await applyEmbeddedSensorSession(session);
    } else {
      activeSensorSession = null;
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: false);
      _cachedWarmupEndsAt = null;
    }
  }

  /// Cold start / offline: restore cooldown from Circle Media/Data file.
  @override
  Future<void> restoreLocalSensorCooldown() async {
    await WarmupTrustedClock.restore(accountId: _warmupAccountId);
    final payload = await SensorCooldownStore.instance.load(
      accountId: _warmupAccountId,
    );
    if (payload == null) return;

    if (SensorCooldownStore.isInCooldown(payload)) {
      final session = SensorCooldownStore.sessionFromPayload(payload);
      if (session != null) {
        await _clearDeviceSetupSkipped();
        await applyEmbeddedSensorSession(session);
        await _restoreWarmupDeadline(scheduleNotification: false);
        debugPrint(
          '[Auth] offline cooldown restored ends=${session['warmupEndsAt']}',
        );
      }
      return;
    }

    // Trusted timer finished while offline — drop cooldown, allow dashboard.
    await SensorCooldownStore.instance.clear(accountId: _warmupAccountId);
    await WarmupTrustedClock.clear();
    if ('${activeSensorSession?['status'] ?? ''}'.toLowerCase() ==
        'warming_up') {
      activeSensorSession = null;
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: true);
      _cachedWarmupEndsAt = null;
    }
    debugPrint('[Auth] offline cooldown expired — Home unlocked');
  }

  Future<void> _syncSensorSession({
    Map<String, dynamic>? fromStart,
    bool preferEmbedded = false,
  }) async {
    Map<String, dynamic>? session;
    var serverConfirmed = false;

    // Dashboard (and similar) already fetched session — skip a second HTTP call.
    if (preferEmbedded && fromStart?['session'] is Map) {
      session = Map<String, dynamic>.from(fromStart!['session'] as Map);
      serverConfirmed = true;
    } else {
      // Disabled: do not hit GET api/sensor/session from Flutter.
      // Use embedded payload (e.g. home dashboard) or local cache only.
      // try {
      //   session = await api.getSensorSession();
      //   serverConfirmed = true;
      // } on ApiException catch (e) {
      //   debugPrint('[Warmup] getSensorSession offline/error: $e');
      //   if (fromStart?['session'] is Map) {
      //     session = Map<String, dynamic>.from(fromStart!['session'] as Map);
      //   } else {
      //     session = await SensorSessionStore.load(accountId: _warmupAccountId);
      //   }
      //   serverConfirmed = false;
      // }
      if (fromStart?['session'] is Map) {
        session = Map<String, dynamic>.from(fromStart!['session'] as Map);
      } else {
        // Without Sensors/active + sensor/session, never revive a stale
        // warming_up cache for an account that has no sensor. Only keep a
        // local session when THIS account still has an in-progress prefs timer.
        final prefs = await SharedPreferences.getInstance();
        final rawEnd = prefs.getString(AppControllerBase._warmupEndsKey);
        final end = DateTime.tryParse(rawEnd ?? '')?.toLocal();
        final account =
            (prefs.getString(AppControllerBase._warmupAccountKey) ?? '')
                .trim()
                .toLowerCase();
        final prefsWarming = _warmupAccountId.isNotEmpty &&
            account == _warmupAccountId &&
            end != null &&
            DateTime.now().isBefore(end);
        if (prefsWarming) {
          session =
              await SensorSessionStore.load(accountId: _warmupAccountId);
          session ??= {
            'status': 'warming_up',
            'warmupEndsAt': end!.toUtc().toIso8601String(),
            'remainingSeconds': end.difference(DateTime.now()).inSeconds,
          };
        } else {
          session = null;
          await SensorSessionStore.clear();
          await _clearWarmupPrefs(prefs, cancelNotification: true);
          _cachedWarmupEndsAt = null;
        }
      }
      serverConfirmed = false;
    }

    if (session == null) {
      activeSensorSession = null;
      // API disabled: still wipe local warm-up so no-sensor logins leave the timer.
      await SensorSessionStore.clear();
      await _persistSensorCooldownFromSession(null);
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: true);
      _cachedWarmupEndsAt = null;
      _bumpTelemetry();
      notifyListeners();
      return;
    }

    activeSensorSession = session;
    await SensorSessionStore.save(session, accountId: _warmupAccountId);
    // New sensor / dashboard / login — always refresh local cooldown file.
    await _persistSensorCooldownFromSession(session);

    final status = '${session['status']}'.toLowerCase();
    // Countdown active only while DB says warming_up AND time remains.
    var warming = status == 'warming_up' &&
        SensorSessionStore.remaining(session) > Duration.zero;
    // Known BLE in CGMDevices → never keep a Home countdown.
    if (warming && knownBleSkipsWarmup) {
      warming = false;
      activeSensorSession = {
        ...session,
        'status': 'active',
        'remainingSeconds': 0,
      };
      unawaited(_promoteKnownBleSession(session));
    }
    final endsAt = session['warmupEndsAt'] ?? session['warmup_ends_at'];
    final activated =
        session['activatedAt'] ?? session['activated_at'];

    // Merge session clock into activeSensor so existing warmup getters work.
    if (activeSensor != null) {
      activeSensor = {
        ...activeSensor!,
        'warmupEndsAt': endsAt,
        if (activated != null) 'activatedAt': activated,
        'inWarmup': warming,
        'status': warming ? 'Warmup' : 'Active',
      };
    }
    if (!warming || pastWarmupBySensorAge || knownBleSkipsWarmup) {
      // Active in DB, known BLE, or aged past 2h — drop false countdown.
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: true);
      _cachedWarmupEndsAt = null;
      if ((pastWarmupBySensorAge || knownBleSkipsWarmup) &&
          status == 'warming_up') {
        debugPrint(
          '[Warmup] skipping countdown — known BLE or sensor past warm-up age',
        );
      }
    } else {
      await _persistWarmupDeadline({
        'warmupEndsAt': endsAt,
        if (activated != null) 'activatedAt': activated,
        'sensorIdentifier':
            session['sensorId'] ?? session['sensor_id'] ?? '',
        'inWarmup': true,
        'status': 'warming_up',
      });
    }
    _bumpTelemetry();
    // Leave SensorWarmupScreen + unlock network when DB status is active/ended.
    if (status == 'active' || status == 'ended' || !warming) {
      _bumpSession();
    }
    notifyListeners();
  }
  Future<void> loadActiveDeviceAndSensor() async {
    try {
      // Disabled: do not hit GET api/Sensors/active from Flutter.
      // Keep last known local activeSensor / binding; do not wipe warm-up.
      // Session still syncs from local store / embedded dashboard payload.
      await _syncSensorSession();
      notifyListeners();
      _bumpTelemetry();
      return;
      // final Map<String, dynamic>? sensorData;
      // try {
      //   sensorData = await api.getActiveSensor();
      // } on ApiException catch (e) {
      //   debugPrint('[Warmup] getActiveSensor failed: $e');
      //   return;
      // }
      // if (sensorData != null && sensorData.isNotEmpty) {
      //   activeSensor = sensorData;
      //   final deviceId = sensorData['deviceId'];
      //   final sensorId = sensorData['id'];
      //   if (deviceId != null) {
      //     final devIdInt = int.tryParse('$deviceId');
      //     if (devIdInt != null) {
      //       final sensorIdInt = int.tryParse('$sensorId');
      //       if (sensorIdInt != null) {
      //         _binding = BackendBinding(
      //           deviceId: devIdInt,
      //           sensorId: sensorIdInt,
      //         );
      //         await api.cacheBinding(deviceId: devIdInt, sensorId: sensorIdInt);
      //       }
      //       activeDevice = await api.getDevice(devIdInt);
      //     }
      //   }
      //   await _syncSensorSession(fromStart: sensorData);
      //   if (pastWarmupBySensorAge ||
      //       _sessionAlreadyActive ||
      //       knownBleSkipsWarmup) {
      //     await _clearStaleWarmupPrefsIfPastAge();
      //     final prefs = await SharedPreferences.getInstance();
      //     await _clearWarmupPrefs(prefs, cancelNotification: true);
      //     _cachedWarmupEndsAt = null;
      //     if (knownBleSkipsWarmup &&
      //         '${activeSensorSession?['status']}'.toLowerCase() ==
      //             'warming_up') {
      //       unawaited(_promoteKnownBleSession(activeSensorSession));
      //     }
      //   } else if (activeSensorSession == null) {
      //     await _persistWarmupDeadline(null, forceClear: true);
      //   }
      // } else {
      //   activeSensor = null;
      //   activeSensorSession = null;
      //   await SensorSessionStore.clear();
      //   await _persistWarmupDeadline(null, forceClear: true);
      //   final devices = await api.getDevices();
      //   if (devices.isNotEmpty) {
      //     activeDevice = devices.first as Map<String, dynamic>;
      //   }
      // }
      // notifyListeners();
      // _bumpTelemetry();
    } catch (_) {}
  }
  Future<void> onAppResumed() async {
    // Catch BT toggles missed while suspended (especially iOS Control Center).
    await runIsolated(
      'AppController.resume.btGuard',
      BluetoothConnectionGuard.instance.syncOnResume,
    );
    // Immediate soft-reconnect label before async BLE work so Home/Profile
    // never flash Disconnected / "Device is not connected" on reopen.
    if (sdkReady &&
        hasPairedSensor &&
        connection != CgmConnectionState.connected) {
      connection = CgmConnectionState.reconnecting;
      _bumpTelemetry();
    }
    // Re-assert BLE collection first — OEM killers may have paused the link.
    await runIsolated(
      'AppController.resume.ble',
      ensureBleBackgroundCollection,
    );
    await TrustedWallClock.prime();
    await runIsolated('AppController.resume.flushUploads', flushPendingUploads);
    await runIsolated(
      'AppController.resume.warmup',
      checkWarmupFinished,
    );
    if (!authenticated) {
      _bumpTelemetry();
      return;
    }
    // Warm-up screen: Auth-only — skip device / alerts / hub / wellness HTTP.
    if (AxiosInstance.warmupNetworkLock) {
      await runIsolated('AppController.resume.warmup', checkWarmupFinished);
      _bumpTelemetry();
      return;
    }
    unawaitedIsolated(
      'AppController.resume.wellnessQueue',
      _flushWellnessOfflineQueue,
    );
    await runIsolated(
      'AppController.resume.device',
      loadActiveDeviceAndSensor,
    );
    unawaitedIsolated(
      'AppController.resume.alerts',
      () => loadAlerts(pageSize: 25),
    );
    unawaitedIsolated('RealtimeHub.resume', _connectRealtimeHub);
    _bumpTelemetry();
  }
  /// Clock finished on SensorWarmupScreen — leave UI using local session only.
  /// Server reconcile runs after [warmupNetworkLock] clears.
  ///
  /// Uses [WarmupTrustedClock] so changing the phone clock cannot skip this.
  Future<void> finishWarmupLocally() async {
    await WarmupTrustedClock.prime();
    final ends = SensorSessionStore.warmupEndsAt(activeSensorSession);
    if (WarmupTrustedClock.isStillWarming(endsAtUtcFallback: ends)) {
      debugPrint(
        '[Warmup] finish blocked — trusted remaining='
        '${WarmupTrustedClock.remaining(endsAtUtcFallback: ends).inMinutes}m '
        '(phone clock ignored)',
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();

    if (activeSensorSession != null) {
      final ready = <String, dynamic>{
        ...activeSensorSession!,
        'status': 'active',
        'remainingSeconds': 0,
      };
      activeSensorSession = ready;
      await SensorSessionStore.save(ready, accountId: _warmupAccountId);
      await _persistSensorCooldownFromSession(ready);
    } else {
      await _persistSensorCooldownFromSession(null);
    }
    await WarmupTrustedClock.clear();
    await _clearWarmupPrefs(prefs, cancelNotification: false);
    await _notifySensorReadyIfNeeded(prefs);
    // Drop readings taken during warm-up — they must not hit MySQL.
    await _dropWarmupPeriodUploadRows(ends);
    _bumpTelemetry();
    _bumpSession(); // unlocks APIs
    if (authenticated) {
      unawaited(loadActiveDeviceAndSensor());
      unawaited(flushPendingUploads());
    }
  }

  /// Remove queued rows whose measurementTime is still inside warm-up.
  Future<void> _dropWarmupPeriodUploadRows(DateTime? warmupEndsAtUtc) async {
    if (warmupEndsAtUtc == null) return;
    try {
      final queued = await _readUploadQueue();
      if (queued.isEmpty) return;
      final endsMs = warmupEndsAtUtc.toUtc().millisecondsSinceEpoch;
      final kept = <Map<String, dynamic>>[];
      var dropped = 0;
      for (final row in queued) {
        final raw = row['measurementTime'];
        final mt = DateTime.tryParse('$raw')?.toUtc();
        if (mt != null && mt.millisecondsSinceEpoch < endsMs) {
          dropped++;
          continue;
        }
        kept.add(row);
      }
      if (dropped == 0) return;
      await _writeUploadQueue(kept);
      debugPrint(
        '[Warmup] dropped $dropped warm-up-period queue row(s); '
        'kept ${kept.length}',
      );
    } catch (e) {
      debugPrint('[Warmup] drop warm-up queue rows failed: $e');
    }
  }

  Future<void> checkWarmupFinished() async {
    // Warm-up screen: finish only when trusted (monotonic) remaining is 0.
    if (AxiosInstance.warmupNetworkLock) {
      await WarmupTrustedClock.prime();
      await finishWarmupLocally();
      return;
    }

    final prefs = await SharedPreferences.getInstance();

    // Server already active (skipWarmup / ready) — clear stale local timers.
    if (_sessionAlreadyActive) {
      await _clearWarmupPrefs(prefs, cancelNotification: false);
      _bumpTelemetry();
      _bumpSession();
      return;
    }

    // Prefer live SDK wear clock when the device still reports warmup.
    final sdkEnd = _sdkWarmupDeadline;
    if (latest?.warmup == true &&
        sdkEnd != null &&
        DateTime.now().isBefore(sdkEnd)) {
      final prev = prefs.getString(AppControllerBase._warmupEndsKey);
      final sdkIso = sdkEnd.toUtc().toIso8601String();
      if (prev != sdkIso) {
        await _persistWarmupDeadline({
          'warmupEndsAt': sdkIso,
          'activatedAt': wear?.activatedAt.toUtc().toIso8601String(),
          'inWarmup': true,
          'status': 'warming_up',
          'sensorIdentifier':
              '${wear?.sensorSn ?? wear?.transmitterSn ?? wear?.deviceId ?? ''}',
        });
      }
      _bumpTelemetry();
      return;
    }

    final raw = prefs.getString(AppControllerBase._warmupEndsKey);
    final end = DateTime.tryParse(raw ?? '')?.toLocal() ?? _rawWarmupDeadline;
    if (end == null || DateTime.now().isBefore(end)) return;

    final sessionStatus =
        '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (sessionStatus == 'active' && latest?.warmup != true) {
      await _clearWarmupPrefs(prefs, cancelNotification: false);
      _bumpTelemetry();
      return;
    }

    // Clock done but BLE not ready → stay in "waiting for sensor".
    if (!isBleSensorReady) {
      debugPrint('[Warmup] clock elapsed; waiting for BLE readiness');
      _bumpTelemetry();
      return;
    }

    final sessionId = int.tryParse('${activeSensorSession?['id'] ?? ''}');
    if (authenticated && sessionId != null) {
      try {
        final ready = await api.markSensorSessionReady(
          id: sessionId,
          bleReady: true,
        );
        activeSensorSession = ready;
        await SensorSessionStore.save(ready, accountId: _warmupAccountId);
      } catch (e) {
        debugPrint('[Warmup] mark ready failed: $e');
        _bumpTelemetry();
        return;
      }
    } else if (authenticated && sessionId == null) {
      // No session id cached — refresh then retry once readiness is known.
      unawaited(loadActiveDeviceAndSensor());
      _bumpTelemetry();
      return;
    }

    await _clearWarmupPrefs(prefs, cancelNotification: false);
    await _notifySensorReadyIfNeeded(prefs);
    _bumpTelemetry();
    // Leave SensorWarmupScreen → Home when session is no longer warming.
    _bumpSession();
    if (authenticated) {
      unawaited(loadActiveDeviceAndSensor());
    }
  }
  Future<void> sendPhoneHardwareLogs() async {
    try {
      String deviceModel = 'Unknown Device';
      String osVersion = Platform.operatingSystemVersion;
      final platform = Platform.operatingSystem;

      if (Platform.isAndroid) {
        deviceModel = Platform.environment['MODEL'] ?? 'Android Device';
      } else if (Platform.isIOS) {
        deviceModel = 'Apple Device';
      } else {
        deviceModel = Platform.operatingSystem;
      }

      await api.logPhoneHardware(
        deviceModel: deviceModel,
        osVersion: osVersion,
        platform: platform,
        appVersion: '4.0.0',
      );
    } catch (_) {
      // Telemetry log error silently ignored
    }
  }
  Future<void> setDeviceType(String type) async {
    selectedDeviceType = type;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_device_type', type);
    notifyListeners();
  }
  Future<void> requestPermissions() async {
    final permissions = <Permission>[
      if (Platform.isAndroid) ...[
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.notification,
      ] else if (Platform.isIOS)
        Permission.bluetooth,
      Permission.camera,
    ];
    final result = await permissions.request();
    if (result.values.any((x) => x.isPermanentlyDenied)) {
      throw const ApiException(
        'A required permission is permanently denied. Open system settings.',
      );
    }
    if (result.values.any((x) => x.isDenied)) {
      throw const ApiException(
        'Bluetooth, notification, and camera permissions are required.',
      );
    }
  }
  Future<void> scan() async {
    await _run(() async {
      await requestPermissions();
      if (!sdkReady) {
        await CgmSdk.init(
          config: SdkConfig(
            logLevel: LogLevel.info,
            foregroundNotice: 'Circle glucose monitoring is active',
            minBatteryMv: AppConfig.minBatteryMv,
            warmupMinutes: AppConfig.sensorWarmupMinutes,
          ),
        );
        sdkReady = true;
      }
      scanResults = [];
      notifyListeners();
      await for (final device in CgmSdk.scan(timeoutSeconds: 10)) {
        if (!scanResults.any((x) => x.deviceId == device.deviceId)) {
          scanResults = [...scanResults, device];
          notifyListeners();
        }
      }
    });
  }
  Future<void> bindQr(String rawQr) async {
    await _run(() async {
      await requestPermissions();
      if (!sdkReady) {
        await CgmSdk.init(
          config: SdkConfig(
            logLevel: LogLevel.info,
            foregroundNotice: 'Circle glucose monitoring is active',
            minBatteryMv: AppConfig.minBatteryMv,
            warmupMinutes: AppConfig.sensorWarmupMinutes,
          ),
        );
        sdkReady = true;
      }
      final qr = CgmSdk.parseQrCode(rawQr.trim());
      final calibration =
          qr.calibration ??
          const AlgoParams(tempCoef1: 2.8632, tempCoef2: -0.04);
      final transmitterSn = qr.transmitterSn ?? qr.deviceId;
      final sensorSn = qr.sensorSn ?? qr.deviceId;
      debugPrint(
        '[QR BIND] parsed deviceId=${qr.deviceId} form=${qr.form} '
        'tx=$transmitterSn sensor=$sensorSn — waiting for BLE CONNECT YES/NO',
      );
      try {
        wear = await CgmSdk.bind(
          deviceId: qr.deviceId,
          form: qr.form,
          calibration: calibration,
          expireDate: qr.expireDate,
          transmitterSn: transmitterSn,
          sensorSn: sensorSn,
          beforeActivate: (check) async {
            try {
              _binding = await api.activateDevice(
                deviceSerial: transmitterSn,
                sensorSerial: sensorSn,
                form: qr.form,
                bluetoothName: check.bluetoothAddr,
                batteryMv: check.batteryMv,
                accountId: _warmupAccountId,
              );
              return BeforeActivateResult.proceed(wearId: _binding!.sensorId);
            } catch (e) {
              return BeforeActivateResult.abort('$e');
            }
          },
        );
        debugPrint(
          '[QR BIND] CONNECTED: YES deviceId=${qr.deviceId} '
          'wearId=${wear?.wearId}',
        );
      } catch (e) {
        debugPrint(
          '[QR BIND] CONNECTED: NO deviceId=${qr.deviceId} '
          'exact issue: $e',
        );
        // Never cloud-activate after a real BLE reject (low voltage / connect).
        // Debug simulator fallback is only for non-BLE failures.
        if (e is CgmSdkException &&
            (e.code == CgmErrorCode.lowVoltage ||
                e.code == CgmErrorCode.connectFailed ||
                e.code == CgmErrorCode.deviceExpired ||
                e.code == CgmErrorCode.deviceNotFound)) {
          rethrow;
        }
        if (!kDebugMode) rethrow;
        _binding = await api.activateDevice(
          deviceSerial: transmitterSn,
          sensorSerial: sensorSn,
          form: qr.form,
          bluetoothName: qr.deviceId,
          batteryMv: 3000,
          accountId: _warmupAccountId,
        );
      }
      if (_binding?.session != null) {
        // New sensor activate → rewrite sensor_cooldown.json with new warmupEndsAt.
        await _syncSensorSession(fromStart: {
          'session': _binding!.session,
        });
      }
      // New first-wear cooldown: drop any prior local reading / upload queue so
      // pre-calibration BLE noise cannot land in Media/Data or the DB.
      final newStatus =
          '${_binding?.session?['status'] ?? activeSensorSession?['status'] ?? ''}'
              .toLowerCase();
      if (newStatus == 'warming_up') {
        latest = null;
        history = [];
        lastLiveAt = null;
        _clearHomeDisplayed();
        await _clearPersistedHomeLastReading();
        await _clearUploadQueue();
        debugPrint(
          '[Warmup] cleared local glucose + upload queue for cooldown sensor',
        );
      }
      await loadActiveDeviceAndSensor();
      await refreshHistory();
      await _clearDeviceSetupSkipped();
      await ensureBleBackgroundCollection();
      // Route to cooldown page if new session is warming_up.
      _bumpSession();
      _bumpTelemetry();
    });
  }
  Future<void> disconnectSensor() async {
    try {
      await CgmSdk.disconnect();
      if (connection == CgmConnectionState.connected) {
        connection = CgmConnectionState.reconnecting;
      }
      _bumpTelemetry();
      notifyListeners();
    } catch (e, stack) {
      reportAppError('AppController.disconnectSensor', e, stack);
    }
  }
  Future<void> reconnectSensor() async {
    if (!sdkReady) return;
    try {
      // Soft UI may still say Connected during hold — force Reconnecting when
      // the real GATT link is down so Home does not look idle.
      if (!isSdkBleLinked) {
        connection = CgmConnectionState.reconnecting;
        _bumpTelemetry();
      }
      // Uses the same single-flight restore as lifecycle (no second connect).
      await ensureBleBackgroundCollection();
      _bumpTelemetry();
    } catch (e, stack) {
      reportAppError('AppController.reconnectSensor', e, stack);
      rethrow;
    }
  }
  Future<void> unbind() async {
    await permanentlyUnpairSensor(
      confirmPhrase: 'UNPAIR',
      code: '',
      acknowledgeCannotRepair: true,
      acknowledgeLifeLost: true,
      acknowledgeMonitoringStops: true,
      acknowledgeReplacementRequired: true,
      reason: 'legacy_unbind',
      skipApiConfirm: true,
    );
  }
  Future<void> permanentlyUnpairSensor({
    required String confirmPhrase,
    String code = '',
    required bool acknowledgeCannotRepair,
    required bool acknowledgeLifeLost,
    required bool acknowledgeMonitoringStops,
    required bool acknowledgeReplacementRequired,
    String? reason,
    bool skipApiConfirm = false,
  }) async {
    await _run(() async {
      if (!skipApiConfirm) {
        try {
          await api.permanentlyUnpairSensor(
            confirmPhrase: confirmPhrase,
            code: code,
            acknowledgeCannotRepair: acknowledgeCannotRepair,
            acknowledgeLifeLost: acknowledgeLifeLost,
            acknowledgeMonitoringStops: acknowledgeMonitoringStops,
            acknowledgeReplacementRequired: acknowledgeReplacementRequired,
            reason: reason,
          );
        } catch (e) {
          // Still allow local unbind if session already gone on server.
          debugPrint('[Unpair] API permanentlyUnpair: $e');
          rethrow;
        }
      } else {
        try {
          await api.deactivateDevice();
        } catch (_) {}
      }

      try {
        final current = await CgmSdk.currentWear();
        if (current != null) await CgmSdk.unbind();
      } catch (e) {
        debugPrint('[Unpair] SDK unbind: $e');
      }

      wear = null;
      latest = null;
      _clearHomeDisplayed();
      deviceStatus = null;
      activeSensor = null;
      activeSensorSession = null;
      activeDevice = null;
      history = [];
      _binding = null;
      await api.clearBackendBinding();
      await SensorSessionStore.clear();
      await _persistWarmupDeadline(null, forceClear: true);
      _bumpSession();
      _bumpTelemetry();
    });
  }
}
