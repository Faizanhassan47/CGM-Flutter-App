import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Water reminders + notification quick-log.
///
/// Hydration notifications expose 250 mL / 500 mL / custom mL actions that
/// call [waterPost] (or queue offline) without opening the app UI.
abstract final class WaterRemindersApis {
  WaterRemindersApis._();

  static const remindersGet = Endpoints.wellnessRemindersGet;
  static const remindersPut = Endpoints.wellnessRemindersPut;
  static const waterPost = Endpoints.wellnessWaterPost;

  static const List<ApiEndpoint> all = [
    remindersGet,
    remindersPut,
    waterPost,
  ];
}
