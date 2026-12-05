import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Alerts (`lib/features/alerts/presentation/alerts_screen.dart`).
abstract final class AlertsApis {
  AlertsApis._();

  static const alertsList = Endpoints.alertsList;
  static const alertsClearHistory = Endpoints.alertsClearHistory;
  static const profilePut = Endpoints.profilePut;
  static const wellnessRemindersGet = Endpoints.wellnessRemindersGet;
  static const wellnessRemindersPut = Endpoints.wellnessRemindersPut;

  static const List<ApiEndpoint> all = [
    alertsList,
    alertsClearHistory,
    profilePut,
    wellnessRemindersGet,
    wellnessRemindersPut,
  ];
}
