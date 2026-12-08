import 'dart:async';
import 'dart:io';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/app_config.dart';
import '../core/utils/app_error_report.dart';
import '../core/utils/ble_connection_status.dart';
import '../core/utils/device_time.dart';
import '../core/utils/trusted_wall_clock.dart';
import '../core/utils/warmup_trusted_clock.dart';
import '../api/axios_instance.dart';
import '../services/api_service.dart';
import '../features/auth/data/google_auth_service.dart';
import '../services/bluetooth_connection_guard.dart';
import '../services/glucose/background_glucose_uploader.dart';
import '../services/glucose_upload_queue_store.dart';
import '../services/me_store.dart';
import '../services/notification_service.dart';
import '../services/realtime_hub_service.dart';
import '../features/home/data/home_dashboard_model.dart';
import '../features/home/data/home_repository.dart';
import '../features/home/data/sensor_session_store.dart';
import '../services/system/glucose_thresholds_store.dart';
import '../services/system/home_last_reading_store.dart';
import '../services/system/sensor_cooldown_store.dart';
import '../services/wellness_offline_store.dart';
import '../services/wellness_reminder_log.dart';

part 'auth_session_controller.dart';
part 'sensor_session_controller.dart';
part 'glucose_sync_controller.dart';
part 'family_alerts_controller.dart';
part 'wellness_controller.dart';

abstract class AppControllerBase extends ChangeNotifier {
  AppControllerBase(this.api) {
    // Keep Socket.IO on the latest JWT after login / silent refresh.
    api.onAccessTokenUpdated = (token) {
      unawaitedIsolated('RealtimeHub.tokenRefresh', () async {
        await RealtimeHubService.instance.connect(accessToken: token);
        final familyId = family?['Id'] ?? family?['id'];
        final id = int.tryParse('$familyId') ?? 0;
        if (id > 0) await RealtimeHubService.instance.joinFamily(id);
      });
    };
  }
  final ApiService api;

  /// Bumped only for auth / splash / profile-gate changes.
  /// CircleApp listens here so glucose ticks do not rebuild MainShell.
  final ValueNotifier<int> sessionRevision = ValueNotifier(0);

  /// Bumped for live glucose / connection / device status.
  /// Home + History listen here so profile/report notifies do not rebuild charts.
  final ValueNotifier<int> telemetryRevision = ValueNotifier(0);

  /// Bumped when global busy / loading overlay should show or hide.
  /// Keeps MainShell off the glucose notify path.
  final ValueNotifier<int> busyRevision = ValueNotifier(0);

  void _bumpSession() {
    sessionRevision.value++;
    _syncWarmupNetworkLock();
  }

  void _bumpTelemetry() => telemetryRevision.value++;

  /// During [SensorWarmupScreen]: block all APIs except Auth login/signup/logout.
  /// Enforced once in [AxiosInstance] for every HTTP call.
  void _syncWarmupNetworkLock() {
    final lock = authenticated && needsSensorWarmup;
    if (AxiosInstance.warmupNetworkLock == lock) return;
    AxiosInstance.warmupNetworkLock = lock;
    if (lock) {
      _stopFamilyAlertPolling();
      unawaited(RealtimeHubService.instance.disconnect());
      debugPrint('[Warmup] network lock ON (auth/logout only)');
    } else {
      debugPrint('[Warmup] network lock OFF');
    }
  }
  void _bumpBusy() => busyRevision.value++;

  bool loading = true;
  int _busyDepth = 0;

  /// True while bootstrap `_run` or an explicit [withBusy] fetch is in flight.
  bool get isAppBusy => loading || _busyDepth > 0;
  bool authenticated = false;
  bool sdkReady = false;
  String? error;
  String sdkVersion = '';
  /// UI-facing link state (holds through brief SDK restart flaps).
  CgmConnectionState connection = CgmConnectionState.disconnected;

  /// Latest SDK link state (may flap during backfill / collection restart).
  CgmConnectionState _sdkConnection = CgmConnectionState.disconnected;
  Timer? _connectionHoldTimer;

  /// Keep Home/Profile showing Connected while the SDK briefly tears down BLE
  /// for reconnect/backfill (typical flaps are under a few seconds).
  /// Longer after app reopen so the last reading stays visible while BLE returns.
  static const _connectionHold = Duration(seconds: 45);

  /// True when this account has a paired wear/device (even if BLE is catching up).
  bool get hasPairedSensor =>
      wear != null ||
      _binding != null ||
      activeDevice != null ||
      activeSensor != null ||
      activeSensorSession != null;

  /// BLE is live right now (UI may still hold Connected briefly — prefer
  /// [isSdkBleLinked] when deciding whether to auto-reconnect).
  bool get isBleConnected =>
      connection == CgmConnectionState.connected;

  /// True GATT link from the SDK (ignores soft Connected / Reconnecting hold).
  bool get isSdkBleLinked =>
      _sdkConnection == CgmConnectionState.connected;

  /// A live 0xB0 / instant sample arrived within [_liveFreshWindow].
  /// GATT can stay "connected" while the sensor stops sending readings.
  bool get hasFreshLiveGlucose {
    final at = lastLiveAt;
    if (at == null) return false;
    return DateTime.now().difference(at) <= _liveFreshWindow;
  }

  /// GATT up but live stream went quiet for >[_liveFreshWindow].
  /// Do **not** use Home card / DB seed age — that falsely marks reopen as
  /// stale and triggers reconnect (pull-to-refresh then flaps the sensor).
  bool get isLiveGlucoseStale {
    if (!hasPairedSensor || !isSdkBleLinked || hasFreshLiveGlucose) {
      return false;
    }
    final liveAt = lastLiveAt;
    // Linked, waiting for first 0xB0 after restore — keep GATT, don't recover.
    if (liveAt == null) return false;
    return DateTime.now().difference(liveAt) > _liveFreshWindow;
  }

  /// Soft link: live BLE or mid-reconnect after background/reopen.
  bool get isBleReconnecting =>
      connection == CgmConnectionState.reconnecting ||
      connection == CgmConnectionState.connecting;

  /// Shared Connected / Reconnecting / Disconnected for Profile + Sensor Management.
  BleConnectionStatus get bleConnectionStatus => BleConnectionStatus.from(
        connection: connection,
        hasPairedSensor: hasPairedSensor,
      );

  /// Phone Bluetooth adapter (Connection Guard). False when user disabled BT.
  bool bluetoothAdapterOn = true;

  /// Live monitoring paused because phone Bluetooth is off.
  bool get isBluetoothMonitoringInterrupted =>
      BluetoothConnectionGuard.instance.isMonitoringInterrupted;

  /// Hard "Device is not connected" only when nothing is paired and we are
  /// not mid-reconnect. Reopen / background restore must show Reconnecting.
  bool get showSensorDisconnectedError =>
      !hasPairedSensor && !isBleReconnecting;

  DeviceStatus? deviceStatus;
  WearInfo? wear;
  GlucoseSample? latest;
  /// Phone clock when the last live BLE glucose packet arrived.
  DateTime? lastLiveAt;

  /// Home "Your glucose" card: update at most every [_homeLiveDisplayInterval]
  /// unless the user taps reload / pull-to-refresh ([refreshLiveGlucose] forces).
  /// [latest] still tracks every BLE minute for alerts, upload, and history.
  static const _homeLiveDisplayInterval = Duration(minutes: 5);
  GlucoseSample? _homeDisplayedSample;
  DateTime? _homeDisplayedAt;
  Timer? _homeDisplayTimer;

  /// Sample shown on the Home live reading card (5‑min cadence or reload).
  /// Does not fall through to minute-by-minute [latest] after the first paint.
  GlucoseSample? get homeDisplayedLatest =>
      _homeDisplayedSample ?? latest;


  /// Publishes a value to the Home live card. [force] bypasses the 5‑min gate
  /// (used by refresh icon / pull-to-refresh instant 0xD4 pull).

  /// Promote the newest BLE sample onto the Home card when the 5‑min window
  /// has elapsed (so the card advances even between refresh taps).

  List<GlucoseSample> history = [];
  List<ScanDevice> scanResults = [];
  String progressText = '';

  // User Profile
  String fullName = '';
  String userEmail = '';
  String phoneNumber = '';
  String dateOfBirth = '';
  String gender = '';
  String? profilePictureUrl;
  /// True when the avatar is an in-app upload (not the Google account photo).
  bool hasCustomProfilePicture = false;
  String authProvider = '';
  bool hasPassword = false;
  String preferredGlucoseUnit = 'mg/dL';
  String language = AppConfig.defaultLanguage;
  String referralCode = '';
  bool profileCompleted = false;
  bool emailVerified = false;
  /// When set, root shows the email verification screen before onboarding.
  String? pendingEmailVerification;

  /// User chose "I'll set up later" on the device onboarding gate.
  bool deviceSetupSkipped = false;
  static const _deviceSetupSkippedKey = 'pref_device_setup_skipped';

  /// True until the user has a live wear session, stored binding, or skipped setup.
  bool get needsDeviceSetup =>
      !deviceSetupSkipped &&
      wear == null &&
      _binding == null &&
      activeDevice == null;

  /// New first-wear sensor still in warm-up — root shows [SensorWarmupScreen]
  /// instead of Home. Driven by login `sensorCooldown` / local Circle Media file
  /// when offline. Known/old BLE skips this gate.
  bool get needsSensorWarmup {
    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    final sessionWarming = status == 'warming_up' &&
        SensorSessionStore.remaining(activeSensorSession) > Duration.zero;
    // Login / offline cooldown must win over device-setup gate.
    // Do NOT use pastWarmupBySensorAge here — it trusts phone wall clock and
    // lets users skip warm-up by advancing the device time.
    if (sessionWarming) {
      if (knownBleSkipsWarmup || _sessionAlreadyActive) {
        return false;
      }
      return true;
    }
    if (needsDeviceSetup) return false;
    if (!hasPairedSensor &&
        activeSensorSession == null &&
        wear == null &&
        activeSensor == null) {
      return false;
    }
    if (knownBleSkipsWarmup) return false;
    if (pastWarmupBySensorAge) return false;
    if (_sessionAlreadyActive) return false;
    if (activeSensorSession == null && activeSensor == null) return false;
    return isSensorWarming || isAwaitingSensorReady;
  }




  bool get needsEmailVerification =>
      pendingEmailVerification != null &&
      pendingEmailVerification!.trim().isNotEmpty;

  /// Clears leftover pairing from a previous account on this phone.

  /// After auth: restore this account's device. Never call CGM SDK until ready.
  double targetLow = 90.0;
  double targetHigh = 130.0;
  double urgentLowThreshold = 55.0;
  double urgentHighThreshold = 250.0;

  // Sleep & Overnight Monitoring
  String bedTime = '22:00';
  String wakeTime = '07:00';
  double nightLowThreshold = 70.0;
  double nightHighThreshold = 160.0;
  bool nightAlertsEnabled = true;
  Map<String, dynamic>? overnightReport;

  // Selected CGM Hardware Type
  String selectedDeviceType = 'Disposable'; // 'Disposable' or 'Reusable'
  Map<String, dynamic>? activeDevice;
  Map<String, dynamic>? activeSensor;

  Duration get _configuredWarmup =>
      Duration(minutes: AppConfig.sensorWarmupMinutes.clamp(0, 24 * 60));

  /// SDK / BLE warm-up end: wear activation + configured minutes.
  DateTime? get _sdkWarmupDeadline {
    final started = wear?.activatedAt.toLocal();
    if (started == null) return null;
    return started.add(_configuredWarmup);
  }

  /// Backend [sensor_sessions.status] already past warm-up (skipWarmup / ready).
  bool get _sessionAlreadyActive {
    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    return status == 'active' || status == 'ended';
  }

  /// Normalize BLE MAC / serial so `E2:78:E7:BD:06:93` == `E278E7BD0693`.
  static String normalizeBleKey(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw.replaceAll(RegExp(r'[^a-fA-F0-9]'), '').toUpperCase();
  }

  /// BLE/serial already stored as known hardware — skip first-wear cooldown.
  ///
  /// Do **not** use `createdAt + DateTime.now()`: advancing the phone clock
  /// would falsely treat a brand-new sensor as past warm-up.
  bool get knownBleSkipsWarmup {
    final device = activeDevice;
    if (device == null) return false;
    if (device['isKnownDevice'] == true ||
        '${device['isKnownDevice']}'.toLowerCase() == 'true') {
      return true;
    }
    return false;
  }

  /// Sensor has been worn longer than the 2h warm-up window (e.g. day 11 of 14).
  /// Prevents Home from inventing a countdown when session API is slow/missing.
  bool get pastWarmupBySensorAge {
    final started = sensorLifeStartedAt;
    if (started != null &&
        !DateTime.now().isBefore(started.add(_configuredWarmup))) {
      return true;
    }
    // Life already consumed (e.g. "10 days left") ⇒ not a fresh 2h warm-up.
    final left = deviceStatus?.remainingDays;
    if (left != null && left < sensorLifeDays) return true;
    if (sensorLifeRemainingDays < sensorLifeDays) return true;

    // Local wear.activatedAt can reset on reconnect; infer age from 14‑day expiry.
    final w = wear;
    if (w != null) {
      final lifeLeft = w.expiresAt.difference(DateTime.now());
      final pastWarmupSlice =
          Duration(days: sensorLifeDays) - _configuredWarmup;
      if (lifeLeft < pastWarmupSlice) return true;
    }

    // API sensor row StartedAt / ActivatedAt when device row is not loaded yet.
    final s = activeSensor;
    if (s != null) {
      final apiStart = DeviceTime.parseApi(
        s['startedAt'] ??
            s['StartedAt'] ??
            s['activatedAt'] ??
            s['ActivatedAt'],
      );
      if (apiStart != null &&
          !DateTime.now().isBefore(apiStart.add(_configuredWarmup))) {
        return true;
      }
      final st = '${s['status'] ?? s['Status'] ?? ''}'.toLowerCase();
      if (st == 'active' || st == 'stopped' || st == 'expired') return true;
    }
    return false;
  }

  bool get _pastWarmupBySensorAge => pastWarmupBySensorAge;

  /// Absolute warm-up deadline (may be in the past).
  ///
  /// When [sensor_sessions] is already `active` (reused serial / skipWarmup),
  /// trust the server clock only — do not invent a local 120-minute wear timer.
  DateTime? get _rawWarmupDeadline {
    final sessionStatus =
        '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (sessionStatus == 'active' || sessionStatus == 'ended') {
      return SensorSessionStore.warmupEndsAt(activeSensorSession)?.toLocal();
    }

    final candidates = <DateTime>[];

    final fromSession =
        SensorSessionStore.warmupEndsAt(activeSensorSession)?.toLocal();
    if (fromSession != null) candidates.add(fromSession);

    final s = activeSensor;
    if (s != null) {
      final parsed =
          DateTime.tryParse('${s['warmupEndsAt'] ?? s['WarmupEndsAt'] ?? ''}')
              ?.toLocal();
      if (parsed != null) candidates.add(parsed);
    }

    // Prefs cache only while DB session is warming_up (or not yet synced).
    if (_cachedWarmupEndsAt != null &&
        (sessionStatus == 'warming_up' || sessionStatus.isEmpty)) {
      candidates.add(_cachedWarmupEndsAt!);
    }

    final sdkEnd = _sdkWarmupDeadline;
    final sampleWarming = latest?.warmup == true;
    final hwWarming = (deviceStatus?.warmupRemainingMin ?? 0) > 0;
    final trustSdkClock = !_pastWarmupBySensorAge &&
        (sampleWarming ||
        hwWarming ||
        sessionStatus == 'warming_up');
    if (sdkEnd != null &&
        trustSdkClock &&
        DateTime.now().isBefore(sdkEnd)) {
      candidates.add(sdkEnd);
    }

    if (candidates.isEmpty) {
      if (_pastWarmupBySensorAge) return null;
      // Never invent wear+120m without an explicit warming_up session.
      if (sessionStatus != 'warming_up' && !sampleWarming && !hwWarming) {
        return _cachedWarmupEndsAt;
      }
      final started = sensorLifeStartedAt;
      if (started == null) return null;
      if (!trustSdkClock && !sampleWarming) return _cachedWarmupEndsAt;
      if (sessionStatus != 'warming_up') return _cachedWarmupEndsAt;
      return started.add(_configuredWarmup);
    }
    candidates.sort();
    return candidates.last;
  }

  /// True while trusted warm-up remaining is still > 0 (phone clock ignored).
  bool get isSensorWarming {
    // DB session already active — Home must not stay on warm-up UI.
    if (_sessionAlreadyActive) return false;
    // Known BLE already in CGMDevices — no Home cooldown on reconnect.
    if (knownBleSkipsWarmup) return false;

    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (status == 'warming_up') {
      return SensorSessionStore.remaining(activeSensorSession) > Duration.zero;
    }

    // Day-11 (etc.) sensors: never invent a countdown when session API lagged.
    if (_pastWarmupBySensorAge) return false;

    final end = sensorWarmupEndAt;
    if (end != null &&
        WarmupTrustedClock.isStillWarming(endsAtUtcFallback: end.toUtc())) {
      return true;
    }

    if (latest?.warmup == true) {
      final sdkEnd = _sdkWarmupDeadline;
      if (sdkEnd != null &&
          WarmupTrustedClock.isStillWarming(
            endsAtUtcFallback: sdkEnd.toUtc(),
          )) {
        return true;
      }
    }
    final hwMin = deviceStatus?.warmupRemainingMin ?? 0;
    if (hwMin > 0) return true;
    return false;
  }

  /// Warm-up clock finished, but session is still `warming_up` until BLE confirms.
  bool get isAwaitingSensorReady {
    // Never "await ready" while the trusted warm-up clock is still running.
    if (isSensorWarming) return false;
    if (_sessionAlreadyActive || knownBleSkipsWarmup) {
      return false;
    }

    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (status == 'active' || status == 'ended') return false;
    if (status == 'warming_up') {
      // Trusted remaining hit zero — waiting for BLE / server promote.
      return !WarmupTrustedClock.isStillWarming(
        endsAtUtcFallback:
            SensorSessionStore.warmupEndsAt(activeSensorSession),
      );
    }
    if (_pastWarmupBySensorAge) return false;
    final end = _cachedWarmupEndsAt ?? _sdkWarmupDeadline;
    if (end == null) return false;
    if (WarmupTrustedClock.isStillWarming(endsAtUtcFallback: end.toUtc())) {
      return false;
    }
    return latest?.warmup == true;
  }

  /// Absolute end of the 2h calibration cooldown (session file / prefs).
  DateTime? get sensorCooldownEndsAt =>
      SensorSessionStore.warmupEndsAt(activeSensorSession)?.toLocal() ??
      _cachedWarmupEndsAt;

  /// True only while the app shows the 2h cooldown UI ([needsSensorWarmup]).
  /// If the user is already on Home, live readings must flow — SDK
  /// `sample.warmup` can stay true for 120m after backend skip-warmup.
  bool get isInSensorCooldownPhase => needsSensorWarmup;

  /// Hide live glucose / alerts / uploads until warm-up is fully complete.
  bool get suppressWarmupReadings => isInSensorCooldownPhase;

  /// BLE reports the sensor is ready to produce usable glucose after warm-up.
  bool get isBleSensorReady {
    if (connection != CgmConnectionState.connected) return false;
    final hw = deviceStatus;
    if (hw != null && hw.warmupRemainingMin > 0) return false;
    final sample = latest;
    if (sample == null || sample.value == null || sample.abnormal) {
      return false;
    }
    // SDK warmup flag can stick after the 2h clock; only enforce it while
    // our wall-clock warm-up is still running.
    if (sample.warmup && isSensorWarming) return false;
    return true;
  }

  static const sensorLifeDays = 14;

  /// Sensor life start from `CGMDevices.CreatedAt` (device first registered).
  ///
  /// Falls back to sensor session / Sensors.StartedAt / local wear if the
  /// device row is not loaded yet.
  DateTime? get sensorLifeStartedAt {
    final device = activeDevice;
    if (device != null) {
      final fromDevice = DeviceTime.parseApi(
        device['createdAt'] ??
            device['CreatedAt'] ??
            device['created_at'],
      );
      if (fromDevice != null) return fromDevice;
    }

    final fromSession = DeviceTime.parseApi(
      activeSensorSession?['activatedAt'] ??
          activeSensorSession?['activated_at'],
    );
    if (fromSession != null) return fromSession;
    final s = activeSensor;
    if (s != null) {
      final fromApi = DeviceTime.parseApi(
        s['startedAt'] ?? s['StartedAt'] ?? s['activatedAt'] ?? s['ActivatedAt'],
      );
      if (fromApi != null) return fromApi;
    }
    return wear?.activatedAt.toLocal();
  }

  /// Days left on the 14-day sensor life from [sensorLifeStartedAt].
  int get sensorLifeRemainingDays {
    final started = sensorLifeStartedAt;
    if (started != null) {
      final elapsed = DateTime.now().difference(started).inDays;
      return (sensorLifeDays - elapsed).clamp(0, sensorLifeDays);
    }
    final statusDays = deviceStatus?.remainingDays;
    if (statusDays != null) {
      return statusDays.clamp(0, sensorLifeDays);
    }
    return sensorLifeDays;
  }

  /// 0—100% of sensor life remaining.
  int get sensorLifePercent {
    final left = sensorLifeRemainingDays;
    return ((left / sensorLifeDays) * 100).round().clamp(0, 100);
  }

  /// Cached absolute warmup deadline so closing the app never pauses the clock.
  DateTime? _cachedWarmupEndsAt;
  String? _cachedWarmupSerial;
  String? _cachedWarmupAccount;
  Map<String, dynamic>? activeSensorSession;

  static const _warmupEndsKey = 'sensor_warmup_ends_at';
  static const _warmupSerialKey = 'sensor_warmup_serial';
  static const _warmupAccountKey = 'sensor_warmup_account';
  static const _warmupReadyNotifiedKey = 'sensor_warmup_ready_notified';

  String get _warmupAccountId => userEmail.trim().toLowerCase();

  /// Warm-up end while the countdown is still running (null once clock elapsed).
  DateTime? get sensorWarmupEndAt {
    final local = _rawWarmupDeadline;
    if (local == null) return null;
    if (!DateTime.now().isBefore(local)) return null;
    return local;
  }




  /// Drop leftover 2h prefs when the worn sensor is already past warm-up age.

  /// Restores wall-clock warmup from prefs.
  /// [scheduleNotification] must stay false on the splash path — scheduling
  /// pulls in Firebase / local-notifications init and stalls first paint.

  static const _profileCompletedKey = 'pref_profile_completed';
  /// Last known prefs value; null means key never written on this install.
  bool? _cachedProfileCompleted;


  // Preferences
  bool pushNotifications = true;
  bool criticalAlerts = true;
  bool sensorAlerts = true;
  bool reportReminders = true;

  // Family Circle
  Map<String, dynamic>? family;
  List<dynamic> familyMembers = [];

  // Reports
  Map<String, dynamic> detailedReport = {};

  // Alerts
  List<dynamic> alerts = [];
  final List<Map<String, dynamic>> _localGlucoseAlerts = [];
  DateTime? _alertsClearedAt;
  final Set<String> _notifiedAlertIds = <String>{};

  StreamSubscription<CgmConnectionState>? _connectionSub;
  StreamSubscription<DeviceStatus>? _statusSub;
  StreamSubscription<List<GlucoseSample>>? _watchSub;
  StreamSubscription<GlucoseSample>? _glucoseSub;
  StreamSubscription<ProgressEvent>? _progressSub;
  StreamSubscription<SdkErrorEvent>? _errorSub;
  BackendBinding? _binding;
  DateTime? _lastLocalAlertAt;
  String? _lastLocalAlertType;
  Timer? _uploadQueueTimer;
  Timer? _uploadRetryTimer;
  Timer? _familyAlertPollTimer;
  bool _uploadQueueFlushing = false;
  Future<void>? _uploadEnqueueChain;
  final GlucoseUploadQueueStore _uploadQueueStore =
      GlucoseUploadQueueStore.instance;
  static const _liveFreshWindow = Duration(minutes: 10);


  /// New data only: wait 5 min, then push **all** pending rows.
  /// [forceNow] = Home/History refresh (or resume) — flush immediately.

  /// Failed leftovers retry soon — never wait another full 5 min for them.


  /// Network + SDK work after first UI frame (never blocks splash).

  /// Keeps the sensor linked and the Android foreground service running so
  /// glucose frames continue while the app is closed / in the background.

  static const _batteryOptAskedKey = 'cgm_battery_opt_asked_v1';

  /// Prompt Android battery-optimization exemption (Doze / OEM background kill).
  /// Safe to call often — only shows the system dialog once per install.

  /// Watches phone Bluetooth ON/OFF app-wide (not only on Home) and warns locally.

  /// BT back on: find prior sensor, restore BLE + subscriptions, backfill, sync.
  /// Warm-up deadline and sensor session are intentionally left untouched.

  /// Seeds the Home live card from the newest stored sample (DB / memory)
  /// without requiring an active BLE link — used after reopen.

  /// Non-critical fetches/services after first UI paint (2GB-friendly startup).


  /// Caregivers don't get BLE local alerts — poll so circle alerts still notify.


  /// Public entry for app-resume / network-restore sync.



  /// Google Sign-In photos are not user-uploaded Circle avatars.


  /// Resolve a stored/API picture value into a loadable https URL.
  /// Custom uploads use signed iDrive / proxy; Google account photos stay as https.
  String? resolveProfilePictureUrl(String? raw, {Object? version}) {
    final v = raw?.trim() ?? '';
    if (v.isEmpty) return null;
    // Default Google account photo until the user uploads a custom image.
    if (_isExternalGooglePhoto(v)) return v;
    if (v.startsWith('https://') || v.startsWith('http://')) {
      return v;
    }
    if (v.startsWith('avatars/') || v.contains('/avatars/')) {
      return api.profilePictureDisplayUrl(
        version: version ?? v.hashCode,
      );
    }
    return null;
  }

  /// Fix stale in-memory avatar paths from the local me cache (no network).

  /// Apply cached "me" without hitting the network.
  /// Returns false when the cached user is marked inactive.

  /// Network refresh of "me" (GET /api/Profile). Call only from login /
  /// account create, Patient Profile Setup, Profile, or Family Circle.

  /// Back-compat alias used by Profile / Family / Setup screens.



  /// Seed local me from the auth response user object (no network).

  /// Re-activate with skipWarmup so DB `sensor_sessions` matches known BLE.



  /// Refresh warmup / sensor state after app resume (wall clock keeps running).


  /// Called when countdown hits zero, on resume, or when a new BLE sample arrives.
  ///
  /// Countdown alone must **not** mark the session active. Ready API runs only
  /// after wall-clock warm-up **and** [isBleSensorReady].






  /// Uploads user profile picture and updates profilePictureUrl.













  /// Restores Google avatar from prefs / silent Google session when no custom upload.

  /// Public entry used by Profile avatar when the picture is still missing.



















  bool alertsHasMore = false;
  int alertsPage = 1;
  bool alertsLoadingMore = false;








  /// Temporary BLE disconnect — does **not** delete pairing or warm-up.

  /// Restore an existing paired sensor after temporary disconnect / BT ON.

  /// @deprecated Use [permanentlyUnpairSensor] after [SensorUnpairGuard] dialogs.
  /// Kept for rare forced cleanup paths — prefer guarded permanent unpair.

  /// Irreversible removal after multi-step UI confirmation.


  /// Home reload: ask the sensor for an instant 0xD4 frame, then refresh UI.
  bool refreshingLive = false;

  /// Instant live reading for Home refresh icon / pull-to-refresh.
  /// Bypasses the 5‑min Home card gate so the UI shows the new value immediately.


  DateTime? _lastUiNotifyAt;
  DateTime? _lastProgressNotifyAt;
  Timer? _uiNotifyTimer;
  /// Keep Home/chart off the hot path — status spam was rebuilding every 1.5s.
  static const _uiNotifyMinInterval = Duration(milliseconds: 3000);
  /// Short local window for live UI. Longer ranges use paginated history API.
  /// Bulk overflow lives in [GlucoseUploadQueueStore] (file), not in RAM.
  /// Capped for ~2GB devices — charts downsample further via [UiPerf].
  static const _maxUiHistory = 600;

  /// Map a server history row (mg/dL) into an SDK sample (mmol/L).





  /// Append samples without rebuilding/sorting the full list on every tick.
  /// Same wearId+seq replaces the existing row so corrected live values stick.

  /// True live BLE frame (not Excel-fill / backfill / replay), and not stale.
  /// Uses backend warmup clock — SDK `sample.warmup` can stay true after the
  /// 2h deadline and was blocking Home Live + DB uploads.

  /// Pull recent server rows (same source as History) into the Home buffer.

  /// Updates [latest]; returns true only when the Home-displayed value changed.

  /// Device-region clock for Home "Last reading at".






  /// Same conversion Home Live uses: SDK mmol/L â†’ mg/dL.


  /// Sensor clock → UTC ISO-8601 at the exact second (no fake milliseconds).
  /// [DeviceClockSkew.now] is wired to [TrustedWallClock], so measureTime is
  /// already on the jump-resistant timeline.
  String _exactMeasurementTimeUtc(GlucoseSample sample) {
    final utc = sample.measuredAt.toUtc();
    return DateTime.utc(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute,
      utc.second,
    ).toIso8601String();
  }



  // Cross-mixin API — implementations live in domain mixins (same library).
  Future<void> _restoreWarmupDeadline({bool scheduleNotification = true});
  Future<bool> hydrateMeFromLocal();
  Future<void> loadActiveDeviceAndSensor();
  /// Hit `sensor_sessions` API and drive Home countdown from DB.
  Future<void> refreshSensorSessionFromDb();
  /// Apply session payload from Home dashboard without a second HTTP call.
  Future<void> applyEmbeddedSensorSession(Map<String, dynamic> session);
  Future<void> applyAuthSensorCooldown(Map<String, dynamic> authRes);
  Future<void> restoreLocalSensorCooldown();
  Future<void> applyAuthGlucoseThresholds(Map<String, dynamic> authRes);
  Future<void> restoreLocalGlucoseThresholds();
  Future<void> persistLocalGlucoseThresholds();
  Future<void> _clearLocalDeviceState();
  Future<void> _clearStaleWarmupPrefsIfPastAge();
  Future<void> _clearDeviceSetupSkipped();
  Future<void> _restoreDeviceSetupSkipped();
  void _attachSdkStreams();
  bool _isExternalGooglePhoto(String url);
  Future<void> _hydrateSecondary();
  Future<void> restoreLastReadingForHome();
  Future<void> ensureBleBackgroundCollection();
  Future<void> _startBluetoothConnectionGuard();
  Future<void> _clearWarmupPrefs(SharedPreferences prefs, {bool cancelNotification = true});
  Future<void> refreshHistory();
  /// After login / Home open: load recent glucose from DB into Home card.
  Future<void> ensureHomeReadingsLoaded({bool force = false});
  Future<void> flushPendingUploads();
  Future<void> loadFamily();
  Future<void> loadAlerts({String? severity, String? alertType, int page = 1, int pageSize = 25, bool append = false});
  Future<void> loadReports({String? startDate, String? endDate});
  Future<void> loadOvernightReport();
  Future<void> sendPhoneHardwareLogs();
  Future<void> _connectRealtimeHub();
  void _startFamilyAlertPolling();
  void _stopFamilyAlertPolling();
  Future<void> _restoreWellnessReminders();
  Future<void> _flushWellnessOfflineQueue();
  Future<void> _syncDeviceStateAfterAuth({required bool forceSetup});
  Future<void> checkWarmupFinished();
  /// Local countdown done → leave warm-up UI without network (then unlock APIs).
  Future<void> finishWarmupLocally();
  Future<T> withBusy<T>(Future<T> Function() action);
  Future<void> _run(Future<void> Function() action);
  void _clearHomeDisplayed();
  Future<void> _clearUploadQueue();
  Future<void> refreshMe();
  void dispose() {
    _uiNotifyTimer?.cancel();
    _homeDisplayTimer?.cancel();
    _connectionHoldTimer?.cancel();
    _stopFamilyAlertPolling();
    _uploadQueueTimer?.cancel();
    _uploadRetryTimer?.cancel();
    unawaited(BluetoothConnectionGuard.instance.stop());
    sessionRevision.dispose();
    telemetryRevision.dispose();
    busyRevision.dispose();
    _connectionSub?.cancel();
    _statusSub?.cancel();
    _watchSub?.cancel();
    _progressSub?.cancel();
    _errorSub?.cancel();
    _glucoseSub?.cancel();
    super.dispose();
  }
}

/// Facade composing domain mixins (same public API as before split).
class AppController extends AppControllerBase
    with
        AuthSessionControllerMixin,
        GlucoseSyncControllerMixin,
        SensorSessionControllerMixin,
        WellnessControllerMixin,
        FamilyAlertsControllerMixin {
  AppController(super.api);

  /// Forwards to [GlucoseSyncControllerMixin.sampleFromServerRow] on the facade.
  static GlucoseSample? sampleFromServerRow(Map<String, dynamic> row) =>
      GlucoseSyncControllerMixin.sampleFromServerRow(row);
  Future<void> initialize() async {
    loading = true;
    error = null;
    _bumpSession();
    _bumpBusy();
    notifyListeners();
    try {
      // --- Local-only fast path (must finish in well under 1s) ---
      // Never touch Firebase, notifications, or the network here.
      await runIsolated('AppController.prefs', () async {
        final prefs = await SharedPreferences.getInstance()
            .timeout(const Duration(seconds: 2));
        pushNotifications = prefs.getBool('pref_push') ?? true;
        criticalAlerts = prefs.getBool('pref_critical') ?? true;
        final clearedRaw = prefs.getString('alerts_cleared_at');
        _alertsClearedAt =
            clearedRaw == null ? null : DateTime.tryParse(clearedRaw);
        sensorAlerts = prefs.getBool('pref_sensor_alerts') ?? true;
        reportReminders = prefs.getBool('pref_reminders') ?? true;
        selectedDeviceType = prefs.getString('pref_device_type') ?? 'Disposable';
        // null = never cached (upgrade path); false only after explicit logout/register.
        _cachedProfileCompleted =
            prefs.getBool(AppControllerBase._profileCompletedKey);
        profileCompleted = _cachedProfileCompleted ?? false;
        deviceSetupSkipped =
            prefs.getBool(AppControllerBase._deviceSetupSkippedKey) ?? false;
        // Do not restore warm-up prefs here — wait for sensor_sessions API
        // (or offline SensorSessionStore) so reinstall/backup cannot flash a
        // false Home countdown before verification.
      });

      // Tokens + local device binding + cached "me" — NO network.
      authenticated = await api.restoreTokensOnly();
      if (authenticated) {
        final meOk = await hydrateMeFromLocal();
        if (!meOk) {
          // Cached me says inactive — force login again.
          authenticated = false;
        } else if (_cachedProfileCompleted == null) {
          // Returning installs without the cache key: skip profile gate.
          profileCompleted = true;
        }
        // After Me email is known — never restore another account's binding.
        if (authenticated) {
          _binding = await api.storedBinding(accountId: userEmail);
          // Offline-safe: cooldown from login file → warmup screen vs Home.
          await restoreLocalSensorCooldown();
          // Offline-safe: low/high thresholds for local glucose alerts.
          await restoreLocalGlucoseThresholds();
          // Show last local reading immediately — no internet required.
          unawaited(restoreLastReadingForHome());
        }
      }
    } catch (e, stack) {
      reportAppError('AppController.initialize.fast', e, stack);
    } finally {
      // Leave splash immediately; hydrate network/SDK in background.
      loading = false;
      _bumpSession();
      _bumpBusy();
      notifyListeners();
      unawaitedIsolated('AppController.bootstrapHeavy', _bootstrapHeavy);
    }
  }
  Future<void> _bootstrapHeavy() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));

    if (authenticated) {
      // Soft session check in background — do not await before SDK/UI.
      // Token-only session check — do NOT hit GET /api/Profile here.
      unawaitedIsolated('AppController.sessionValidate', () async {
        try {
          final ok = await api.restoreSession().timeout(
            const Duration(seconds: 4),
          );
          if (!ok) {
            authenticated = false;
            _bumpSession();
          }
        } on TimeoutException catch (e, stack) {
          reportAppError('AppController.sessionValidate.timeout', e, stack);
          // Stay signed in offline with stored tokens + local me cache.
        }
      });
      unawaitedIsolated('AppController.activeDevice', () async {
        // Do not kill session hydrate on a short timeout — that left Home
        // without status=active and falsely showed the 2h warm-up countdown.
        await loadActiveDeviceAndSensor();
        if (_pastWarmupBySensorAge) {
          await _clearStaleWarmupPrefsIfPastAge();
        }
      });
    }

    final sdkOk = await runIsolated('AppController.cgmSdk', () async {
      try {
        await CgmSdk.init(
          config: SdkConfig(
            logLevel: LogLevel.info,
            foregroundNotice: 'Circle glucose monitoring is active',
            minBatteryMv: AppConfig.minBatteryMv,
            warmupMinutes: AppConfig.sensorWarmupMinutes,
          ),
        ).timeout(const Duration(seconds: 20));
      } on TimeoutException catch (e, stack) {
        // Init often finishes (sets isInitialized) before BLE reconnect ends.
        // Keep going so Home is not stuck on warm-up / sdkReady=false.
        reportAppError('AppController.cgmSdk.initTimeout', e, stack);
        if (!CgmSdk.isInitialized) rethrow;
              debugPrint(
          '[AppController] CGM SDK init timed out but core is ready — continuing',
        );
      }
      sdkVersion =
          '${await CgmSdk.version()} / ${await CgmSdk.algorithmVersion()}';
      wear = await CgmSdk.currentWear();
      _binding ??= await api.storedBinding(accountId: userEmail);
      if (authenticated) {
        if (activeDevice != null || _binding != null || wear != null) {
          await _clearDeviceSetupSkipped();
        } else {
          await _restoreDeviceSetupSkipped();
        }
      }
      _attachSdkStreams();
      sdkReady = true;
      // Hold Reconnecting UI while BLE re-attaches after cold start / reopen.
      // Use full paired signal (binding/device/session), not wear alone —
      // otherwise Home flashes "Device is not connected" before wear loads.
      if (hasPairedSensor && connection != CgmConnectionState.connected) {
        connection = CgmConnectionState.reconnecting;
      }
      await restoreLastReadingForHome();
      if (_pastWarmupBySensorAge) {
        await _clearStaleWarmupPrefsIfPastAge();
      }
      _bumpSession();
      _bumpTelemetry();
      // Pin Android FGS + BLE collection so readings continue after Home/leave app.
      if (hasPairedSensor) {
        unawaited(ensureBleBackgroundCollection());
      }
      unawaited(_startBluetoothConnectionGuard());
    });
    if (sdkOk == null) {
      // Do not put this on [error] — LoginScreen surfaces controller.error
      // and would show a sensor banner before the user even signs in.
      if (CgmSdk.isInitialized) {
        debugPrint(
          '[AppController] CGM SDK post-init failed — recovering with isInitialized',
        );
        try {
          wear ??= await CgmSdk.currentWear();
          _attachSdkStreams();
          sdkReady = true;
          if (wear != null) {
            connection = CgmConnectionState.reconnecting;
            unawaited(ensureBleBackgroundCollection());
          }
          // Session hydrate may still be in flight — force it so countdown clears.
          unawaitedIsolated('AppController.recover.activeDevice', () async {
            await loadActiveDeviceAndSensor();
            if (pastWarmupBySensorAge || _sessionAlreadyActive) {
              final prefs = await SharedPreferences.getInstance();
              await _clearWarmupPrefs(prefs, cancelNotification: true);
              _cachedWarmupEndsAt = null;
              _bumpTelemetry();
            }
          });
          unawaited(_startBluetoothConnectionGuard());
        } catch (e, stack) {
          reportAppError('AppController.cgmSdk.recover', e, stack);
          sdkReady = false;
        }
      } else {
        debugPrint('[AppController] CGM SDK init failed or timed out');
        sdkReady = false;
      }
      _bumpSession();
      _bumpTelemetry();
    }

    unawaitedIsolated('AppController.history', refreshHistory);
    unawaitedIsolated('AppController.hydrateSecondary', _hydrateSecondary);
  }

  @override
  Future<void> _hydrateSecondary() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // Safe to touch NotificationService / Firebase after first frame.
    final warmupEnd = _cachedWarmupEndsAt;
    if (warmupEnd != null && DateTime.now().isBefore(warmupEnd)) {
      unawaitedIsolated(
        'Warmup.scheduleReady',
        () => NotificationService.instance
            .scheduleSensorReadyNotification(warmupEnd),
      );
    }

    if (!authenticated) {
      unawaitedIsolated(
        'NotificationService.init',
        () => NotificationService.instance.initialize(),
      );
      return;
    }

    // Ensure Connection Guard is running even if SDK bootstrap finished earlier.
    if (sdkReady && !BluetoothConnectionGuard.instance.isStarted) {
      unawaitedIsolated(
        'BtGuard.start',
        _startBluetoothConnectionGuard,
      );
    }

    _syncWarmupNetworkLock();
    // Sensor warm-up screen: no Home/family/glucose APIs — Auth/logout only.
    if (needsSensorWarmup) {
      unawaitedIsolated(
        'NotificationService.init',
        () => NotificationService.instance.initialize(
          apiService: api,
          pushEnabled: pushNotifications,
        ),
      );
      return;
    }

    unawaitedIsolated('Family.load', loadFamily);
    unawaitedIsolated('Alerts.load', () => loadAlerts(pageSize: 25));
    // Reports routes are not on New_node — don't block startup on 404s.
    unawaitedIsolated('Reports.load', loadReports);
    unawaitedIsolated('Reports.overnight', loadOvernightReport);
    unawaitedIsolated('HardwareLogs', sendPhoneHardwareLogs);
    unawaitedIsolated(
      'NotificationService.init',
      () => NotificationService.instance.initialize(
        apiService: api,
        pushEnabled: pushNotifications,
      ),
    );
    unawaitedIsolated(
      'NotificationService.syncToken',
      () => NotificationService.instance.syncPushToken(
        apiService: api,
        enabled: pushNotifications,
      ),
    );
    unawaitedIsolated('RealtimeHub.connect', _connectRealtimeHub);
    _startFamilyAlertPolling();
    unawaitedIsolated('Wellness.reminders', _restoreWellnessReminders);
    unawaitedIsolated('Upload.flush', flushPendingUploads);
  }
}
