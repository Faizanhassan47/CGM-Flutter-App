import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Meal reminders.
abstract final class MealRemindersApis {
  MealRemindersApis._();

  static const remindersGet = Endpoints.wellnessRemindersGet;
  static const schedulesPost = Endpoints.wellnessReminderSchedulesPost;

  static const List<ApiEndpoint> all = [remindersGet, schedulesPost];
}
