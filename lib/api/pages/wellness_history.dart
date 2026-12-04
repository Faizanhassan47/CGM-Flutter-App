import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Wellness history.
abstract final class WellnessHistoryApis {
  WellnessHistoryApis._();

  static const mealsGet = Endpoints.wellnessMeals;
  static const waterGet = Endpoints.wellnessWater;

  static const List<ApiEndpoint> all = [mealsGet, waterGet];
}
