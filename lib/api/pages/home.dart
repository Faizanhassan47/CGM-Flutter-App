import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Home (`lib/features/home/presentation/home_screen.dart`).
abstract final class HomeApis {
  HomeApis._();

  static const glucoseHistory = Endpoints.glucoseHistory;
  static const wellnessToday = Endpoints.wellnessToday;
  static const wellnessReminders = Endpoints.wellnessRemindersGet;
  static const wellnessActivities = Endpoints.wellnessActivities;
  static const glucoseSyncBulk = Endpoints.glucoseSyncBulk;
  static const glucoseMeasurement = Endpoints.glucoseMeasurement;
  static const sensorReady = Endpoints.sensorReady;
  static const sensorsActive = Endpoints.sensorsActive;
  static const sensorSession = Endpoints.sensorSession;
  static const profilePicture = Endpoints.profilePictureGet;
  static const glucoseHub = Endpoints.glucoseHub;

  static const List<ApiEndpoint> all = [
    glucoseHistory,
    wellnessToday,
    wellnessReminders,
    wellnessActivities,
    glucoseSyncBulk,
    glucoseMeasurement,
    sensorReady,
    sensorsActive,
    sensorSession,
    profilePicture,
    glucoseHub,
  ];
}
