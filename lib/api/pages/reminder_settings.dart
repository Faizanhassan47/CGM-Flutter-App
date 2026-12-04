import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Reminder settings.
abstract final class ReminderSettingsApis {
  ReminderSettingsApis._();

  static const remindersGet = Endpoints.wellnessRemindersGet;
  static const remindersPut = Endpoints.wellnessRemindersPut;
  static const schedulesPost = Endpoints.wellnessReminderSchedulesPost;

  static const List<ApiEndpoint> all = [
    remindersGet,
    remindersPut,
    schedulesPost,
  ];
}
