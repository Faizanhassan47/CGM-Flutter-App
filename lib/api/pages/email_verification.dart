import '../api_endpoint.dart';
import '../endpoints.dart';

/// APIs used by Email verification.
abstract final class EmailVerificationApis {
  EmailVerificationApis._();

  static const verifyEmail = Endpoints.verifyEmail;
  static const resendVerification = Endpoints.resendVerification;

  static const List<ApiEndpoint> all = [verifyEmail, resendVerification];
}
