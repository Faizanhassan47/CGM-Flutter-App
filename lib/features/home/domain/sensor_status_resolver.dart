import '../data/sensor_session_store.dart';

/// Resolved Home warm-up / session flags from DB `sensor_sessions` + controller.
class SensorStatusSnapshot {
  const SensorStatusSnapshot({
    required this.sessionStatus,
    required this.sessionActive,
    required this.pastWarmupByAge,
    required this.knownBleSkipsWarmup,
    required this.dbWarming,
    required this.effectiveWarmupEnd,
    required this.showWarmupTimer,
    required this.hideLive,
    required this.awaitingReady,
  });

  final String sessionStatus;
  final bool sessionActive;
  final bool pastWarmupByAge;
  final bool knownBleSkipsWarmup;
  final bool dbWarming;
  final DateTime? effectiveWarmupEnd;
  final bool showWarmupTimer;
  final bool hideLive;
  final bool awaitingReady;
}

/// Derives Home sensor UI state from verified session + controller flags.
class SensorStatusResolver {
  SensorStatusResolver._();

  static SensorStatusSnapshot resolve({
    required Map<String, dynamic>? activeSensorSession,
    required bool pastWarmupByAge,
    required bool knownBleSkipsWarmup,
    required bool suppressWarmupReadings,
    required bool awaitingReady,
  }) {
    final sessionStatus =
        '${activeSensorSession?['status'] ?? ''}'.toLowerCase();
    final sessionActive =
        sessionStatus == 'active' || sessionStatus == 'ended';
    final dbWarming = SensorSessionStore.isWarmingUp(activeSensorSession);
    final effectiveWarmupEnd = dbWarming
        ? SensorSessionStore.warmupEndsAt(activeSensorSession)?.toLocal()
        : null;
    final showWarmupTimer = !sessionActive &&
        !pastWarmupByAge &&
        !knownBleSkipsWarmup &&
        dbWarming &&
        effectiveWarmupEnd != null;
    final hideLive = !sessionActive &&
        !pastWarmupByAge &&
        !knownBleSkipsWarmup &&
        suppressWarmupReadings;

    return SensorStatusSnapshot(
      sessionStatus: sessionStatus,
      sessionActive: sessionActive,
      pastWarmupByAge: pastWarmupByAge,
      knownBleSkipsWarmup: knownBleSkipsWarmup,
      dbWarming: dbWarming,
      effectiveWarmupEnd: effectiveWarmupEnd,
      showWarmupTimer: showWarmupTimer,
      hideLive: hideLive,
      awaitingReady: awaitingReady,
    );
  }

  static String greetingFor(DateTime now) {
    final hour = now.hour;
    if (hour < 12) return 'Good morning,';
    if (hour < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  static String headerSubtitle({
    required String greeting,
    required Map<String, dynamic>? activeSensorSession,
    required DateTime? sensorWarmupEndAt,
    required DateTime? wearActivatedAt,
    required DateTime? sensorLifeStartedAt,
    required int sensorLifeRemainingDays,
  }) {
    final sessionWarming =
        SensorSessionStore.isWarmingUp(activeSensorSession);
    final warmupEnd = sessionWarming ? sensorWarmupEndAt : null;
    if (warmupEnd != null && DateTime.now().isBefore(warmupEnd)) {
      final left = warmupEnd.difference(DateTime.now());
      final h = left.inHours;
      final m = left.inMinutes.remainder(60);
      final s = left.inSeconds.remainder(60);
      final clock =
          '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
      return '$greeting · Warm-up $clock';
    }
    if (wearActivatedAt == null && sensorLifeStartedAt == null) {
      return greeting;
    }
    final life = sensorLifeRemainingDays > 0
        ? '$sensorLifeRemainingDays days left on this sensor'
        : 'Replace this sensor';
    return '$greeting · $life';
  }
}
