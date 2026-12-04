import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Sleep monitoring.
abstract final class SleepMonitoringApis {
  SleepMonitoringApis._();

  static const reportsOvernight = Endpoints.reportsOvernight;
  static const profilePut = Endpoints.profilePut;

  static const List<ApiEndpoint> all = [reportsOvernight, profilePut];
}
