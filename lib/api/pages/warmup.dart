import '../api_endpoint.dart';
import '../endpoints.dart';

/// Sensor Warm-up page API policy.
///
/// While [SensorWarmupScreen] is visible, Auth + glucose APIs may run so
/// readings still land in DB / History. Countdown stays local.
abstract final class WarmupApis {
  WarmupApis._();

  /// Allowed during warm-up (matches [AxiosInstance.isWarmupAllowedPath]).
  static const duringWarmupScreen = <ApiEndpoint>[
    Endpoints.register,
    Endpoints.social,
    Endpoints.login,
    Endpoints.refreshToken,
    Endpoints.logout,
    Endpoints.logoutAll,
    Endpoints.glucoseMeasurement,
    Endpoints.glucoseSyncBulk,
    Endpoints.glucoseHistory,
    Endpoints.glucoseSummary,
    Endpoints.glucoseLatest,
    Endpoints.sensorsActive,
    Endpoints.notificationEndpoints,
  ];

  /// Used around warm-up (setup / post-countdown), not while the timer UI is up.
  static const devices = Endpoints.devicesList;
  static const devicesRegister = Endpoints.devicesRegister;
  static const sensorsActive = Endpoints.sensorsActive;
  static const sensorsStart = Endpoints.sensorsStart;
  static const sensorActivate = Endpoints.sensorActivate;
  static const sensorSession = Endpoints.sensorSession;
  static const sensorReady = Endpoints.sensorReady;

  static const List<ApiEndpoint> setupAroundWarmup = [
    devices,
    devicesRegister,
    sensorsActive,
    sensorsStart,
    sensorActivate,
    sensorSession,
    sensorReady,
  ];

  static const List<ApiEndpoint> all = [
    ...duringWarmupScreen,
    ...setupAroundWarmup,
  ];
}
