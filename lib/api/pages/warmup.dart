import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by the dedicated Sensor Warm-up page.
///
/// Backend decision (old sensor → skip, new sensor → countdown) comes from:
/// - Devices: [Endpoints.devices] / register (`devices.service` known BLE)
/// - Sessions: [Endpoints.sensorSession] / activate / ready
///   (`sensor-sessions.service` `shouldSkipWarmupForIdentity`)
abstract final class WarmupApis {
  WarmupApis._();

  static const devices = Endpoints.devices;
  static const devicesRegister = Endpoints.devicesRegister;
  static const sensorsActive = Endpoints.sensorsActive;
  static const sensorsStart = Endpoints.sensorsStart;
  static const sensorActivate = Endpoints.sensorActivate;
  static const sensorSession = Endpoints.sensorSession;
  static const sensorReady = Endpoints.sensorReady;

  static const List<ApiEndpoint> all = [
    devices,
    devicesRegister,
    sensorsActive,
    sensorsStart,
    sensorActivate,
    sensorSession,
    sensorReady,
  ];
}
