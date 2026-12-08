part of 'app_controller.dart';

mixin GlucoseSyncControllerMixin on AppControllerBase {
  void _clearHomeDisplayed() {
    _homeDisplayedSample = null;
    _homeDisplayedAt = null;
  }

  Future<void> _persistHomeLastReading(GlucoseSample sample) async {
    await HomeLastReadingStore.instance.save(
      sample,
      accountId: _warmupAccountId,
    );
  }

  Future<void> _clearPersistedHomeLastReading() async {
    await HomeLastReadingStore.instance.clear(accountId: _warmupAccountId);
  }

  Future<GlucoseSample?> _loadPersistedHomeLastReading() async {
    return HomeLastReadingStore.instance.load(accountId: _warmupAccountId);
  }

  /// Warm-up is UI-only — never drop BLE samples from Home / History / DB.
  bool _sampleBlockedByCooldown(GlucoseSample sample) => false;

  /// Excel pocket / bad skew can stamp measureTime ahead of wall clock (e.g.
  /// Home stuck at 1:19 while phone is 12:38). Never show those as "last".
  static const _futureReadingGrace = Duration(minutes: 2);

  bool _isFutureDatedReading(GlucoseSample sample, {DateTime? now}) {
    final n = now ?? DateTime.now();
    return sample.measuredAt.toLocal().isAfter(n.add(_futureReadingGrace));
  }

  bool _maybeUpdateHomeDisplay(GlucoseSample sample, {bool force = false}) {
    if (sample.value == null) return false;
    // Cooldown / pre-calibration samples must not become Home "last reading".
    if (_sampleBlockedByCooldown(sample)) return false;
    final now = DateTime.now();
    if (_isFutureDatedReading(sample, now: now)) {
      debugPrint(
        '[HOME] skip future-dated reading seq=${sample.seq} '
        'at=${sample.measuredAt.toLocal()}',
      );
      return false;
    }
    final current = _homeDisplayedSample;
    final currentIsFuture =
        current != null && _isFutureDatedReading(current, now: now);
    if (force ||
        current == null ||
        current.value == null ||
        currentIsFuture) {
      _homeDisplayedSample = sample;
      _homeDisplayedAt = now;
      unawaited(_persistHomeLastReading(sample));
      return true;
    }

    final newerByTime = sample.measuredAt.isAfter(current.measuredAt);
    final newerBySeq =
        sample.wearId == current.wearId && sample.seq > current.seq;
    final isNewer = newerByTime || newerBySeq;
    // Never replace the card with an older reading.
    if (!isNewer) return false;

    final cadenceElapsed = _homeDisplayedAt == null ||
        now.difference(_homeDisplayedAt!) >=
            AppControllerBase._homeLiveDisplayInterval;
    // Card painted from an old DB/local seed (e.g. 9:59) while phone clock is
    // already later — allow the first newer live sample through immediately.
    final displayedReadingStale = now
            .difference(current.measuredAt.toLocal())
            .abs() >
        AppControllerBase._liveFreshWindow;

    if (!cadenceElapsed && !displayedReadingStale) {
      return false;
    }

    _homeDisplayedSample = sample;
    _homeDisplayedAt = now;
    unawaited(_persistHomeLastReading(sample));
    return true;
  }

  /// Pick the newest usable sample (live / history) and push it onto the Home card.
  bool _promoteNewestToHomeDisplay({bool force = false}) {
    GlucoseSample? best;
    void consider(GlucoseSample? s) {
      if (s == null || s.value == null) return;
      if (_isFutureDatedReading(s)) return;
      final current = best;
      if (current?.value == null ||
          s.measuredAt.isAfter(current!.measuredAt) ||
          (s.wearId == current.wearId && s.seq > current.seq)) {
        best = s;
      }
    }

    consider(latest);
    if (history.isNotEmpty) {
      for (var i = history.length - 1; i >= 0; i--) {
        final s = history[i];
        if (s.value == null) continue;
        consider(s);
        break; // history is time-sorted; last usable near the end is enough
      }
    }
    // Prefer the true newest in the tail (scan last ~30 in case of disorder).
    if (history.length > 1) {
      final start = history.length > 30 ? history.length - 30 : 0;
      for (var i = start; i < history.length; i++) {
        consider(history[i]);
      }
    }
    if (best?.value == null) return false;
    latest = best;
    return _maybeUpdateHomeDisplay(best!, force: force);
  }

  void _ensureHomeDisplayTimer() {
    _homeDisplayTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      var changed = _promoteNewestToHomeDisplay();
      // Flip Home off "Connected · live" when the last packet ages out.
      if (isSdkBleLinked && !hasFreshLiveGlucose) {
        changed = true;
      }
      if (changed) _bumpTelemetry();
    });
  }
  Future<List<Map<String, dynamic>>> _readUploadQueue() =>
      _uploadQueueStore.read();

  Future<void> _writeUploadQueue(List<Map<String, dynamic>> rows) =>
      _uploadQueueStore.write(rows);

  Future<void> _clearUploadQueue() => _uploadQueueStore.clear();

  void _scheduleBulkUpload({bool forceNow = false}) {
    if (!authenticated) return;
    if (forceNow) {
      _uploadQueueTimer?.cancel();
      _uploadQueueTimer = null;
      _uploadRetryTimer?.cancel();
      _uploadRetryTimer = null;
      unawaited(flushPendingUploads());
      return;
    }
    // Flush ASAP — live + backfill should hit DB without a 5‑min wait.
    _uploadQueueTimer?.cancel();
    final delay = GlucoseUploadQueueStore.bulkInterval;
    if (delay <= Duration.zero) {
      _uploadQueueTimer = null;
      unawaited(flushPendingUploads());
      return;
    }
    _uploadQueueTimer = Timer(delay, () {
      _uploadQueueTimer = null;
      unawaited(flushPendingUploads());
    });
  }
  void _scheduleFailedRetry() {
    if (!authenticated) return;
    _uploadRetryTimer ??= Timer(GlucoseUploadQueueStore.failRetryInterval, () {
      _uploadRetryTimer = null;
      unawaited(flushPendingUploads());
    });
  }
  Future<void> restoreLastReadingForHome() async {
    if (_homeDisplayedSample?.value != null) return;

    // 1) Account-scoped persisted Home card (works offline / before BLE).
    GlucoseSample? seed = await _loadPersistedHomeLastReading();
    if (seed != null && _sampleBlockedByCooldown(seed)) {
      seed = null;
      await _clearPersistedHomeLastReading();
    }

    // 2) Local SDK / in-memory — only when THIS account owns a sensor link.
    final ownsSensor =
        activeSensor != null || _binding != null || wear != null;
    if (seed?.value == null && ownsSensor) {
      seed = latest;
      if (seed != null && _sampleBlockedByCooldown(seed)) seed = null;
      if (seed?.value == null) {
        try {
          final sdkLatest = await CgmSdk.latest();
          if (sdkLatest != null && !_sampleBlockedByCooldown(sdkLatest)) {
            seed = sdkLatest;
          }
        } catch (_) {}
      }
      if (seed?.value == null && history.isNotEmpty) {
        for (var i = history.length - 1; i >= 0; i--) {
          if (history[i].value != null &&
              !_sampleBlockedByCooldown(history[i])) {
            seed = history[i];
            break;
          }
        }
      }
    }

    // No sensor for this account and no persisted card → leave Home empty.
    if (seed?.value == null) return;
    latest ??= seed;
    // force: true so reopen immediately paints the last known value.
    if (_maybeUpdateHomeDisplay(seed!, force: true)) {
      _bumpTelemetry();
    }
  }
  /// Independent upload worker (lane 3). Never blocks BLE reconnect or packet
  /// ingest. No-ops when the local queue is empty or the network is down.
  Future<void> flushPendingUploads() async {
    if (!authenticated) return;
    if (_uploadQueueFlushing) return;
    // Product rule: no MySQL inserts during real warm-up (trusted clock).
    if (needsSensorWarmup || isSensorWarming) {
      debugPrint('[GLUCOSE-UPLOAD] deferred — still in warm-up');
      return;
    }
    // Cheap empty check before DNS probe — do not hit network with nothing to send.
    final pending = await _readUploadQueue();
    if (pending.isEmpty) return;
    if (!await _networkReachable()) {
      debugPrint(
        '[GLUCOSE-UPLOAD] ${pending.length} queued — offline, keep local',
      );
      return;
    }
    await _flushUploadQueue();
  }
  Future<bool> _networkReachable() async {
    try {
      final host = Uri.tryParse(AppConfig.apiBaseUrl)?.host;
      final probe = (host != null && host.isNotEmpty) ? host : 'dns.google';
      final result = await InternetAddress.lookup(probe)
          .timeout(const Duration(seconds: 2));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }
  Future<void> refreshHistory() async {
    if (!sdkReady) return;
    // Do not load another account's local SDK history onto this Home.
    if (activeSensor == null && _binding == null && wear == null) {
      await runIsolated(
        'AppController.hydrateRecentGlucose',
        hydrateRecentGlucoseFromServer,
      );
      _bumpTelemetry();
      return;
    }
    try {
      history = await CgmSdk.query(
        from: DateTime.now().subtract(const Duration(hours: 24)),
        limit: AppControllerBase._maxUiHistory,
      );
      _trimHistory();
      final queried = history.isEmpty ? await CgmSdk.latest() : history.last;
      final liveFresh = lastLiveAt != null &&
          DateTime.now().difference(lastLiveAt!) < const Duration(minutes: 10);
      if (!liveFresh) {
        latest = queried;
        // Keep / restore Home last reading after reopen (force if card empty).
        if (queried != null) {
          _maybeUpdateHomeDisplay(
            queried,
            force: _homeDisplayedSample?.value == null,
          );
        }
      } else {
        await restoreLastReadingForHome();
      }
    } catch (e, stack) {
      reportAppError('AppController.refreshHistory', e, stack);
    }
    // History screen reads the DB; Home must too or Live looks empty after restart.
    await runIsolated(
      'AppController.hydrateRecentGlucose',
      hydrateRecentGlucoseFromServer,
    );
    _bumpTelemetry();
    // Pull-to-refresh: enqueue any local samples, then push the file queue now.
    if (history.isNotEmpty) {
      await runIsolated(
        'AppController.uploadHistory',
        () => _upload(history),
      );
    }
    await flushPendingUploads();
  }
  Future<void> refreshLiveGlucose() async {
    if (!sdkReady || refreshingLive) return;
    refreshingLive = true;
    notifyListeners();
    _bumpTelemetry();
    try {
      if (wear == null && _binding == null) {
        error = 'No sensor bound. Connect a device first.';
        return;
      }

      GlucoseSample? pulled;
      try {
        pulled = await CgmSdk.fetchInstantReading();
        debugPrint(
          '[Home] instant sensor pull seq=${pulled?.seq} value=${pulled?.value}',
        );
      } catch (e) {
        debugPrint('[Home] instant sensor pull failed: $e');
      }

      if (pulled?.value != null) {
        final instant = pulled!;
        latest = instant;
        lastLiveAt = DateTime.now();
        _appendHistory([instant]);
        // Force the newest local/live sample onto the card (not stale DB 9:59).
        _promoteNewestToHomeDisplay(force: true);
        unawaited(_maybeLocalGlucoseAlert(instant));
        // Refresh / reload: queue + sync-bulk immediately (not single POST).
        await _upload([instant], fromLive: true, forceImmediate: true);
        await flushPendingUploads();
        _bumpTelemetry();
        return;
      }

      if (_sdkConnection == CgmConnectionState.connected) {
        try {
          final info = await CgmSdk.deviceInfo();
          final prev = deviceStatus;
          deviceStatus = DeviceStatus(
            connected: true,
            batteryMv: info.batteryMv,
            temperature: prev?.temperature,
            latestSeq: info.latestSeq,
            measuring: info.measuring,
            flashFull: prev?.flashFull ?? false,
            warmupRemainingMin: prev?.warmupRemainingMin ?? 0,
            remainingDays: sensorLifeRemainingDays,
            abnormal: prev?.abnormal,
          );
        } catch (e) {
          debugPrint('[Home] live reload deviceInfo: $e');
        }
      }

      // Instant pull failed — show last stored sample on the card, but do NOT
      // bump lastLiveAt (that would falsely claim "Connected · live").
      final sample = await CgmSdk.latest();
      if (sample?.value != null) {
        latest = sample;
        _appendHistory([sample!]);
        _promoteNewestToHomeDisplay(force: true);
        debugPrint(
          '[Home] showing stored sample seq=${sample.seq} '
          '(not marking live — no fresh device frame)',
        );
      } else if (_sdkConnection != CgmConnectionState.connected) {
        error = 'Sensor is not connected. Keep the phone close and try again.';
      } else {
        error =
            'Sensor did not return a reading yet. Keep the phone close and try again.';
      }
      await flushPendingUploads();
      unawaited(refreshHistory());
      _promoteNewestToHomeDisplay(force: true);
      _bumpTelemetry();
    } catch (e) {
      error = 'Could not refresh sensor reading.';
      debugPrint('[Home] live reload failed: $e');
    } finally {
      refreshingLive = false;
      notifyListeners();
      _bumpTelemetry();
    }
  }
  static GlucoseSample? sampleFromServerRow(Map<String, dynamic> row) {
    final atRaw = row['measurementTime'] ?? row['MeasurementTime'];
    // API/MySQL times are UTC; show on device region clock.
    final at = DeviceTime.parseApi(atRaw);
    if (at == null) return null;
    final mgRaw = row['glucoseValue'] ?? row['GlucoseValue'];
    final mg = mgRaw == null ? null : (mgRaw as num).toDouble();
    return GlucoseSample(
      wearId: (row['sensorId'] as num?)?.toInt() ??
          (row['SensorId'] as num?)?.toInt() ??
          0,
      seq: (row['sequenceNumber'] as num?)?.toInt() ??
          (row['SequenceNumber'] as num?)?.toInt() ??
          0,
      measuredAt: at,
      value: mg == null ? null : mg / 18.0182,
      warmup: false,
      abnormal: mg == null,
      source: 'server',
      temperature: (row['deviceTemperatureC'] as num?)?.toDouble() ??
          (row['DeviceTemperatureC'] as num?)?.toDouble(),
      voltage: (row['batteryVoltageMv'] as num?)?.toDouble() ??
          (row['BatteryVoltageMv'] as num?)?.toDouble(),
    );
  }
  Future<Map<String, dynamic>> fetchGlucoseHistoryPage({
    required DateTime startUtc,
    required DateTime endUtc,
    int page = 1,
    int pageSize = 50,
    int? sensorId,
    double? minMg,
    double? maxMg,
  }) {
    return api.getGlucoseHistory(
      page: page,
      pageSize: pageSize,
      sensorId: sensorId,
      startUtc: startUtc.toUtc().toIso8601String(),
      endUtc: endUtc.toUtc().toIso8601String(),
      minMg: minMg,
      maxMg: maxMg,
    );
  }
  Future<Map<String, dynamic>> fetchGlucoseSummary({
    required DateTime startUtc,
    required DateTime endUtc,
    int? sensorId,
  }) {
    return api.getGlucoseSummary(
      sensorId: sensorId,
      startUtc: startUtc.toUtc().toIso8601String(),
      endUtc: endUtc.toUtc().toIso8601String(),
    );
  }
  void _notifyUiThrottled({bool force = false}) {
    final now = DateTime.now();
    if (force) {
      _uiNotifyTimer?.cancel();
      _uiNotifyTimer = null;
      _lastUiNotifyAt = now;
      _bumpTelemetry();
      return;
    }
    if (_lastUiNotifyAt == null ||
        now.difference(_lastUiNotifyAt!) >= AppControllerBase._uiNotifyMinInterval) {
      _uiNotifyTimer?.cancel();
      _uiNotifyTimer = null;
      _lastUiNotifyAt = now;
      _bumpTelemetry();
      return;
    }
    // Trailing edge: flush the latest state after the quiet window.
    _uiNotifyTimer ??= Timer(
      AppControllerBase._uiNotifyMinInterval - now.difference(_lastUiNotifyAt!),
      () {
        _uiNotifyTimer = null;
        _lastUiNotifyAt = DateTime.now();
        _bumpTelemetry();
      },
    );
  }
  void _trimHistory() {
    if (history.length <= AppControllerBase._maxUiHistory) return;
    history = history.sublist(history.length - AppControllerBase._maxUiHistory);
  }
  void _appendHistory(Iterable<GlucoseSample> samples) {
    for (final sample in samples) {
      // Do not keep pre-calibration / cooldown readings in local history.
      if (_sampleBlockedByCooldown(sample)) continue;
      final start = history.length > 64 ? history.length - 64 : 0;
      var replaced = false;
      for (var i = start; i < history.length; i++) {
        final existing = history[i];
        if (existing.wearId == sample.wearId && existing.seq == sample.seq) {
          history[i] = sample;
          replaced = true;
          break;
        }
      }
      if (replaced) continue;
      if (history.isEmpty ||
          !sample.measuredAt.isBefore(history.last.measuredAt)) {
        history.add(sample);
      } else {
        history.add(sample);
        history.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      }
    }
    _trimHistory();
  }
  bool _isFreshLiveSample(GlucoseSample sample) {
    if (sample.value == null || sample.abnormal) return false;
    if (_sampleBlockedByCooldown(sample)) return false;
    if (_isFutureDatedReading(sample)) return false;
    final source = sample.source.toLowerCase();
    if (source == 'backfill' || source == 'replay') return false;
    final age = DateTime.now().difference(sample.measuredAt.toLocal()).abs();
    return age <= AppControllerBase._liveFreshWindow;
  }
  Future<void> hydrateRecentGlucoseFromServer({int hours = 24}) async {
    if (!authenticated) return;
    try {
      // Paginate — API pageSize max is 100; a full day needs multiple pages.
      final mapped = <GlucoseSample>[];
      var pageNum = 1;
      var hasMore = true;
      while (hasMore && pageNum <= 16) {
        final page = await api.getGlucoseHistory(
          hours: hours,
          page: pageNum,
          pageSize: 50,
        );
        final rawItems = page['items'];
        if (rawItems is List) {
          for (final row in rawItems) {
            if (row is! Map) continue;
            final sample = sampleFromServerRow(Map<String, dynamic>.from(row));
            if (sample != null && sample.value != null) mapped.add(sample);
          }
        }
        hasMore = page['hasMore'] == true;
        pageNum++;
        if (rawItems is! List || rawItems.isEmpty) break;
      }
      if (mapped.isEmpty) return;
      mapped.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      _appendHistory(mapped);
      final newest = mapped.last;
      _setLatestIfNewer(newest, fromLive: false);
      // Logout clears Home display — force card from DB after login.
      if (_homeDisplayedSample?.value == null && newest.value != null) {
        _maybeUpdateHomeDisplay(newest, force: true);
      }
      _bumpTelemetry();
    } catch (e) {
      debugPrint('[GLUCOSE] Home server hydrate failed: $e');
    }
  }

  /// Login / Home entry: one dashboard HTTP call (session + glucose + wellness)
  /// with repository cache + in-flight dedupe. Falls back to history-only.
  Future<void> ensureHomeReadingsLoaded({bool force = false}) async {
    if (!authenticated) return;
    HomeRepository.instance.bind(
      api,
      accountKey: _warmupAccountId.isEmpty ? null : _warmupAccountId,
    );
    try {
      final dash = await HomeRepository.instance.loadDashboard(force: force);
      await _applyHomeDashboard(dash);
    } catch (e) {
      debugPrint('[HOME] dashboard failed, falling back: $e');
      // Offline / network error: never show another account's data.
      // Only paint local SDK history when THIS account owns the binding.
      _binding ??=
          await api.storedBinding(accountId: _warmupAccountId);
      if (_binding != null || wear != null || activeSensor != null) {
        debugPrint(
          '[HOME] offline — using local SDK data for account=$_warmupAccountId',
        );
        try {
          if (sdkReady) {
            history = await CgmSdk.query(
              from: DateTime.now().subtract(const Duration(hours: 24)),
              limit: AppControllerBase._maxUiHistory,
            );
            _trimHistory();
          }
        } catch (_) {}
        await restoreLastReadingForHome();
        try {
          await refreshSensorSessionFromDb();
        } catch (_) {}
      } else {
        debugPrint(
          '[HOME] offline — no sensor for this account, keep Home empty',
        );
        history = [];
        latest = null;
        lastLiveAt = null;
        _clearHomeDisplayed();
      }
    }
    // Online path: only pull local SDK last-reading when this account owns a sensor.
    if (activeSensor != null || _binding != null || wear != null) {
      await restoreLastReadingForHome();
    }
    _bumpTelemetry();
  }

  Future<void> _applyHomeDashboard(HomeDashboard dash) async {
    if (dash.sensorSession != null) {
      await applyEmbeddedSensorSession(dash.sensorSession!);
      final status =
          '${dash.sensorSession!['status'] ?? ''}'.toLowerCase();
      final rem = SensorSessionStore.remaining(dash.sensorSession);
      await SensorCooldownStore.instance.save(
        accountId: _warmupAccountId,
        sensorSession: dash.sensorSession,
        sensorCooldown: {
          'inCooldown': status == 'warming_up' && rem > Duration.zero,
          'status': dash.sensorSession!['status'],
          'sensorId': dash.sensorSession!['sensorId'],
          'activatedAt': dash.sensorSession!['activatedAt'],
          'warmupEndsAt': dash.sensorSession!['warmupEndsAt'],
          'remainingSeconds': rem.inSeconds,
        },
      );
    } else {
      // Keep login-persisted cooldown if still within 2h (offline / lag).
      final local = await SensorCooldownStore.instance.load(
        accountId: _warmupAccountId,
      );
      if (SensorCooldownStore.isInCooldown(local)) {
        debugPrint(
          '[HOME] dashboard has no session — keeping local login cooldown',
        );
      } else {
        activeSensorSession = null;
        await SensorSessionStore.clear();
        await SensorCooldownStore.instance.clear(accountId: _warmupAccountId);
        final prefs = await SharedPreferences.getInstance();
        await _clearWarmupPrefs(prefs, cancelNotification: true);
        _cachedWarmupEndsAt = null;
      }
    }
    if (dash.activeSensor != null && dash.activeSensor!.isNotEmpty) {
      activeSensor = dash.activeSensor;
      final deviceId = dash.activeSensor!['deviceId'];
      final sensorId = dash.activeSensor!['id'];
      final devIdInt = int.tryParse('$deviceId');
      final sensorIdInt = int.tryParse('$sensorId');
      if (devIdInt != null && sensorIdInt != null) {
        _binding = BackendBinding(
          deviceId: devIdInt,
          sensorId: sensorIdInt,
        );
        await api.cacheBinding(
          deviceId: devIdInt,
          sensorId: sensorIdInt,
          accountId: _warmupAccountId,
        );
      }
    } else {
      activeSensor = null;
      // No server sensor for this account — drop local binding / SDK wear so
      // warm-up + BLE restore cannot stick from another login on this phone.
      if (dash.sensorSession == null) {
        debugPrint(
          '[HOME] dashboard has no activeSensor/session — clearing local sensor storage',
        );
        await _clearLocalDeviceState();
        await _clearPersistedHomeLastReading();
      }
    }
    // Replace Home glucose with THIS account's server data only (never keep
    // the previous account's in-memory / SDK last reading).
    history = [];
    latest = null;
    lastLiveAt = null;
    _clearHomeDisplayed();
    final mapped = <GlucoseSample>[];
    for (final row in dash.historyRows) {
      final sample = sampleFromServerRow(row);
      if (sample != null && sample.value != null) mapped.add(sample);
    }
    if (mapped.isNotEmpty) {
      mapped.sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
      _appendHistory(mapped);
      final newest = mapped.last;
      _setLatestIfNewer(newest, fromLive: false);
      if (_homeDisplayedSample?.value == null && newest.value != null) {
        _maybeUpdateHomeDisplay(newest, force: true);
      }
    } else if (dash.latestReading != null) {
      final sample = sampleFromServerRow(dash.latestReading!);
      if (sample != null) {
        _setLatestIfNewer(sample, fromLive: false);
        if (_homeDisplayedSample?.value == null) {
          _maybeUpdateHomeDisplay(sample, force: true);
        }
      }
    }

    // Server empty / offline uploads pending — keep THIS account's last local
    // reading on the card (value + time) even if BLE is not connected.
    if (_homeDisplayedSample?.value == null) {
      await restoreLastReadingForHome();
    }
  }
  bool _setLatestIfNewer(GlucoseSample? sample, {bool fromLive = false}) {
    if (sample == null || sample.value == null) return false;
    if (fromLive) {
      // Excel pocket-fill also arrives on the glucose stream — do not treat as Live.
      if (!_isFreshLiveSample(sample)) return false;
      latest = sample;
      lastLiveAt = DateTime.now();
      // Home card advances every 5 minutes; refresh icon / pull forces instantly.
      return _maybeUpdateHomeDisplay(sample);
    }
    final liveFresh = lastLiveAt != null &&
        DateTime.now().difference(lastLiveAt!) < AppControllerBase._liveFreshWindow;
    // While live BLE is fresh, Home card is owned by the 5‑min live cadence —
    // do not let watch/history backfill rewrite the live number.
    if (liveFresh) return false;
    if (_isFreshLiveSample(sample)) {
      latest = sample;
      return _maybeUpdateHomeDisplay(sample);
    }
    final current = latest;
    if (current == null || current.value == null) {
      latest = sample;
      return _maybeUpdateHomeDisplay(sample);
    }
    if (sample.wearId == current.wearId && sample.seq < current.seq) {
      return false;
    }
    if (sample.seq > current.seq ||
        !sample.measuredAt.isBefore(current.measuredAt)) {
      latest = sample;
      return _maybeUpdateHomeDisplay(sample);
    }
    return false;
  }
  DateTime? get lastReadingDisplayAt {
    final sample = homeDisplayedLatest;
    if (sample != null && _isFreshLiveSample(sample)) {
      // Prefer sensor UTCâ†’local so it matches History / DB PakistanTime.
      return sample.measuredAt.toLocal();
    }
    return sample?.measuredAt.toLocal() ??
        _homeDisplayedAt?.toLocal() ??
        lastLiveAt?.toLocal();
  }
  void _applySdkConnection(CgmConnectionState value) {
    final previousSdk = _sdkConnection;
    _sdkConnection = value;

    if (value == CgmConnectionState.connected) {
      _connectionHoldTimer?.cancel();
      _connectionHoldTimer = null;
      final wasUiConnected = connection == CgmConnectionState.connected;
      connection = value;
      if (!wasUiConnected) _bumpTelemetry();
      if (previousSdk != CgmConnectionState.connected) {
        unawaited(flushPendingUploads());
      }
      return;
    }

    // No bound sensor / scanning: reflect immediately (not a flap).
    final hasBoundSensor = hasPairedSensor;
    if (value == CgmConnectionState.scanning || !hasBoundSensor) {
      _connectionHoldTimer?.cancel();
      _connectionHoldTimer = null;
      if (connection != value) {
        connection = value;
        _bumpTelemetry();
      }
      return;
    }

    // SDK often disconnects briefly for backfill / collection restart / app reopen.
    // Hold last reading via Reconnecting — never fake Connected while GATT is down
    // (phone Settings would not show the link either).
    final softDrop = value == CgmConnectionState.reconnecting ||
        value == CgmConnectionState.disconnected ||
        value == CgmConnectionState.connecting;
    if (hasBoundSensor && softDrop) {
      if (connection != CgmConnectionState.reconnecting) {
        connection = CgmConnectionState.reconnecting;
        _bumpTelemetry();
      }
      _connectionHoldTimer ??= Timer(AppControllerBase._connectionHold, () {
        _connectionHoldTimer = null;
        if (_sdkConnection == CgmConnectionState.connected) return;
        connection = _sdkConnection;
        _bumpTelemetry();
      });
      return;
    }

    if (connection != value) {
      connection = value;
      _bumpTelemetry();
    }
  }
  void _attachSdkStreams() {
    _connectionSub ??= CgmSdk.connectionState.listen(_applySdkConnection);
    // Broadcast streams do not replay — seed UI with current SDK state so we
    // do not stay on Reconnecting after a successful restore the UI missed.
    _applySdkConnection(CgmSdk.currentConnectionState);
    _statusSub ??= CgmSdk.deviceStatus.listen((value) {
      deviceStatus = value;
      _notifyUiThrottled();
    });
    _progressSub ??= CgmSdk.progress.listen((value) {
      progressText = '${value.kind}: ${value.done}/${value.total}';
      final done = value.done >= value.total;
      final now = DateTime.now();
      if (done ||
          _lastProgressNotifyAt == null ||
          now.difference(_lastProgressNotifyAt!) >=
              const Duration(seconds: 1)) {
        _lastProgressNotifyAt = now;
        _notifyUiThrottled(force: done);
      }
    });
    _errorSub ??= CgmSdk.error.listen((value) {
      error = '${value.code}: ${value.message}';
      notifyListeners();
    });
    _watchSub ??=
        CgmSdk.watch(
          from: DateTime.now().subtract(const Duration(hours: 24)),
        ).listen((samples) {
          if (samples.isEmpty) return;
          if (isAwaitingSensorReady || isSensorWarming) {
            unawaited(checkWarmupFinished());
          }
          final usable =
              samples.where((s) => !_sampleBlockedByCooldown(s)).toList();
          if (usable.isEmpty) return;
          _appendHistory(usable);
          final newest = history.isEmpty ? null : history.last;
          final shown = _setLatestIfNewer(newest, fromLive: false);
          // Background hydrate — only rebuild UI when Home card actually changes.
          if (shown) _notifyUiThrottled();
          // Never await HTTP on the watch stream — enqueue/flush is fire-and-forget.
          unawaited(_upload(usable, fromLive: false));
        });
    _glucoseSub ??= CgmSdk.glucose.listen((sample) {
      // After countdown: promote session only once BLE reports ready.
      if (isAwaitingSensorReady || isSensorWarming) {
        unawaited(checkWarmupFinished());
      }
      // Cooldown screen only — on Home, always paint live BLE.
      if (_sampleBlockedByCooldown(sample)) return;
      if (sample.value == null) return;
      // Lane 1–2: always mark live + paint Home (don't wait on 5‑min cadence).
      latest = sample;
      lastLiveAt = DateTime.now();
      _appendHistory([sample]);
      final painted = _maybeUpdateHomeDisplay(sample, force: true);
      if (painted) _notifyUiThrottled(force: true);
      unawaited(_maybeLocalGlucoseAlert(sample));
      // Lane 3: queue locally; bulk sync runs on its own timer / single-flight flush.
      unawaited(_upload([sample], fromLive: true));
    });
    _ensureHomeDisplayTimer();
  }
  Future<void> _maybeLocalGlucoseAlert(GlucoseSample sample) async {
    if (!criticalAlerts) return;
    // No glucose alerts during warm-up / cooldown (pre-calibration).
    if (_sampleBlockedByCooldown(sample)) return;
    if (sample.value == null || sample.abnormal) return;
    final mgdl = displayMgDl(sample);
    if (mgdl == null) return;

    late final String type;
    late final String title;
    late final String severity;
    late final Duration cooldown;
    if (mgdl <= urgentLowThreshold) {
      type = 'UrgentLow';
      title = 'Critical urgent low glucose';
      severity = 'critical';
      cooldown = const Duration(minutes: 3);
    } else if (mgdl >= urgentHighThreshold) {
      type = 'UrgentHigh';
      title = 'Critical urgent high glucose';
      severity = 'critical';
      cooldown = const Duration(minutes: 3);
    } else if (mgdl < targetLow) {
      type = 'LowGlucose';
      title = 'Low glucose';
      severity = 'warning';
      cooldown = const Duration(minutes: 5);
    } else if (mgdl > targetHigh) {
      type = 'HighGlucose';
      title = 'High glucose';
      severity = 'warning';
      cooldown = const Duration(minutes: 5);
    } else {
      return;
    }

    final now = DateTime.now();
    if (_lastLocalAlertType == type &&
        _lastLocalAlertAt != null &&
        now.difference(_lastLocalAlertAt!) < cooldown) {
      return;
    }
    _lastLocalAlertType = type;
    _lastLocalAlertAt = now;

    final body =
        '${mgdl.toStringAsFixed(0)} mg/dL is outside your target range.';
    // Local heads-up first — do not wait for FCM / AlertQueue.
    // Mark so online sync FCM for the same event is suppressed (no double notify).
    NotificationService.markLocalGlucoseAlert(type);
    unawaited(
      NotificationService.instance.showLocalAlert(
        title: title,
        body: body,
        payload: 'glucose:$type',
      ),
    );
    debugPrint('[ALERT-LOCAL] $type mg=${mgdl.toStringAsFixed(0)} instant');
    _localGlucoseAlerts.insert(0, {
      'id': 'glucose:$type:${now.millisecondsSinceEpoch}',
      'title': title,
      'message': body,
      'severity': severity,
      'timestamp': now.toIso8601String(),
      'isRead': false,
    });
    alerts = [
      ..._localGlucoseAlerts,
      ...alerts.where(
        (item) => '${item['id'] ?? ''}'.startsWith('glucose:') == false,
      ),
    ];
    notifyListeners();
  }
  /// Resolve sensor binding for upload. Uses secure storage, then in-memory
  /// activeSensor, then GET Sensors/active (server rehydrates from session).
  /// Does not call activateDevice / startSensor — pairing stays elsewhere.
  Future<BackendBinding?> _ensureBinding(WearInfo wear) async {
    final existing =
        _binding ?? await api.storedBinding(accountId: _warmupAccountId);
    if (existing != null) {
      _binding = existing;
      return existing;
    }

    BackendBinding? fromSensorMap(Map<String, dynamic>? sensor) {
      if (sensor == null || sensor.isEmpty) return null;
      final deviceId = int.tryParse('${sensor['deviceId'] ?? ''}');
      final sensorId = int.tryParse('${sensor['id'] ?? ''}');
      if (deviceId == null || sensorId == null) return null;
      return BackendBinding(deviceId: deviceId, sensorId: sensorId);
    }

    var recovered = fromSensorMap(activeSensor);
    if (recovered == null) {
      try {
        final remote = await api.getActiveSensor();
        if (remote != null && remote.isNotEmpty) {
          activeSensor = remote;
          recovered = fromSensorMap(remote);
        }
      } catch (e) {
        debugPrint('[GLUCOSE-UPLOAD] getActiveSensor recover failed: $e');
      }
    }

    if (recovered != null) {
      _binding = recovered;
      await api.cacheBinding(
        deviceId: recovered.deviceId,
        sensorId: recovered.sensorId,
        accountId: _warmupAccountId,
      );
      debugPrint(
        '[GLUCOSE-UPLOAD] recovered binding device=${recovered.deviceId} '
        'sensor=${recovered.sensorId}',
      );
      return recovered;
    }

    debugPrint(
      '[GLUCOSE-UPLOAD] no stored binding for wear=${wear.wearId} — '
      'keep readings local (sync does not activate devices)',
    );
    return null;
  }
  static double? displayMgDl(GlucoseSample sample) {
    final raw = sample.value;
    if (raw == null) return null;
    final mg = raw > 30 ? raw : raw * 18.0182;
    if (mg < 20 || mg > 600) return null;
    return double.parse(mg.toStringAsFixed(1));
  }
  /// Enqueue glucose for backend sync. Always returns quickly to the caller:
  /// live path only writes the local file queue; HTTP is [_flushUploadQueue].
  Future<void> _upload(
    List<GlucoseSample> samples, {
    bool fromLive = false,
    /// Home/History refresh: POST live reading to DB right now (skip 5‑min wait).
    bool forceImmediate = false,
  }) async {
    if (!authenticated) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: not authenticated');
      return;
    }
    if (samples.isEmpty) return;
    final usable =
        samples.where((x) => !_sampleBlockedByCooldown(x)).toList();
    if (usable.isEmpty) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: no usable samples');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final currentWear = wear ?? await CgmSdk.currentWear();
    if (currentWear == null) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: no current wear');
      return;
    }
    final binding = await _ensureBinding(currentWear);
    if (binding == null) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: no backend sensor binding');
      return;
    }
    final key = 'uploaded_seq_${currentWear.wearId}';
    final lastSeq = prefs.getInt(key) ?? -1;
    // Live frames → file queue. Normal wait = 5 min; pull-to-refresh flushes
    // immediately via sync-bulk (includes any pending local rows).
    if (fromLive) {
      final wearSamples =
          usable.where((x) => x.wearId == currentWear.wearId).toList();
      final live = wearSamples
          .where(
            (x) =>
                x.value != null &&
                !x.abnormal &&
                (forceImmediate || _isFreshLiveSample(x)),
          )
          .toList();
      final liveSeqs = {for (final s in live) s.seq};
      for (final sample in wearSamples) {
        if (liveSeqs.contains(sample.seq)) continue;
        debugPrint(
          '[GLUCOSE-LIVE] skip seq=${sample.seq} '
          'warmup=${sample.warmup} cooldown=$isInSensorCooldownPhase '
          'abnormal=${sample.abnormal} source=${sample.source} '
          'value=${sample.value}',
        );
      }
      if (live.isNotEmpty) {
        await _enqueueUploadRows(binding.sensorId, live);
        final highest = live
            .map((s) => s.seq & 0xffff)
            .fold<int>(lastSeq, (a, b) => b > a ? b : a);
        if (highest > lastSeq) await prefs.setInt(key, highest);
        debugPrint(
          forceImmediate
              ? '[GLUCOSE-LIVE] REFRESH queued ${live.length} for sync-bulk '
                  'sensor=${binding.sensorId}'
              : '[GLUCOSE-LIVE] queued ${live.length} live sample(s) '
                  'sensor=${binding.sensorId}',
        );
        // Live BLE → DB immediately (Home + History need the row ASAP).
        _scheduleBulkUpload(forceNow: true);
      }
      // Non-fresh frames on the glucose stream (Excel fill) still go to the queue.
      final fill = usable
          .where(
            (x) =>
                x.wearId == currentWear.wearId &&
                x.value != null &&
                !x.abnormal &&
                !_isFreshLiveSample(x) &&
                !liveSeqs.contains(x.seq),
          )
          .toList();
      if (fill.isNotEmpty) {
        await _enqueueUploadRows(binding.sensorId, fill);
        final highest = fill
            .map((s) => s.seq & 0xffff)
            .fold<int>(lastSeq, (a, b) => b > a ? b : a);
        if (highest > lastSeq) await prefs.setInt(key, highest);
        _scheduleBulkUpload(forceNow: true);
      }
      return;
    }

    final pending =
        usable
            .where(
              (x) =>
                  x.wearId == currentWear.wearId &&
                  x.seq > lastSeq &&
                  x.value != null &&
                  !x.abnormal,
            )
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
    debugPrint(
      '[GLUCOSE-UPLOAD] wear=${currentWear.wearId} sensor=${binding.sensorId} '
      'input=${usable.length} pending=${pending.length} lastSeq=$lastSeq',
    );
    final enqueueChunk = GlucoseUploadQueueStore.flushBatchSize;
    for (var offset = 0; offset < pending.length; offset += enqueueChunk) {
      final batch = pending.skip(offset).take(enqueueChunk).toList();
      for (final sample in batch) {
        final mg = displayMgDl(sample);
        debugPrint(
          '[CGM SAMPLE] seq=${sample.seq} '
          'warmup=${sample.warmup} '
          'abnormal=${sample.abnormal} '
          'value=${sample.value} mg=$mg source=${sample.source}',
        );
      }
      debugPrint(
        '[GLUCOSE-UPLOAD] batch=${batch.length} valid=${batch.length} '
        'firstSeq=${batch.first.seq} lastSeq=${batch.last.seq} '
        'uploadAttempted=${batch.isNotEmpty}',
      );
      if (batch.isEmpty) {
        debugPrint(
          '[CGM SYNC] No valid readings; uploaded sequence unchanged.',
        );
        continue;
      }
      try {
        await _enqueueUploadRows(binding.sensorId, batch);
        // Never decrease lastSeq (Excel-fill high seq vs real low seq).
        final highest = batch
            .map((s) => s.seq & 0xffff)
            .fold<int>(lastSeq, (a, b) => b > a ? b : a);
        if (highest > lastSeq) await prefs.setInt(key, highest);
      } catch (_) {
        break;
      }
    }
  }
  Future<void> _enqueueUploadRows(
    int sensorId,
    List<GlucoseSample> samples,
  ) async {
    // Serialize queue writes — concurrent live ticks were each writing
    // queued=1 and dropping the other sequences before flush.
    final previous = _uploadEnqueueChain;
    final gate = Completer<void>();
    _uploadEnqueueChain = gate.future;
    try {
      if (previous != null) await previous;
      final existing = await _readUploadQueue();
      final bySeq = <String, int>{};
      for (var i = 0; i < existing.length; i++) {
        final row = existing[i];
        bySeq['${row['sensorId']}:${row['sequenceNumber']}'] = i;
      }
      final receivedAt = TrustedWallClock.nowUtc().toIso8601String();
      for (final sample in samples) {
        final mg = displayMgDl(sample);
        if (mg == null) {
          if (kDebugMode) {
            debugPrint(
              '[GLUCOSE-UPLOAD] skip seq=${sample.seq} value=${sample.value}',
            );
          }
          continue;
        }
        // Trusted timeline (ignores phone +2h). Clamp if still slightly ahead.
        var measurementTime = _exactMeasurementTimeUtc(sample);
        final mt = DateTime.tryParse(measurementTime);
        final nowUtc = TrustedWallClock.nowUtc();
        if (mt != null && mt.isAfter(nowUtc.add(const Duration(minutes: 2)))) {
          measurementTime = DateTime.utc(
            nowUtc.year,
            nowUtc.month,
            nowUtc.day,
            nowUtc.hour,
            nowUtc.minute,
            nowUtc.second,
          ).toIso8601String();
        }
        final seq = sample.seq & 0xffff;
        final seqKey = '$sensorId:$seq';
        final freshLive = _isFreshLiveSample(sample);
        final row = <String, dynamic>{
          'sensorId': sensorId,
          // Exact same mg/dL Home Live shows (rounded to 0.1).
          'glucoseValue': mg,
          'measurementTime': measurementTime,
          'receivedAt': receivedAt,
          'source': freshLive ? 'live' : sample.source,
          if (sample.voltage != null)
            'batteryVoltageMv': sample.voltage!.round(),
          if (sample.temperature != null)
            'deviceTemperatureC': sample.temperature,
          if (sample.rawCurrent != null) 'we1CurrentNa': sample.rawCurrent,
          'sequenceNumber': seq,
        };
        final existingIndex = bySeq[seqKey];
        if (existingIndex != null) {
          existing[existingIndex] = row;
        } else {
          bySeq[seqKey] = existing.length;
          existing.add(row);
        }
      }
      await _writeUploadQueue(existing);
      if (kDebugMode) {
        debugPrint('[GLUCOSE-UPLOAD] queued=${existing.length} (file)');
      }
      // Next sensor value arrived → push now (1 min / 5 min devices), not on a timer.
      _scheduleBulkUpload(forceNow: true);
      _pokeBackgroundUploaderOnNewReading();
    } finally {
      gate.complete();
    }
  }

  /// After a new sample is queued: main-isolate flush already scheduled;
  /// also nudge the FGS isolate so MySQL sync still runs if the UI isolate
  /// is restricted / paused after swipe-away.
  void _pokeBackgroundUploaderOnNewReading() {
    try {
      FlutterForegroundTask.sendDataToTask('cgm_flush_uploads');
    } catch (_) {}
    unawaited(BackgroundGlucoseUploader.flushOnce());
  }
  Future<void> _flushUploadQueue() async {
    // Push **all** pending rows now in 25-row batches.
    // Failed rows stay on disk and are retried.
    if (_uploadQueueFlushing || !authenticated) return;
    _uploadQueueFlushing = true;
    try {
      var queued = await _readUploadQueue();
      if (queued.isEmpty) return;

      // Normalize in place — never delete rows that failed / look invalid.
      var dirty = false;
      for (final row in queued) {
        final mg = (row['glucoseValue'] as num?)?.toDouble();
        final sensorId = row['sensorId'];
        if (mg != null && mg > 0 && mg < 30) {
          row['glucoseValue'] =
              double.parse((mg * 18.0182).toStringAsFixed(1));
          dirty = true;
        }
        if (sensorId is! int) {
          final parsed = int.tryParse('$sensorId');
          if (parsed != null) {
            row['sensorId'] = parsed;
            dirty = true;
          }
        }
      }
      if (dirty) await _writeUploadQueue(queued);

      final batchSize = GlucoseUploadQueueStore.flushBatchSize;
      final maxPasses = GlucoseUploadQueueStore.failRetryPasses;

      for (var pass = 1; pass <= maxPasses; pass++) {
        queued = await _readUploadQueue();
        if (queued.isEmpty) break;

        if (kDebugMode) {
          debugPrint(
            '[GLUCOSE-UPLOAD] flush pass=$pass pending=${queued.length} '
            'batchSize=$batchSize',
          );
        }

        final uploadedKeys = <String>{};
        final bySensor = <int, List<Map<String, dynamic>>>{};
        for (final row in queued) {
          final sid = row['sensorId'];
          final sensorId = sid is int ? sid : int.tryParse('$sid');
          if (sensorId == null) continue;
          bySensor.putIfAbsent(sensorId, () => []).add(row);
        }

        // Drain every sensor completely — no waiting between batches.
        for (final entry in bySensor.entries) {
          final rows = entry.value;
          for (var offset = 0; offset < rows.length; offset += batchSize) {
            final batch = rows.skip(offset).take(batchSize).toList();
            try {
              await api.uploadGlucose(entry.key, batch);
              for (final row in batch) {
                uploadedKeys.add(GlucoseUploadQueueStore.rowKey(row));
              }
            } catch (e) {
              if (kDebugMode) {
                debugPrint(
                  '[GLUCOSE-UPLOAD] batch fail sensor=${entry.key} '
                  'size=${batch.length}: $e — one-by-one',
                );
              }
              for (final row in batch) {
                try {
                  await api.uploadGlucose(entry.key, [row]);
                  uploadedKeys.add(GlucoseUploadQueueStore.rowKey(row));
                } catch (rowError) {
                  if (kDebugMode) {
                    debugPrint(
                      '[GLUCOSE-UPLOAD] keep failed row '
                      'time=${row['measurementTime']}: $rowError',
                    );
                  }
                }
              }
            }
            if (uploadedKeys.isNotEmpty) {
              queued = await _uploadQueueStore.removeUploaded(uploadedKeys);
              uploadedKeys.clear();
            }
          }
        }

        queued = await _readUploadQueue();
        if (queued.isEmpty) break;
        // Brief pause before another full pass over leftovers only.
        if (pass < maxPasses) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }

      queued = await _readUploadQueue();
      if (queued.isNotEmpty) {
        // Still failing — retry soon. New data keeps its own 5‑min timer.
        _scheduleFailedRetry();
        if (kDebugMode) {
          debugPrint(
            '[GLUCOSE-UPLOAD] ${queued.length} failed row(s) kept — '
            'retry in ${GlucoseUploadQueueStore.failRetryInterval.inSeconds}s',
          );
        }
      } else {
        _uploadRetryTimer?.cancel();
        _uploadRetryTimer = null;
        unawaited(loadAlerts(pageSize: 25));
      }
    } catch (e) {
      _scheduleFailedRetry();
      if (kDebugMode) {
        debugPrint('[GLUCOSE-UPLOAD] queue flush failed; readings retained: $e');
      }
    } finally {
      _uploadQueueFlushing = false;
    }
  }
}
