import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Forgot password.
abstract final class ForgotPasswordApis {
  ForgotPasswordApis._();

  static const forgotPassword = Endpoints.forgotPassword;
  static const verifyResetCode = Endpoints.verifyResetCode;
  static const resetPassword = Endpoints.resetPassword;

  static const List<ApiEndpoint> all = [
    forgotPassword,
    verifyResetCode,
    resetPassword,
  ];
}
