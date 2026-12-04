import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Notification preferences.
abstract final class NotificationPreferencesApis {
  NotificationPreferencesApis._();

  static const profilePut = Endpoints.profilePut;

  static const List<ApiEndpoint> all = [profilePut];
}
