import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Wellness hub.
abstract final class WellnessApis {
  WellnessApis._();

  static const today = Endpoints.wellnessToday;
  static const remindersGet = Endpoints.wellnessRemindersGet;
  static const waterPost = Endpoints.wellnessWaterPost;
  static const mealsPost = Endpoints.wellnessMealsPost;

  static const List<ApiEndpoint> all = [
    today,
    remindersGet,
    waterPost,
    mealsPost,
  ];
}
