import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Daily activities tab.
abstract final class DailyActivitiesApis {
  DailyActivitiesApis._();

  static const activitiesGet = Endpoints.wellnessActivities;
  static const waterGet = Endpoints.wellnessWater;
  static const mealsGet = Endpoints.wellnessMeals;
  static const activitiesPost = Endpoints.wellnessActivitiesPost;
  static const waterPost = Endpoints.wellnessWaterPost;
  static const mealsPost = Endpoints.wellnessMealsPost;

  static const List<ApiEndpoint> all = [
    activitiesGet,
    waterGet,
    mealsGet,
    activitiesPost,
    waterPost,
    mealsPost,
  ];
}
