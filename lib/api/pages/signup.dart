import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Signup (`lib/features/auth/presentation/signup_screen.dart`).
abstract final class SignupApis {
  SignupApis._();

  static const register = Endpoints.register;
  static const social = Endpoints.social;

  static const List<ApiEndpoint> all = [register, social];
}
