import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cgm_sdk/cgm_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/app_config.dart';
import '../core/utils/app_error_report.dart';
import '../core/utils/device_time.dart';
import '../services/api_service.dart';
import '../features/auth/data/google_auth_service.dart';
import '../services/notification_service.dart';
import '../services/realtime_hub_service.dart';
import '../features/home/data/sensor_session_store.dart';
import '../services/wellness_offline_store.dart';
import '../services/wellness_reminder_log.dart';

class AppController extends ChangeNotifier {
  AppController(this.api) {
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

  void _bumpSession() => sessionRevision.value++;
  void _bumpTelemetry() => telemetryRevision.value++;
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
  static const _connectionHold = Duration(seconds: 15);

  DeviceStatus? deviceStatus;
  WearInfo? wear;
  GlucoseSample? latest;
  /// Phone clock when the last live BLE glucose packet arrived.
  DateTime? lastLiveAt;

  /// Home "Your glucose" card: update at most every [_homeLiveDisplayInterval]
  /// unless the user taps reload ([refreshLiveGlucose] forces an update).
  /// [latest] still tracks every BLE minute for alerts, upload, and history.
  static const _homeLiveDisplayInterval = Duration(minutes: 5);
  GlucoseSample? _homeDisplayedSample;
  DateTime? _homeDisplayedAt;

  /// Sample shown on the Home live reading card (5â€‘min cadence or reload).
  GlucoseSample? get homeDisplayedLatest =>
      _homeDisplayedSample ?? latest;

  void _clearHomeDisplayed() {
    _homeDisplayedSample = null;
    _homeDisplayedAt = null;
  }

  /// Publishes a value to the Home live card. [force] bypasses the 5â€‘min gate
  /// (used by manual reload / instant 0xD4 pull). Returns true if UI changed.
  bool _maybeUpdateHomeDisplay(GlucoseSample sample, {bool force = false}) {
    if (sample.value == null) return false;
    final now = DateTime.now();
    if (!force &&
        _homeDisplayedAt != null &&
        now.difference(_homeDisplayedAt!) < _homeLiveDisplayInterval) {
      return false;
    }
    _homeDisplayedSample = sample;
    _homeDisplayedAt = now;
    return true;
  }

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

  Future<void> skipDeviceSetup() async {
    deviceSetupSkipped = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_deviceSetupSkippedKey, true);
    _bumpSession();
    notifyListeners();
  }

  Future<void> _restoreDeviceSetupSkipped() async {
    final prefs = await SharedPreferences.getInstance();
    deviceSetupSkipped = prefs.getBool(_deviceSetupSkippedKey) ?? false;
  }

  Future<void> _clearDeviceSetupSkipped() async {
    deviceSetupSkipped = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_deviceSetupSkippedKey);
  }

  bool get needsEmailVerification =>
      pendingEmailVerification != null &&
      pendingEmailVerification!.trim().isNotEmpty;

  /// Clears leftover pairing from a previous account on this phone.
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

  /// After auth: restore this account's device. Never call CGM SDK until ready.
  Future<void> _syncDeviceStateAfterAuth({required bool forceSetup}) async {
    await _restoreWarmupDeadline(scheduleNotification: false);
    if (forceSetup) {
      await _clearLocalDeviceState();
      await _clearDeviceSetupSkipped();
      return;
    }
    // Load backend device first (keeps binding). Do not wipe local state
    // before this — that made needsDeviceSetup flip true and blocked Home.
    try {
      await loadActiveDeviceAndSensor().timeout(const Duration(seconds: 8));
    } catch (_) {}
    if (sdkReady) {
      try {
        wear = await CgmSdk.currentWear();
      } catch (_) {}
    }
    await _restoreWarmupDeadline(scheduleNotification: false);
    if (activeDevice != null || _binding != null || wear != null) {
      await _clearDeviceSetupSkipped();
    } else {
      await _restoreDeviceSetupSkipped();
    }
    _bumpSession();
    _bumpTelemetry();
  }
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

    if (_cachedWarmupEndsAt != null) candidates.add(_cachedWarmupEndsAt!);

    final sdkEnd = _sdkWarmupDeadline;
    final sampleWarming = latest?.warmup == true;
    final hwWarming = (deviceStatus?.warmupRemainingMin ?? 0) > 0;
    final trustSdkClock = sampleWarming ||
        hwWarming ||
        sessionStatus == 'warming_up' ||
        sessionStatus.isEmpty;
    if (sdkEnd != null &&
        trustSdkClock &&
        DateTime.now().isBefore(sdkEnd)) {
      candidates.add(sdkEnd);
    }

    if (candidates.isEmpty) {
      final started = sensorLifeStartedAt;
      if (started == null) return null;
      if (!trustSdkClock && !sampleWarming) return _cachedWarmupEndsAt;
      return started.add(_configuredWarmup);
    }
    candidates.sort();
    return candidates.last;
  }

  /// True while the absolute wall-clock warm-up deadline is still in the future.
  bool get isSensorWarming {
    // DB session already active — Home must not stay on warm-up UI.
    if (_sessionAlreadyActive) return false;

    final end = sensorWarmupEndAt;
    if (end != null && DateTime.now().isBefore(end)) return true;

    if (latest?.warmup == true) {
      final sdkEnd = _sdkWarmupDeadline;
      if (sdkEnd != null && DateTime.now().isBefore(sdkEnd)) return true;
    }
    final hwMin = deviceStatus?.warmupRemainingMin ?? 0;
    if (hwMin > 0) return true;

    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (status == 'warming_up') {
      return SensorSessionStore.remaining(activeSensorSession) > Duration.zero;
    }
    return false;
  }

  /// Warm-up clock finished, but session is still `warming_up` until BLE confirms.
  bool get isAwaitingSensorReady {
    // Never "await ready" while the device/SDK warm-up clock is still running.
    if (isSensorWarming) return false;

    final status = '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    if (status == 'active' || status == 'ended') return false;
    if (status == 'warming_up') {
      final end = SensorSessionStore.warmupEndsAt(activeSensorSession)
              ?.toLocal() ??
          _cachedWarmupEndsAt ??
          _sdkWarmupDeadline;
      return end != null && !DateTime.now().isBefore(end);
    }
    // Prefs-only fallback after kill: deadline passed, ready API not yet done.
    final end = _cachedWarmupEndsAt ?? _sdkWarmupDeadline;
    if (end == null) return false;
    if (DateTime.now().isBefore(end)) return false;
    // Only wait for BLE ready when SDK no longer flags warmup.
    return latest?.warmup != true;
  }

  /// Hide live glucose / alerts / uploads until warm-up is fully complete.
  bool get suppressWarmupReadings => isSensorWarming || isAwaitingSensorReady;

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

  Future<void> _clearWarmupPrefs(
    SharedPreferences prefs, {
    bool cancelNotification = true,
  }) async {
    _cachedWarmupEndsAt = null;
    _cachedWarmupSerial = null;
    _cachedWarmupAccount = null;
    await prefs.remove(_warmupEndsKey);
    await prefs.remove(_warmupSerialKey);
    await prefs.remove(_warmupAccountKey);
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
          prefs.getString(_warmupEndsKey) ?? '',
        )?.toLocal();
        if (existing != null && DateTime.now().isBefore(existing)) {
          _cachedWarmupEndsAt = existing;
          _cachedWarmupSerial = prefs.getString(_warmupSerialKey);
          _cachedWarmupAccount = prefs.getString(_warmupAccountKey);
          return;
        }
      }
      final hadWarmup = prefs.getString(_warmupEndsKey) != null;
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
      final hadWarmup = prefs.getString(_warmupEndsKey) != null;
      await _clearWarmupPrefs(prefs, cancelNotification: !hadWarmup);
      if (hadWarmup) {
        await _notifySensorReadyIfNeeded(prefs);
      }
      return;
    }
    // Backend may briefly stop flagging warmup; keep timer while end is future.
    if (!inWarmup &&
        _cachedWarmupEndsAt == null &&
        prefs.getString(_warmupEndsKey) == null) {
      return;
    }
    final endIso = end.toUtc().toIso8601String();
    final prevIso = prefs.getString(_warmupEndsKey);
    _cachedWarmupEndsAt = end;
    _cachedWarmupSerial = serial.isEmpty ? null : serial;
    _cachedWarmupAccount =
        _warmupAccountId.isEmpty ? null : _warmupAccountId;
    await prefs.setString(_warmupEndsKey, endIso);
    if (serial.isNotEmpty) {
      await prefs.setString(_warmupSerialKey, serial);
    }
    if (_warmupAccountId.isNotEmpty) {
      await prefs.setString(_warmupAccountKey, _warmupAccountId);
    }
    if (prevIso != endIso) {
      await prefs.remove(_warmupReadyNotifiedKey);
    }
    unawaited(
      NotificationService.instance.scheduleSensorReadyNotification(end),
    );
  }

  Future<void> _notifySensorReadyIfNeeded(SharedPreferences prefs) async {
    if (prefs.getBool(_warmupReadyNotifiedKey) == true) return;
    await prefs.setBool(_warmupReadyNotifiedKey, true);
    await NotificationService.instance.showSensorReadyNotification();
  }

  /// Restores wall-clock warmup from prefs.
  /// [scheduleNotification] must stay false on the splash path — scheduling
  /// pulls in Firebase / local-notifications init and stalls first paint.
  Future<void> _restoreWarmupDeadline({
    bool scheduleNotification = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_warmupEndsKey);
    final end = DateTime.tryParse(raw ?? '')?.toLocal();
    final account = prefs.getString(_warmupAccountKey) ?? '';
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
    _cachedWarmupEndsAt = end;
    _cachedWarmupSerial = prefs.getString(_warmupSerialKey);
    _cachedWarmupAccount = account.isEmpty ? null : account;
    if (scheduleNotification) {
      unawaited(
        NotificationService.instance.scheduleSensorReadyNotification(end),
      );
    }
  }

  static const _profileCompletedKey = 'pref_profile_completed';
  /// Last known prefs value; null means key never written on this install.
  bool? _cachedProfileCompleted;

  Future<void> _persistProfileCompleted(bool value) async {
    profileCompleted = value;
    _cachedProfileCompleted = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_profileCompletedKey, value);
    } catch (_) {}
  }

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
  Timer? _familyAlertPollTimer;
  bool _uploadQueueFlushing = false;
  Future<void>? _uploadEnqueueChain;
  static const _uploadQueueKey = 'glucose_upload_queue_v1';
  static const _secureStore = kSecureStorage;
  static const _liveFreshWindow = Duration(minutes: 10);

  Future<List<Map<String, dynamic>>> _readUploadQueue() async {
    // Migrate legacy plaintext SharedPreferences queue once.
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_uploadQueueKey);
    if (legacy != null && legacy.isNotEmpty) {
      await _secureStore.write(key: _uploadQueueKey, value: legacy);
      await prefs.remove(_uploadQueueKey);
    }
    final raw = await _secureStore.read(key: _uploadQueueKey) ?? '[]';
    return (jsonDecode(raw) as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<void> _writeUploadQueue(List<Map<String, dynamic>> rows) async {
    await _secureStore.write(key: _uploadQueueKey, value: jsonEncode(rows));
  }

  Future<void> _clearUploadQueue() async {
    await _secureStore.delete(key: _uploadQueueKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_uploadQueueKey);
  }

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
        _cachedProfileCompleted = prefs.getBool(_profileCompletedKey);
        profileCompleted = _cachedProfileCompleted ?? false;
        deviceSetupSkipped = prefs.getBool(_deviceSetupSkippedKey) ?? false;
        // Prefs only — no NotificationService / Firebase on splash.
        await _restoreWarmupDeadline(scheduleNotification: false);
      });

      // Tokens + local device binding from secure storage — NO network.
      authenticated = await api.restoreTokensOnly();
      if (authenticated) {
        _binding = await api.storedBinding();
        // Returning installs without the new cache key: skip profile gate until
        // the background profile fetch confirms (avoids a multi-second stall).
        if (_cachedProfileCompleted == null) {
          profileCompleted = true;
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

  /// Network + SDK work after first UI frame (never blocks splash).
  Future<void> _bootstrapHeavy() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));

    if (authenticated) {
      // Soft session check in background — do not await before SDK/UI.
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
          // Stay signed in offline with stored tokens.
        }
      });
      unawaitedIsolated('AppController.profile', () async {
        await loadUserProfile().timeout(const Duration(seconds: 5));
      });
      unawaitedIsolated('AppController.activeDevice', () async {
        await loadActiveDeviceAndSensor().timeout(const Duration(seconds: 5));
      });
    }

    final sdkOk = await runIsolated('AppController.cgmSdk', () async {
      await CgmSdk.init(
        config: SdkConfig(
          logLevel: LogLevel.info,
          foregroundNotice: 'Circle glucose monitoring is active',
          minBatteryMv: AppConfig.minBatteryMv,
          warmupMinutes: AppConfig.sensorWarmupMinutes,
        ),
      ).timeout(const Duration(seconds: 12));
      sdkVersion =
          '${await CgmSdk.version()} / ${await CgmSdk.algorithmVersion()}';
      wear = await CgmSdk.currentWear();
      _binding ??= await api.storedBinding();
      if (authenticated) {
        if (activeDevice != null || _binding != null || wear != null) {
          await _clearDeviceSetupSkipped();
        } else {
          await _restoreDeviceSetupSkipped();
        }
      }
      _attachSdkStreams();
      sdkReady = true;
      _bumpSession();
      _bumpTelemetry();
    });
    if (sdkOk == null) {
      // Do not put this on [error] — LoginScreen surfaces controller.error
      // and would show a sensor banner before the user even signs in.
      debugPrint('[AppController] CGM SDK init failed or timed out');
      sdkReady = false;
      _bumpSession();
    }

    unawaitedIsolated('AppController.history', refreshHistory);
    unawaitedIsolated('AppController.hydrateSecondary', _hydrateSecondary);
  }

  /// Non-critical fetches/services after first UI paint (2GB-friendly startup).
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

  Future<void> _connectRealtimeHub() async {
    final token = api.accessToken;
    if (token == null || token.isEmpty) return;
    final hub = RealtimeHubService.instance;
    hub.onNotification = (_) {
      unawaitedIsolated('Alerts.wsRefresh', () => loadAlerts(pageSize: 25));
      notifyListeners();
    };
    hub.onGlucoseUpdate = (_) {
      unawaitedIsolated('Family.wsRefresh', loadFamily);
    };
    await hub.connect(accessToken: token);
    final familyId = family?['Id'] ?? family?['id'];
    final id = int.tryParse('$familyId') ?? 0;
    if (id > 0) await hub.joinFamily(id);
  }

  /// Caregivers don't get BLE local alerts — poll so circle alerts still notify.
  void _startFamilyAlertPolling() {
    _familyAlertPollTimer?.cancel();
    _familyAlertPollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!authenticated) return;
      unawaitedIsolated('Alerts.familyPoll', () => loadAlerts(pageSize: 25));
    });
  }

  void _stopFamilyAlertPolling() {
    _familyAlertPollTimer?.cancel();
    _familyAlertPollTimer = null;
  }

  /// Public entry for app-resume / network-restore sync.
  Future<void> flushPendingUploads() async {
    if (!authenticated) return;
    if (!await _networkReachable()) return;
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

  Future<void> _restoreWellnessReminders() async {
    final response = await api.getWellnessReminders();
    var settings =
        (response['settings'] as Map?)?.cast<String, dynamic>() ?? {};
    final schedules = (response['schedules'] as List?) ?? const [];

    // Reminder times are local phone time — sync timezone without GPS.
    await runIsolated('Wellness.timezone', () async {
      final deviceTimezone = await FlutterTimezone.getLocalTimezone();
      final timezoneId = deviceTimezone.identifier;
      if (timezoneId.isNotEmpty && settings['timeZoneId'] != timezoneId) {
        final updated = await api.updateWellnessReminders({
          'timeZoneId': timezoneId,
        });
        settings =
            (updated['settings'] as Map?)?.cast<String, dynamic>() ?? settings;
        debugPrint('[Notifications] Timezone synchronized: $timezoneId');
      }
    });

    await NotificationService.instance.scheduleWellness(
      settings: settings,
      schedules: schedules,
    );
    debugPrint(
      '[Notifications] Wellness reminders restored (${schedules.length} meal schedules).',
    );
  }

  /// Google Sign-In photos are not user-uploaded Circle avatars.
  bool _isExternalGooglePhoto(String url) {
    final lower = url.toLowerCase();
    return lower.contains('googleusercontent.com') ||
        lower.contains('ggpht.com') ||
        lower.startsWith('https://lh3.') ||
        lower.startsWith('http://lh3.');
  }

  bool _looksLikeUploadedAvatar(String? value) {
    final v = value?.trim() ?? '';
    if (v.isEmpty || _isExternalGooglePhoto(v)) return false;
    if (v.startsWith('avatars/')) return true;
    if (v.contains('/avatars/')) return true;
    if (v.contains('/api/Profile/picture')) return true;
    if (v.startsWith('http://') || v.startsWith('https://')) return true;
    return false;
  }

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

  /// Fix stale in-memory values like `avatars/user_28_….jpg` after hot reload.
  void ensureProfilePictureResolved() {
    final raw = profilePictureUrl?.trim();
    if (raw == null || raw.isEmpty) return;
    if (raw.startsWith('http://') || raw.startsWith('https://')) return;
    if (raw.startsWith('avatars/')) {
      // Prefer a fresh signed URL from the API over the local proxy.
      unawaited(loadUserProfile());
    }
  }

  Future<void> loadUserProfile() async {
    try {
      final data = await api.getProfile();
      if (data.isNotEmpty) {
        fullName = data['fullName']?.toString().trim().isNotEmpty == true
            ? data['fullName']
            : fullName;
        userEmail = data['email']?.toString() ?? userEmail;
        phoneNumber = data['phoneNumber']?.toString() ?? phoneNumber;
        dateOfBirth = data['dateOfBirth']?.toString() ?? dateOfBirth;
        gender = data['gender']?.toString() ?? gender;
        final pic = data['profilePictureUrl']?.toString().trim();
        final hasCustom = data['hasCustomProfilePicture'] == true ||
            _looksLikeUploadedAvatar(pic);
        hasCustomProfilePicture = hasCustom;
        authProvider = data['authProvider']?.toString() ?? authProvider;
        final resolved = (pic != null && pic.isNotEmpty)
            ? resolveProfilePictureUrl(pic)
            : null;
        if (resolved != null) {
          profilePictureUrl = resolved;
        } else if (!hasCustom) {
          // API had no photo — keep / restore Google account photo.
          await _restoreGooglePhotoIfNeeded();
        } else {
          profilePictureUrl = null;
        }
        debugPrint(
          '[Profile] picture custom=$hasCustom url=$profilePictureUrl '
          'provider=$authProvider',
        );
        hasPassword = data['hasPassword'] == true;
        preferredGlucoseUnit =
            data['preferredGlucoseUnit']?.toString() ?? preferredGlucoseUnit;
        language = data['language']?.toString() ?? language;
        final nextReferral = data['referralCode']?.toString().trim();
        if (nextReferral != null && nextReferral.isNotEmpty) {
          referralCode = nextReferral;
        }
        emailVerified = data['emailVerified'] == true || emailVerified;
        final wasComplete = profileCompleted;
        final nextComplete = data['profileCompleted'] == true;
        if (wasComplete != nextComplete) {
          await _persistProfileCompleted(nextComplete);
          _bumpSession();
        } else if (nextComplete) {
          // Keep cache warm even when value unchanged.
          await _persistProfileCompleted(true);
        }
        bedTime = data['bedTime']?.toString() ?? bedTime;
        wakeTime = data['wakeTime']?.toString() ?? wakeTime;
        if (data['targetLow'] != null) {
          targetLow = (data['targetLow'] as num).toDouble();
        }
        if (data['targetHigh'] != null) {
          targetHigh = (data['targetHigh'] as num).toDouble();
        }
        if (data['urgentLowThreshold'] != null) {
          urgentLowThreshold = (data['urgentLowThreshold'] as num).toDouble();
        }
        if (data['urgentHighThreshold'] != null) {
          urgentHighThreshold = (data['urgentHighThreshold'] as num).toDouble();
        }
        if (data['nightLowThreshold'] != null) {
          nightLowThreshold = (data['nightLowThreshold'] as num).toDouble();
        }
        if (data['nightHighThreshold'] != null) {
          nightHighThreshold = (data['nightHighThreshold'] as num).toDouble();
        }
        if (data['nightAlertsEnabled'] != null) {
          nightAlertsEnabled = data['nightAlertsEnabled'] == true;
        }
        if (data['pushNotificationsEnabled'] != null) {
          pushNotifications = data['pushNotificationsEnabled'] == true;
        }
        if (data['criticalGlucoseAlertsEnabled'] != null) {
          criticalAlerts = data['criticalGlucoseAlertsEnabled'] == true;
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('pref_push', pushNotifications);
        await prefs.setBool('pref_critical', criticalAlerts);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _syncSensorSession({
    Map<String, dynamic>? fromStart,
  }) async {
    Map<String, dynamic>? session = fromStart?['session'] is Map
        ? Map<String, dynamic>.from(fromStart!['session'] as Map)
        : null;
    session ??= await api.getSensorSession();
    session ??= await SensorSessionStore.load(accountId: _warmupAccountId);

    if (session == null) {
      activeSensorSession = null;
      return;
    }

    activeSensorSession = session;
    await SensorSessionStore.save(session, accountId: _warmupAccountId);

    final status = '${session['status']}'.toLowerCase();
    final warming = status == 'warming_up' &&
        SensorSessionStore.remaining(session) > Duration.zero;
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
    if (!warming) {
      // Session already active in DB — drop stale local 120‑min timers.
      final prefs = await SharedPreferences.getInstance();
      await _clearWarmupPrefs(prefs, cancelNotification: false);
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
    notifyListeners();
  }

  Future<void> loadActiveDeviceAndSensor() async {
    try {
      final sensorData = await api.getActiveSensor();
      if (sensorData != null && sensorData.isNotEmpty) {
        activeSensor = sensorData;
        await _syncSensorSession(fromStart: sensorData);
        if (activeSensorSession == null) {
          await _persistWarmupDeadline(sensorData);
        }
        final deviceId = sensorData['deviceId'];
        final sensorId = sensorData['id'];
        if (deviceId != null) {
          final devIdInt = int.tryParse('$deviceId');
          if (devIdInt != null) {
            final sensorIdInt = int.tryParse('$sensorId');
            if (sensorIdInt != null) {
              _binding = BackendBinding(
                deviceId: devIdInt,
                sensorId: sensorIdInt,
              );
              await api.cacheBinding(deviceId: devIdInt, sensorId: sensorIdInt);
            }
            activeDevice = await api.getDevice(devIdInt);
          }
        }
      } else {
        activeSensor = null;
        activeSensorSession = null;
        await SensorSessionStore.clear();
        await _persistWarmupDeadline(null);
        final devices = await api.getDevices();
        if (devices.isNotEmpty) {
          activeDevice = devices.first as Map<String, dynamic>;
        }
      }
      notifyListeners();
      _bumpTelemetry();
    } catch (_) {}
  }

  /// Refresh warmup / sensor state after app resume (wall clock keeps running).
  Future<void> onAppResumed() async {
    await runIsolated('AppController.resume.flushUploads', flushPendingUploads);
    await runIsolated(
      'AppController.resume.warmup',
      checkWarmupFinished,
    );
    if (!authenticated) {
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

  Future<void> _flushWellnessOfflineQueue() async {
    try {
      final pending = await WellnessOfflineStore.pending();
      if (pending.isEmpty) return;
      final remaining = <Map<String, dynamic>>[];
      for (final event in pending) {
        try {
          if (event['kind'] == 'water') {
            await api.createWater(
              Map<String, dynamic>.from(event['data'] as Map),
            );
          } else if (event['kind'] == 'meal') {
            await api.createMeal(
              Map<String, dynamic>.from(event['data'] as Map),
            );
          }
        } catch (_) {
          remaining.add(event);
        }
      }
      if (remaining.length != pending.length) {
        await WellnessOfflineStore.replace(remaining);
      }
    } catch (e) {
      debugPrint('[Wellness] Offline flush failed: $e');
    }
  }

  /// Called when countdown hits zero, on resume, or when a new BLE sample arrives.
  ///
  /// Countdown alone must **not** mark the session active. Ready API runs only
  /// after wall-clock warm-up **and** [isBleSensorReady].
  Future<void> checkWarmupFinished() async {
    final prefs = await SharedPreferences.getInstance();

    // Server already active (skipWarmup / ready) — clear stale local timers.
    if (_sessionAlreadyActive) {
      await _clearWarmupPrefs(prefs, cancelNotification: false);
      _bumpTelemetry();
      return;
    }

    // Prefer live SDK wear clock when the device still reports warmup.
    final sdkEnd = _sdkWarmupDeadline;
    if (latest?.warmup == true &&
        sdkEnd != null &&
        DateTime.now().isBefore(sdkEnd)) {
      final prev = prefs.getString(_warmupEndsKey);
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

    final raw = prefs.getString(_warmupEndsKey);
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

  Future<void> loadOvernightReport() async {
    try {
      final data = await api.getOvernightReport();
      overnightReport = data;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> saveSleepSettings({
    required String bed,
    required String wake,
    required double lowThreshold,
    required double highThreshold,
    required bool alertsEnabled,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: fullName,
        phoneNumber: phoneNumber,
        preferredGlucoseUnit: preferredGlucoseUnit,
        bedTime: bed,
        wakeTime: wake,
        nightLowThreshold: lowThreshold,
        nightHighThreshold: highThreshold,
        nightAlertsEnabled: alertsEnabled,
      );
      bedTime = res['bedTime'] ?? bed;
      wakeTime = res['wakeTime'] ?? wake;
      if (res['nightLowThreshold'] != null) {
        nightLowThreshold = (res['nightLowThreshold'] as num).toDouble();
      }
      if (res['nightHighThreshold'] != null) {
        nightHighThreshold = (res['nightHighThreshold'] as num).toDouble();
      }
      if (res['nightAlertsEnabled'] != null) {
        nightAlertsEnabled = res['nightAlertsEnabled'] == true;
      }
      notifyListeners();
      unawaited(loadOvernightReport());
    });
  }

  Future<void> saveGlucoseTargetRange({
    required double low,
    required double high,
    double? urgentLow,
    double? urgentHigh,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: fullName,
        preferredGlucoseUnit: preferredGlucoseUnit,
        targetLow: low,
        targetHigh: high,
        urgentLowThreshold: urgentLow ?? urgentLowThreshold,
        urgentHighThreshold: urgentHigh ?? urgentHighThreshold,
      );
      if (res['targetLow'] != null) {
        targetLow = (res['targetLow'] as num).toDouble();
      } else {
        targetLow = low;
      }
      if (res['targetHigh'] != null) {
        targetHigh = (res['targetHigh'] as num).toDouble();
      } else {
        targetHigh = high;
      }
      if (res['urgentLowThreshold'] != null) {
        urgentLowThreshold = (res['urgentLowThreshold'] as num).toDouble();
      } else if (urgentLow != null) {
        urgentLowThreshold = urgentLow;
      }
      if (res['urgentHighThreshold'] != null) {
        urgentHighThreshold = (res['urgentHighThreshold'] as num).toDouble();
      } else if (urgentHigh != null) {
        urgentHighThreshold = urgentHigh;
      }
      notifyListeners();
    });
  }

  Future<void> saveProfile({
    required String name,
    String? phone,
    String? dob,
    String? selectedGender,
    String? unit,
    String? lang,
  }) async {
    await _run(() async {
      final res = await api.updateProfile(
        fullName: name,
        phoneNumber: phone,
        dateOfBirth: dob,
        gender: selectedGender,
        preferredGlucoseUnit: unit ?? preferredGlucoseUnit,
        language: lang ?? language,
      );
      fullName = res['fullName'] ?? name;
      phoneNumber = res['phoneNumber'] ?? phone ?? '';
      dateOfBirth = res['dateOfBirth']?.toString() ?? dob ?? dateOfBirth;
      gender = res['gender']?.toString() ?? selectedGender ?? gender;
      preferredGlucoseUnit =
          res['preferredGlucoseUnit'] ?? unit ?? preferredGlucoseUnit;
      language = res['language'] ?? lang ?? language;
      await _persistProfileCompleted(true);
      _bumpSession();
    });
  }

  /// Uploads user profile picture and updates profilePictureUrl.
  Future<void> uploadProfilePicture(
    List<int> bytes,
    String filename, {
    String contentType = 'image/jpeg',
  }) async {
    await _run(() async {
      final res = await api.uploadProfilePicture(
        bytes,
        filename,
        contentType: contentType,
      );
      final nested = res['profile'];
      final pic = res['profilePictureUrl']?.toString() ??
          (nested is Map ? nested['profilePictureUrl']?.toString() : null);
      final hasPic = res['hasProfilePicture'] == true ||
          (nested is Map && nested['hasProfilePicture'] == true) ||
          _looksLikeUploadedAvatar(pic);
      hasCustomProfilePicture = true;
      profilePictureUrl = hasPic
          ? resolveProfilePictureUrl(
              pic,
              version: DateTime.now().millisecondsSinceEpoch,
            )
          : null;
      notifyListeners();
    });
  }

  Future<void> saveLanguage(String newLanguage) async {
    await saveProfile(name: fullName, lang: newLanguage);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_language', newLanguage);
  }

  Future<void> setPreferences({
    bool? push,
    bool? critical,
    bool? sensor,
    bool? reminders,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (push != null) {
      pushNotifications = push;
      await prefs.setBool('pref_push', push);
    }
    if (critical != null) {
      criticalAlerts = critical;
      await prefs.setBool('pref_critical', critical);
    }
    if (sensor != null) {
      sensorAlerts = sensor;
      await prefs.setBool('pref_sensor_alerts', sensor);
    }
    if (reminders != null) {
      reportReminders = reminders;
      await prefs.setBool('pref_reminders', reminders);
    }
    notifyListeners();
    await _syncNotificationPrefs();
  }

  Future<void> _syncNotificationPrefs() async {
    if (!authenticated) return;
    try {
      if (fullName.trim().isNotEmpty) {
        await api.updateProfile(
          fullName: fullName,
          pushNotificationsEnabled: pushNotifications,
          criticalGlucoseAlertsEnabled: criticalAlerts,
        );
      }
      await NotificationService.instance.initialize(
        apiService: api,
        pushEnabled: pushNotifications,
      );
    } catch (e) {
      debugPrint('[AppController] Failed to sync notification prefs: $e');
    }
  }

  Future<void> setDeviceType(String type) async {
    selectedDeviceType = type;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_device_type', type);
    notifyListeners();
  }

  Future<void> login(String username, String password) async {
    await _run(() async {
      try {
        final res = await api.login(username.trim(), password);
        await _completeAuthenticatedSession(res, forceDeviceSetup: false);
      } on ApiException catch (e) {
        if (e.requiresEmailVerification) {
          pendingEmailVerification =
              e.verificationEmail ?? username.trim().toLowerCase();
          emailVerified = false;
          authenticated = false;
          _bumpSession();
          notifyListeners();
          return;
        }
        rethrow;
      }
    });
  }

  Future<void> _completeAuthenticatedSession(
    Map<String, dynamic> res, {
    required bool forceDeviceSetup,
  }) async {
    authenticated = true;
    pendingEmailVerification = null;
    error = null;
    final userMap = res['user'];
    if (userMap is Map) {
      final name = userMap['fullName']?.toString().trim();
      final email = userMap['email']?.toString().trim();
      if (name != null && name.isNotEmpty) fullName = name;
      if (email != null && email.isNotEmpty) userEmail = email;
      authProvider = userMap['authProvider']?.toString() ?? authProvider;
      hasPassword = userMap['hasPassword'] == true;
      emailVerified = userMap['emailVerified'] == true;
      await _persistProfileCompleted(userMap['profileCompleted'] == true);
      final code = userMap['referralCode']?.toString().trim();
      if (code != null && code.isNotEmpty) referralCode = code;
      preferredGlucoseUnit =
          userMap['preferredGlucoseUnit']?.toString() ?? preferredGlucoseUnit;
    } else {
      emailVerified = true;
    }
    // Prefer last local skip / binding so root can leave Login immediately.
    if (!forceDeviceSetup) {
      await _restoreDeviceSetupSkipped();
      _binding ??= await api.storedBinding();
    } else {
      await _clearDeviceSetupSkipped();
    }
    // Route away from Login now — device/profile hydrate in background.
    _bumpSession();
    notifyListeners();
    unawaitedIsolated(
      'AppController.syncDeviceAfterAuth',
      () => _syncDeviceStateAfterAuth(forceSetup: forceDeviceSetup),
    );
    unawaited(loadUserProfile());
    unawaited(_hydrateSecondary());
  }

  Future<void> verifyEmailCode(String email, String code) async {
    await _run(() async {
      final res = await api.verifyEmail(email: email.trim(), code: code.trim());
      await _completeAuthenticatedSession(res, forceDeviceSetup: true);
    });
  }

  Future<void> resendEmailVerificationCode(String email) async {
    await api.resendEmailVerification(email.trim());
  }

  void beginEmailVerification(String email) {
    pendingEmailVerification = email.trim().toLowerCase();
    authenticated = false;
    emailVerified = false;
    _bumpSession();
    notifyListeners();
  }

  void cancelEmailVerification() {
    pendingEmailVerification = null;
    _bumpSession();
    notifyListeners();
  }

  String get _googlePhotoPrefsKey {
    final email = userEmail.trim().toLowerCase();
    return email.isEmpty ? 'google_photo_url' : 'google_photo_url_$email';
  }

  Future<void> _cacheGooglePhoto(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    profilePictureUrl = trimmed;
    hasCustomProfilePicture = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_googlePhotoPrefsKey, trimmed);
    } catch (_) {}
  }

  /// Restores Google avatar from prefs / silent Google session when no custom upload.
  Future<void> _restoreGooglePhotoIfNeeded() async {
    if (hasCustomProfilePicture) return;
    final current = profilePictureUrl?.trim() ?? '';
    if (current.isNotEmpty && _isExternalGooglePhoto(current)) return;
    if (current.isNotEmpty &&
        (current.startsWith('avatars/') ||
            current.contains('/api/Profile/picture'))) {
      return;
    }

    final provider = authProvider.toLowerCase();
    if (provider.isNotEmpty && provider != 'google') return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_googlePhotoPrefsKey)?.trim();
      if (cached != null && cached.isNotEmpty) {
        profilePictureUrl = cached;
        debugPrint('[Profile] restored Google photo from prefs');
        return;
      }
    } catch (_) {}

    final silent = await GoogleAuthService.currentPhotoUrl();
    if (silent != null && silent.isNotEmpty) {
      await _cacheGooglePhoto(silent);
      debugPrint('[Profile] restored Google photo from silent sign-in');
    }
  }

  /// Public entry used by Profile avatar when the picture is still missing.
  Future<void> ensureGoogleProfilePhoto() async {
    if (hasCustomProfilePicture) return;
    final current = profilePictureUrl?.trim() ?? '';
    if (current.isNotEmpty && resolveProfilePictureUrl(current) != null) {
      return;
    }
    await _restoreGooglePhotoIfNeeded();
    if (profilePictureUrl != null && profilePictureUrl!.isNotEmpty) {
      notifyListeners();
    }
  }

  Future<void> googleLogin({
    required String idToken,
    String? fullName,
    String? email,
    String? photoUrl,
  }) async {
    await _run(() async {
      final googlePhoto = photoUrl?.trim();
      final res = await api.socialLogin(
        provider: 'Google',
        idToken: idToken,
        fullName: fullName,
        photoUrl: googlePhoto,
      );
      authProvider = 'Google';
      if (fullName != null && fullName.isNotEmpty) {
        this.fullName = fullName;
      }
      if (email != null && email.isNotEmpty) {
        userEmail = email;
      }
      final userMap = res['user'];
      if (userMap is Map) {
        final accountName = userMap['fullName']?.toString().trim();
        final accountEmail = userMap['email']?.toString().trim();
        if (accountName != null && accountName.isNotEmpty) {
          this.fullName = accountName;
        }
        if (accountEmail != null && accountEmail.isNotEmpty) {
          userEmail = accountEmail;
        }
        final code = userMap['referralCode']?.toString().trim();
        if (code != null && code.isNotEmpty) {
          referralCode = code;
        }
        authProvider = userMap['authProvider']?.toString() ?? 'Google';
        hasPassword = userMap['hasPassword'] == true;
        final apiPic = userMap['profilePictureUrl']?.toString().trim();
        if (apiPic != null && apiPic.isNotEmpty) {
          await _cacheGooglePhoto(apiPic);
        }
      }
      if (googlePhoto != null && googlePhoto.isNotEmpty) {
        await _cacheGooglePhoto(googlePhoto);
      }
      final isNewSocialUser = userMap is Map
          ? userMap['profileCompleted'] != true
          : false;
      // Same fast path as email login — do not await profile/device here.
      await _completeAuthenticatedSession(
        res,
        forceDeviceSetup: isNewSocialUser,
      );
      if (profilePictureUrl == null || profilePictureUrl!.isEmpty) {
        unawaited(_restoreGooglePhotoIfNeeded());
      }
    });
  }

  Future<void> register(
    String name,
    String email,
    String password, {
    String? phone,
    String? dob,
    String? selectedGender,
  }) async {
    await _run(() async {
      final res = await api.register(
        name.trim(),
        email.trim(),
        password,
        phoneNumber: phone,
        dateOfBirth: dob,
        gender: selectedGender,
      );
      fullName = name;
      userEmail = email.trim().toLowerCase();
      authProvider = 'Email';
      hasPassword = true;
      phoneNumber = phone ?? '';
      dateOfBirth = dob ?? '';
      gender = selectedGender ?? '';
      await _persistProfileCompleted(false);
      emailVerified = false;

      final requiresVerification = res['requiresEmailVerification'] == true ||
          res['accessToken'] == null ||
          '${res['accessToken']}'.isEmpty;
      if (requiresVerification) {
        pendingEmailVerification =
            (res['email']?.toString() ?? email).trim().toLowerCase();
        authenticated = false;
        _bumpSession();
        notifyListeners();
        return;
      }

      await _completeAuthenticatedSession(res, forceDeviceSetup: true);
    });
  }

  Future<Map<String, dynamic>> forgotPassword(String email) async {
    late Map<String, dynamic> result;
    await _run(() async {
      result = await api.forgotPassword(email.trim());
    });
    return result;
  }

  Future<String?> verifyResetCode(String email, String code) async {
    loading = true;
    error = null;
    _bumpBusy();
    notifyListeners();
    try {
      final res = await api.verifyResetCode(
        email: email.trim(),
        code: code.trim(),
      );
      return res['resetToken'] as String?;
    } catch (e) {
      error = '$e';
      rethrow;
    } finally {
      loading = false;
      _bumpBusy();
      notifyListeners();
    }
  }

  Future<void> resetPassword({
    required String email,
    required String token,
    required String newPassword,
  }) async {
    await _run(() async {
      await api.resetPassword(
        email: email.trim(),
        token: token.trim(),
        newPassword: newPassword,
      );
    });
  }

  Future<void> changePassword(
    String? currentPassword,
    String newPassword,
  ) async {
    await _run(() async {
      await api.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      hasPassword = true;
    });
  }

  Future<void> deleteAccount() async {
    await _run(() async {
      await api.deleteAccount();
      authenticated = false;
      wear = null;
      history = [];
      latest = null;
      _clearHomeDisplayed();
      _bumpSession();
    });
  }

  Future<void> logout() async {
    await _run(() async {
      await api.logout();
      // Drop cached Google session so the next Google button shows account picker.
      try {
        await GoogleAuthService.signOut();
      } catch (_) {}
      try {
        await RealtimeHubService.instance.disconnect();
      } catch (_) {}
      authenticated = false;
      pendingEmailVerification = null;
      emailVerified = false;
      await _persistProfileCompleted(false);
      profilePictureUrl = null;
      wear = null;
      history = [];
      latest = null;
      _clearHomeDisplayed();
      deviceStatus = null;
      // Keep warmup prefs + scheduled "app is ready" notification so the
      // 2h wall-clock timer continues across logout / login.
      activeSensor = null;
      activeDevice = null;
      _binding = null;
      alerts = [];
      alertsHasMore = false;
      alertsPage = 1;
      family = null;
      familyMembers = [];
      _stopFamilyAlertPolling();
      await _clearDeviceSetupSkipped();
      await _clearUploadQueue();
      await api.clearBackendBinding();
      try {
        await CgmSdk.unbind();
      } catch (_) {}
      _bumpSession();
      _bumpTelemetry();
    });
  }

  Future<void> loadFamily() async {
    try {
      family = await api.getFamily();
      if (family != null) {
        final code = (family!['referralCode'] ?? family!['ReferralCode'])
            ?.toString()
            .trim();
        if (code != null && code.isNotEmpty) {
          referralCode = code;
        }
      }
      familyMembers = await api.getFamilyMembers();
      final familyId = family?['Id'] ?? family?['id'];
      final id = int.tryParse('$familyId') ?? 0;
      if (id > 0) {
        unawaitedIsolated(
          'RealtimeHub.joinFamily',
          () => RealtimeHubService.instance.joinFamily(id),
        );
      }
      notifyListeners();
    } catch (e, stack) {
      reportAppError('Family.load', e, stack);
    }
  }

  Future<void> createFamily() async {
    await _run(() async {
      await api.createFamily();
      await loadFamily();
    });
  }

  Future<void> joinFamily(String inviteCode) async {
    await _run(() async {
      await api.joinFamily(inviteCode.trim());
      await loadFamily();
    });
  }

  Future<void> leaveFamily() async {
    await _run(() async {
      await api.leaveFamily();
      family = null;
      familyMembers = [];
      notifyListeners();
    });
  }

  Future<void> updateFamilyThresholds({
    double? lowThreshold,
    double? highThreshold,
  }) async {
    await _run(() async {
      await api.updateFamilyThresholds(
        lowThreshold: lowThreshold,
        highThreshold: highThreshold,
      );
      await loadFamily();
    });
  }

  Future<void> setFamilyMemberAlerts(
    int memberUserId,
    bool receiveAlerts,
  ) async {
    await _run(() async {
      await api.setFamilyMemberAlerts(
        memberUserId,
        receiveAlerts: receiveAlerts,
      );
      await loadFamily();
    });
  }

  Future<void> removeFamilyMember(int memberUserId) async {
    await _run(() async {
      await api.removeFamilyMember(memberUserId);
      await loadFamily();
    });
  }

  Future<Map<String, dynamic>> getFamilyMemberReport(int memberUserId) async {
    return await api.getFamilyMemberReport(memberUserId);
  }

  Future<void> deleteFamily() async {
    await _run(() async {
      await api.deleteFamily();
      family = null;
      familyMembers = [];
      notifyListeners();
    });
  }

  Future<void> loadReports({String? startDate, String? endDate}) async {
    try {
      detailedReport = await api.getDetailedReport(
        startDate: startDate,
        endDate: endDate,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[AppController] Failed to load reports: $e');
    }
  }

  bool alertsHasMore = false;
  int alertsPage = 1;
  bool alertsLoadingMore = false;

  Future<void> loadAlerts({
    String? severity,
    String? alertType,
    int page = 1,
    int pageSize = 25,
    bool append = false,
  }) async {
    if (append) {
      if (alertsLoadingMore || !alertsHasMore) return;
      alertsLoadingMore = true;
      notifyListeners();
    }

    // Always load meal/water reminders for the Warning tab, even if API fails.
    final wellnessReminders = await WellnessReminderLog.list(
      clearedAt: _alertsClearedAt,
    );

    try {
      final pageData = await api.getAlertsPage(
        severity: severity,
        alertType: alertType,
        page: page,
        pageSize: pageSize,
      );
      final rawItems = pageData['items'];
      final fetchedAlerts = rawItems is List ? List<dynamic>.from(rawItems) : <dynamic>[];

      if (!append && alerts.isNotEmpty && fetchedAlerts.isNotEmpty) {
        final existingIds = alerts
            .map((a) => (a['Id'] ?? a['id'])?.toString())
            .whereType<String>()
            .toSet();

        for (final item in fetchedAlerts) {
          if (item is! Map) continue;
          final idStr = (item['Id'] ?? item['id'])?.toString();
          final isRead = item['isRead'] == 1 || item['isRead'] == true;
          if (idStr != null &&
              !existingIds.contains(idStr) &&
              !_notifiedAlertIds.contains(idStr) &&
              !isRead) {
            _notifiedAlertIds.add(idStr);
            final title =
                item['title'] ?? item['Title'] ?? 'Glucose Notification';
            final body =
                item['message'] ??
                item['Message'] ??
                'New glucose alert received';
            unawaited(
              NotificationService.instance.showLocalAlert(
                title: title.toString(),
                body: body.toString(),
                payload: 'alert:$idStr',
              ),
            );
          }
        }
      } else if (!append && fetchedAlerts.isNotEmpty) {
        for (final item in fetchedAlerts) {
          if (item is! Map) continue;
          final idStr = (item['Id'] ?? item['id'])?.toString();
          if (idStr != null) {
            _notifiedAlertIds.add(idStr);
          }
        }
      }

      final filtered = fetchedAlerts.where((item) {
        if (item is! Map) return false;
        final clearedAt = _alertsClearedAt;
        if (clearedAt == null) return true;
        final raw = item['timestamp'] ?? item['AlertTime'] ?? item['alertTime'];
        final when = DateTime.tryParse('$raw');
        if (when == null) return false;
        return when.toUtc().isAfter(clearedAt);
      }).toList();

      if (append) {
        final existingIds = alerts
            .map((a) => (a['Id'] ?? a['id'])?.toString())
            .whereType<String>()
            .toSet();
        for (final item in filtered) {
          final idStr = (item['Id'] ?? item['id'])?.toString();
          if (idStr == null || existingIds.add(idStr)) {
            alerts.add(item);
          }
        }
      } else {
        final merged = <dynamic>[
          ..._localGlucoseAlerts,
          ...wellnessReminders,
          ...filtered,
        ];
        final seen = <String>{};
        alerts = [
          for (final item in merged)
            if (item is Map &&
                seen.add('${item['id'] ?? item['Id'] ?? Object().hashCode}'))
              item,
        ];
      }
      alertsPage = page;
      alertsHasMore = pageData['hasMore'] == true;
      notifyListeners();
    } catch (e, stack) {
      reportAppError('Alerts.load', e, stack);
      if (!append) {
        // Still surface meal/water reminders under Warning.
        final merged = <dynamic>[
          ..._localGlucoseAlerts,
          ...wellnessReminders,
        ];
        final seen = <String>{};
        alerts = [
          for (final item in merged)
            if (item is Map &&
                seen.add('${item['id'] ?? item['Id'] ?? Object().hashCode}'))
              item,
        ];
        notifyListeners();
      }
    } finally {
      if (append) {
        alertsLoadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> sendTestLocalNotification() async {
    await NotificationService.instance.showLocalAlert(
      title: 'CGM Test Alert',
      body: 'Your notification alerts are working properly!',
      payload: 'test:notification',
    );
  }

  Future<void> clearAlertHistory() async {
    try {
      await api.clearAlertHistory();
    } catch (e) {
      debugPrint('[AppController] Clear alert history API failed: $e');
    }
    final clearedAt = DateTime.now().toUtc();
    _alertsClearedAt = clearedAt;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('alerts_cleared_at', clearedAt.toIso8601String());
    alerts = [];
    _localGlucoseAlerts.clear();
    alertsHasMore = false;
    alertsPage = 1;
    await WellnessReminderLog.clear();
    notifyListeners();
  }

  Future<void> markAlertAsRead(int alertId) async {
    try {
      await api.markAlertRead(alertId);
      await loadAlerts();
    } catch (e) {
      debugPrint('[AppController] Failed to mark alert $alertId read: $e');
    }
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
              );
              return BeforeActivateResult.proceed(wearId: _binding!.sensorId);
            } catch (e) {
              return BeforeActivateResult.abort('$e');
            }
          },
        );
      } catch (e) {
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
        );
      }
      if (_binding?.session != null) {
        await _syncSensorSession(fromStart: {
          'session': _binding!.session,
        });
      }
      await loadActiveDeviceAndSensor();
      await refreshHistory();
      await _clearDeviceSetupSkipped();
      _bumpSession();
    });
  }

  Future<void> unbind() async {
    await _run(() async {
      final current = await CgmSdk.currentWear();
      if (current == null) return;
      await api.deactivateDevice();
      await CgmSdk.unbind();
      wear = null;
      latest = null;
      _clearHomeDisplayed();
      deviceStatus = null;
      activeSensor = null;
      activeSensorSession = null;
      activeDevice = null;
      history = [];
      await SensorSessionStore.clear();
      await _persistWarmupDeadline(null, forceClear: true);
      _bumpSession();
      _bumpTelemetry();
    });
  }

  Future<void> refreshHistory() async {
    if (!sdkReady) return;
    try {
      history = await CgmSdk.query(
        from: DateTime.now().subtract(const Duration(hours: 24)),
        limit: _maxUiHistory,
      );
      _trimHistory();
      final queried = history.isEmpty ? await CgmSdk.latest() : history.last;
      final liveFresh = lastLiveAt != null &&
          DateTime.now().difference(lastLiveAt!) < const Duration(minutes: 10);
      if (!liveFresh) {
        latest = queried;
        if (queried != null) _maybeUpdateHomeDisplay(queried);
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
    // Flush any pending offline samples to server once connectivity is present
    if (history.isNotEmpty) {
      unawaitedIsolated(
        'AppController.uploadHistory',
        () => _upload(history),
      );
    }
  }

  /// Home reload: ask the sensor for an instant 0xD4 frame, then refresh UI.
  bool refreshingLive = false;

  /// Suppresses false "Sensor disconnected" toasts while reload reconnects.
  bool _suppressDisconnectNotify = false;

  Future<void> refreshLiveGlucose() async {
    if (!sdkReady || refreshingLive) return;
    refreshingLive = true;
    _suppressDisconnectNotify = true;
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
        _maybeUpdateHomeDisplay(instant, force: true);
        _appendHistory([instant]);
        unawaited(_maybeLocalGlucoseAlert(instant));
        unawaited(_upload([instant], fromLive: true));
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

      await refreshHistory();
      if (pulled?.value == null) {
        final sample = await CgmSdk.latest();
        if (sample?.value != null) {
          latest = sample;
          lastLiveAt = DateTime.now();
          _maybeUpdateHomeDisplay(sample!, force: true);
        } else if (_sdkConnection != CgmConnectionState.connected) {
          error = 'Sensor is not connected. Keep the phone close and try again.';
        } else {
          error =
              'Sensor did not return a reading yet. Keep the phone close and try again.';
        }
      }
      _bumpTelemetry();
    } catch (e) {
      error = 'Could not refresh sensor reading.';
      debugPrint('[Home] live reload failed: $e');
    } finally {
      refreshingLive = false;
      // Keep suppress briefly so late connectingâ†’connected transitions settle.
      Future<void>.delayed(const Duration(seconds: 2), () {
        _suppressDisconnectNotify = false;
      });
      notifyListeners();
      _bumpTelemetry();
    }
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  DateTime? _lastUiNotifyAt;
  DateTime? _lastProgressNotifyAt;
  Timer? _uiNotifyTimer;
  /// Keep Home/chart off the hot path — status spam was rebuilding every 1.5s.
  static const _uiNotifyMinInterval = Duration(milliseconds: 3000);
  /// Short local window for live UI (~2GB RAM). Longer ranges use
  /// paginated `GET /api/Glucose/history`.
  /// Keep a full calendar day of ~1â€‘min samples for Home chart after reconnect.
  static const _maxUiHistory = 1600;

  /// Map a server history row (mg/dL) into an SDK sample (mmol/L).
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
    int pageSize = 100,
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
        now.difference(_lastUiNotifyAt!) >= _uiNotifyMinInterval) {
      _uiNotifyTimer?.cancel();
      _uiNotifyTimer = null;
      _lastUiNotifyAt = now;
      _bumpTelemetry();
      return;
    }
    // Trailing edge: flush the latest state after the quiet window.
    _uiNotifyTimer ??= Timer(
      _uiNotifyMinInterval - now.difference(_lastUiNotifyAt!),
      () {
        _uiNotifyTimer = null;
        _lastUiNotifyAt = DateTime.now();
        _bumpTelemetry();
      },
    );
  }

  void _trimHistory() {
    if (history.length <= _maxUiHistory) return;
    history = history.sublist(history.length - _maxUiHistory);
  }

  /// Append samples without rebuilding/sorting the full list on every tick.
  /// Same wearId+seq replaces the existing row so corrected live values stick.
  void _appendHistory(Iterable<GlucoseSample> samples) {
    for (final sample in samples) {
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

  /// True live BLE frame (not Excel-fill / backfill / replay), and not stale.
  /// Uses backend warmup clock — SDK `sample.warmup` can stay true after the
  /// 2h deadline and was blocking Home Live + DB uploads.
  bool _isFreshLiveSample(GlucoseSample sample) {
    if (sample.value == null || sample.abnormal) return false;
    if (suppressWarmupReadings) return false;
    if (sample.warmup && isSensorWarming) return false;
    final source = sample.source.toLowerCase();
    if (source == 'backfill' || source == 'replay') return false;
    final age = DateTime.now().difference(sample.measuredAt.toLocal()).abs();
    return age <= _liveFreshWindow;
  }

  /// Pull recent server rows (same source as History) into the Home buffer.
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
      _bumpTelemetry();
    } catch (e) {
      debugPrint('[GLUCOSE] Home server hydrate failed: $e');
    }
  }

  /// Updates [latest]; returns true only when the Home-displayed value changed.
  bool _setLatestIfNewer(GlucoseSample? sample, {bool fromLive = false}) {
    if (sample == null || sample.value == null) return false;
    if (fromLive) {
      // Excel pocket-fill also arrives on the glucose stream — do not treat as Live.
      if (!_isFreshLiveSample(sample)) return false;
      latest = sample;
      lastLiveAt = DateTime.now();
      // Home card only advances every 5 minutes (reload forces via force: true).
      return _maybeUpdateHomeDisplay(sample);
    }
    final liveFresh = lastLiveAt != null &&
        DateTime.now().difference(lastLiveAt!) < _liveFreshWindow;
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

  /// Device-region clock for Home "Last reading at".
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
    final hasBoundSensor =
        wear != null || _binding != null || activeDevice != null;
    if (value == CgmConnectionState.scanning || !hasBoundSensor) {
      _connectionHoldTimer?.cancel();
      _connectionHoldTimer = null;
      if (connection != value) {
        connection = value;
        _bumpTelemetry();
      }
      return;
    }

    // SDK often disconnects briefly for backfill / collection restart.
    // Hold the Connected UI so Home does not flicker Offline â†” Live.
    // Start the grace clock once; do not extend it on every flap.
    if (connection == CgmConnectionState.connected &&
        (value == CgmConnectionState.reconnecting ||
            value == CgmConnectionState.disconnected ||
            value == CgmConnectionState.connecting)) {
      _connectionHoldTimer ??= Timer(_connectionHold, () {
        _connectionHoldTimer = null;
        if (_sdkConnection == CgmConnectionState.connected) return;
        final prevUi = connection;
        connection = _sdkConnection;
        _bumpTelemetry();
        _maybeNotifySensorDisconnect(prevUi, connection);
      });
      return;
    }

    if (connection != value) {
      final prevUi = connection;
      connection = value;
      _bumpTelemetry();
      _maybeNotifySensorDisconnect(prevUi, value);
    }
  }

  void _maybeNotifySensorDisconnect(
    CgmConnectionState previousUi,
    CgmConnectionState next,
  ) {
    final lostLink = next == CgmConnectionState.disconnected ||
        next == CgmConnectionState.reconnecting;
    if (!sensorAlerts ||
        _suppressDisconnectNotify ||
        previousUi != CgmConnectionState.connected ||
        !lostLink) {
      return;
    }
    unawaited(
      NotificationService.instance.showLocalAlert(
        title: 'Sensor disconnected',
        body: 'Circle lost the CGM connection. Open the app to reconnect.',
        payload: 'sensor:disconnected',
      ),
    );
  }

  void _attachSdkStreams() {
    _connectionSub ??= CgmSdk.connectionState.listen(_applySdkConnection);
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
        ).listen((samples) async {
          if (samples.isEmpty) return;
          _appendHistory(samples);
          final newest = history.isEmpty ? null : history.last;
          final shown = _setLatestIfNewer(newest, fromLive: false);
          // Background hydrate — only rebuild UI when Home card actually changes.
          if (shown) _notifyUiThrottled();
          await _upload(samples, fromLive: false);
        });
    _glucoseSub ??= CgmSdk.glucose.listen((sample) {
      final shown = _setLatestIfNewer(sample, fromLive: true);
      _appendHistory([sample]);
      // Collect every minute silently; Home card is 5â€‘min / reload gated.
      if (shown) _notifyUiThrottled(force: true);
      // After countdown: promote session only once BLE reports ready.
      if (isAwaitingSensorReady || isSensorWarming) {
        unawaited(checkWarmupFinished());
      }
      unawaited(_maybeLocalGlucoseAlert(sample));
      // Live glucose samples arrive on this stream independently of the
      // historical/watch stream. Upload them immediately so a live reading
      // cannot remain visible only on the device.
      unawaited(_upload([sample], fromLive: true));
    });
  }

  Future<void> _maybeLocalGlucoseAlert(GlucoseSample sample) async {
    if (!criticalAlerts) return;
    // No glucose alerts during warm-up or while waiting for BLE readiness.
    if (suppressWarmupReadings) return;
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

  Future<BackendBinding?> _ensureBinding(WearInfo wear) async {
    final existing = _binding ?? await api.storedBinding();
    if (existing != null) {
      _binding = existing;
      return existing;
    }
    try {
      _binding = await api.activateDevice(
        deviceSerial: wear.transmitterSn ?? wear.deviceId,
        sensorSerial: wear.sensorSn ?? wear.deviceId,
        form: wear.form,
        bluetoothName: wear.bleId,
        batteryMv: deviceStatus?.batteryMv,
      );
      return _binding;
    } catch (e) {
      debugPrint('[GLUCOSE-UPLOAD] binding failed: $e');
      return null;
    }
  }

  /// Same conversion Home Live uses: SDK mmol/L â†’ mg/dL.
  static double? displayMgDl(GlucoseSample sample) {
    final raw = sample.value;
    if (raw == null) return null;
    final mg = raw > 30 ? raw : raw * 18.0182;
    if (mg < 20 || mg > 600) return null;
    return double.parse(mg.toStringAsFixed(1));
  }

  Future<void> _upload(
    List<GlucoseSample> samples, {
    bool fromLive = false,
  }) async {
    if (!authenticated) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: not authenticated');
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
    // Fresh Home-Live frames: POST immediately (bypass lastSeq / Excel-fill cursor).
    if (fromLive) {
      final wearSamples =
          samples.where((x) => x.wearId == currentWear.wearId).toList();
      final live = wearSamples.where(_isFreshLiveSample).toList();
      for (final sample in wearSamples) {
        if (_isFreshLiveSample(sample)) continue;
        debugPrint(
          '[GLUCOSE-LIVE] skip seq=${sample.seq} '
          'warmup=${sample.warmup} backendWarming=$isSensorWarming '
          'abnormal=${sample.abnormal} source=${sample.source} '
          'value=${sample.value}',
        );
      }
      for (final sample in live) {
        final mg = displayMgDl(sample);
        if (mg == null) {
          debugPrint(
            '[GLUCOSE-LIVE] skip seq=${sample.seq} invalid mg from value=${sample.value}',
          );
          continue;
        }
        final measurementTime = _exactMeasurementTimeUtc(sample);
        final receivedAt = DateTime.now().toUtc().toIso8601String();
        debugPrint(
          '[GLUCOSE-LIVE] saving seq=${sample.seq} mg=$mg '
          'time=$measurementTime sensor=${binding.sensorId}',
        );
        try {
          await api.saveMeasurement(
            sensorId: binding.sensorId,
            glucoseValue: mg,
            measurementTime: measurementTime,
            sequenceNumber: sample.seq & 0xffff,
            we1CurrentNa: sample.rawCurrent,
            deviceTemperatureC: sample.temperature,
            batteryVoltageMv: sample.voltage?.round(),
            receivedAt: receivedAt,
            source: 'live',
          );
          // Never rewind lastSeq when Excel-fill used a higher cursor (e.g. 512)
          // and real 0xB0 resumes at a lower seq (e.g. 134).
          final seq = sample.seq & 0xffff;
          if (seq > lastSeq) await prefs.setInt(key, seq);
          debugPrint(
            '[GLUCOSE-LIVE] OK seq=$seq mg=$mg sensor=${binding.sensorId}',
          );
          continue;
        } catch (e) {
          debugPrint('[GLUCOSE-LIVE] FAIL seq=${sample.seq} mg=$mg â†’ queue: $e');
          await _enqueueUploadRows(binding.sensorId, [sample]);
        }
      }
      // Non-fresh frames on the glucose stream (Excel fill) still go to the queue.
      final fill = samples
          .where(
            (x) =>
                x.wearId == currentWear.wearId &&
                x.value != null &&
                !x.abnormal &&
                !suppressWarmupReadings &&
                (!x.warmup || !isSensorWarming) &&
                !_isFreshLiveSample(x),
          )
          .toList();
      if (fill.isNotEmpty) {
        await _enqueueUploadRows(binding.sensorId, fill);
        final highest = fill
            .map((s) => s.seq & 0xffff)
            .fold<int>(lastSeq, (a, b) => b > a ? b : a);
        if (highest > lastSeq) await prefs.setInt(key, highest);
      }
      return;
    }

    if (suppressWarmupReadings) {
      debugPrint('[GLUCOSE-UPLOAD] skipped: sensor still warming up / awaiting ready');
      return;
    }

    final pending =
        samples
            .where(
              (x) => x.wearId == currentWear.wearId && x.seq > lastSeq,
            )
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
    debugPrint(
      '[GLUCOSE-UPLOAD] wear=${currentWear.wearId} sensor=${binding.sensorId} '
      'input=${samples.length} pending=${pending.length} lastSeq=$lastSeq',
    );
    for (var offset = 0; offset < pending.length; offset += 500) {
      final batch = pending.skip(offset).take(500).toList();
      for (final sample in batch) {
        final mg = displayMgDl(sample);
        debugPrint(
          '[CGM SAMPLE] seq=${sample.seq} '
          'warmup=${sample.warmup} '
          'abnormal=${sample.abnormal} '
          'value=${sample.value} mg=$mg source=${sample.source}',
        );
      }
      final valid = batch
          .where(
            (x) =>
                x.value != null &&
                !x.abnormal &&
                // Upload once warm-up + BLE ready even if SDK still flags warmup.
                (!x.warmup || !isSensorWarming),
          )
          .toList();
      debugPrint(
        '[GLUCOSE-UPLOAD] batch=${batch.length} valid=${valid.length} '
        'firstSeq=${batch.first.seq} lastSeq=${batch.last.seq} '
        'uploadAttempted=${valid.isNotEmpty}',
      );
      if (valid.isEmpty) {
        debugPrint(
          '[CGM SYNC] No valid readings; uploaded sequence unchanged.',
        );
        continue;
      }
      try {
        await _enqueueUploadRows(binding.sensorId, valid);
        // Never decrease lastSeq (Excel-fill high seq vs real low seq).
        final highest = valid
            .map((s) => s.seq & 0xffff)
            .fold<int>(lastSeq, (a, b) => b > a ? b : a);
        if (highest > lastSeq) await prefs.setInt(key, highest);
      } catch (_) {
        break;
      }
    }
  }

  /// Sensor clock â†’ UTC ISO-8601 at the exact second (no fake milliseconds).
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
      final receivedAt = DateTime.now().toUtc().toIso8601String();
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
        final measurementTime = _exactMeasurementTimeUtc(sample);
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
        debugPrint('[GLUCOSE-UPLOAD] queued=${existing.length}');
      }
    } finally {
      gate.complete();
    }
    unawaited(flushPendingUploads());
  }

  Future<void> _flushUploadQueue() async {
    // Network sync must not depend on BLE — offline readings should upload
    // as soon as internet returns, even if the sensor is temporarily off.
    if (_uploadQueueFlushing || !authenticated) return;
    _uploadQueueFlushing = true;
    try {
      var queued = await _readUploadQueue();
      if (queued.isEmpty) return;

      // Drop poison rows that can never succeed (bad value / missing fields).
      final before = queued.length;
      queued = queued.where((row) {
        final mg = (row['glucoseValue'] as num?)?.toDouble();
        final time = '${row['measurementTime'] ?? ''}';
        final sensorId = row['sensorId'];
        if (sensorId is! int && int.tryParse('$sensorId') == null) return false;
        if (mg == null || mg < 20 || mg > 600) return false;
        if (time.isEmpty || DateTime.tryParse(time) == null) return false;
        // Normalize mmol leftovers from older app builds.
        if (mg < 30) {
          row['glucoseValue'] =
              double.parse((mg * 18.0182).toStringAsFixed(1));
        }
        if (sensorId is! int) {
          row['sensorId'] = int.parse('$sensorId');
        }
        return true;
      }).toList();
      if (queued.length != before) {
        await _writeUploadQueue(queued);
        if (kDebugMode) {
          debugPrint(
            '[GLUCOSE-UPLOAD] dropped ${before - queued.length} invalid queued rows',
          );
        }
      }
      if (queued.isEmpty) return;

      final bySensor = <int, List<Map<String, dynamic>>>{};
      for (final row in queued) {
        bySensor.putIfAbsent(row['sensorId'] as int, () => []).add(row);
      }
      for (final entry in bySensor.entries) {
        // Smaller batches isolate failures and avoid huge 400 payloads.
        final rows = entry.value;
        for (var offset = 0; offset < rows.length; offset += 50) {
          final batch = rows.skip(offset).take(50).toList();
          try {
            await api.uploadGlucose(entry.key, batch);
            queued.removeWhere((row) => batch.contains(row));
            await _writeUploadQueue(queued);
          } catch (e) {
            if (kDebugMode) {
              debugPrint(
                '[GLUCOSE-UPLOAD] batch fail sensor=${entry.key} '
                'size=${batch.length}: $e',
              );
            }
            // Try one-by-one so one bad timestamp does not block the rest.
            for (final row in batch) {
              try {
                await api.uploadGlucose(entry.key, [row]);
                queued.remove(row);
              } catch (rowError) {
                if (kDebugMode) {
                  debugPrint(
                    '[GLUCOSE-UPLOAD] drop poison row '
                    'time=${row['measurementTime']} value=${row['glucoseValue']}: '
                    '$rowError',
                  );
                }
                // Permanent client/server rejection — drop so the queue can drain.
                queued.remove(row);
              }
            }
            await _writeUploadQueue(queued);
          }
        }
      }
      if (queued.isNotEmpty) {
        _uploadQueueTimer ??= Timer(const Duration(minutes: 5), () {
          _uploadQueueTimer = null;
          unawaited(flushPendingUploads());
        });
      }
      if (queued.isEmpty) unawaited(loadAlerts(pageSize: 25));
    } catch (e) {
      // Keep remaining queue; retry when network/app resume fires.
      _uploadQueueTimer ??= Timer(const Duration(minutes: 5), () {
        _uploadQueueTimer = null;
        unawaited(flushPendingUploads());
      });
      if (kDebugMode) {
        debugPrint('[GLUCOSE-UPLOAD] queue flush failed; readings retained: $e');
      }
    } finally {
      _uploadQueueFlushing = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    // Use busy depth only — never flip [loading] (that re-shows SplashView).
    error = null;
    _busyDepth++;
    _bumpBusy();
    notifyListeners();
    try {
      await action();
    } catch (e, stack) {
      reportAppError('AppController._run', e, stack);
      if (e is ApiException) {
        error = e.statusCode == 503 || e.isQueueBusy
            ? 'Server is waking up. Try again in a moment.'
            : e.message;
      } else {
        error = 'Something went wrong. Please try again.';
      }
      rethrow;
    } finally {
      _busyDepth = (_busyDepth - 1).clamp(0, 1 << 20);
      _bumpBusy();
      notifyListeners();
    }
  }

  /// Marks the app busy for UI overlay during local/screen fetches.
  Future<T> withBusy<T>(Future<T> Function() action) async {
    _busyDepth++;
    _bumpBusy();
    try {
      return await action();
    } finally {
      _busyDepth = (_busyDepth - 1).clamp(0, 1 << 20);
      _bumpBusy();
    }
  }

  @override
  void dispose() {
    _uiNotifyTimer?.cancel();
    _connectionHoldTimer?.cancel();
    _stopFamilyAlertPolling();
    _uploadQueueTimer?.cancel();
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
