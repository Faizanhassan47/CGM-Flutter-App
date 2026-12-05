import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Home (`lib/features/home/presentation/home_screen.dart`).
///
/// Prefer [Endpoints.homeDashboard] for initial open / pull-to-refresh.
/// Individual endpoints remain for chart range changes and background sync.
abstract final class HomeApis {
  HomeApis._();

  static const homeDashboard = Endpoints.homeDashboard;
  static const glucoseHistory = Endpoints.glucoseHistory;
  static const wellnessToday = Endpoints.wellnessToday;
  static const wellnessReminders = Endpoints.wellnessRemindersGet;
  static const wellnessActivities = Endpoints.wellnessActivities;
  static const glucoseSyncBulk = Endpoints.glucoseSyncBulk;
  static const glucoseMeasurement = Endpoints.glucoseMeasurement;
  static const sensorsActive = Endpoints.sensorsActive;
  static const profilePicture = Endpoints.profilePictureGet;
  static const glucoseHub = Endpoints.glucoseHub;

  static const List<ApiEndpoint> all = [
    homeDashboard,
    glucoseHistory,
    wellnessToday,
    wellnessReminders,
    wellnessActivities,
    glucoseSyncBulk,
    glucoseMeasurement,
    sensorsActive,
    profilePicture,
    glucoseHub,
  ];
}
