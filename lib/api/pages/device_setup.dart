import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Device setup / QR bind.
abstract final class DeviceSetupApis {
  DeviceSetupApis._();

  static const devicesRegister = Endpoints.devicesRegister;
  static const sensorsStart = Endpoints.sensorsStart;
  static const sensorActivate = Endpoints.sensorActivate;
  static const sensorsActive = Endpoints.sensorsActive;
  static const sensorSession = Endpoints.sensorSession;
  static const glucoseHistory = Endpoints.glucoseHistory;

  static const List<ApiEndpoint> all = [
    devicesRegister,
    sensorsStart,
    sensorActivate,
    sensorsActive,
    sensorSession,
    glucoseHistory,
  ];
}
