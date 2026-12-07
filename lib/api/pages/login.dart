import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Login (`lib/features/auth/presentation/login_screen.dart`).
abstract final class LoginApis {
  LoginApis._();

  static const login = Endpoints.login;
  static const social = Endpoints.social;

  /// Called after successful auth (session hydrate). Me is fetched once and
  /// cached locally — other screens read MeStore, not this GET again.
  static const afterLogin = <ApiEndpoint>[
    Endpoints.me,
    // Endpoints.sensorsActive, // disabled: do not hit GET api/Sensors/active
    // Endpoints.sensorSession, // disabled: do not hit GET api/sensor/session
    Endpoints.notificationEndpoints,
    Endpoints.glucoseHub,
  ];

  static const List<ApiEndpoint> all = [
    login,
    social,
    ...afterLogin,
  ];
}
